(* The generator pass. A generator body becomes three things: a class whose
   objects hold the suspended state, a factory under the method's original
   symbol, and a resume function that runs the body. *)

open Loir
open Operand
open Instr
open Terminator

(* The names this pass invents and the protocol it gives a generator object.
   [.] and [$] cannot appear in a LiveOak identifier, so none of these collide
   with source names. The linkage names are in [Symbols], the runtime's in
   [Runtime]; none of this reaches the runtime, which sees a generator as any
   other class. *)

let body_label = ".L.gen.body"
let generator_var = "$gen"
let input_var = "$input"
let abort_exhausted_label = ".L.gen.abort_exhausted"
let refuse_label = ".L.gen.refuse"
let abort_reentered_label = ".L.gen.abort_reentered"
let claim_label = ".L.gen.claim"
let restore_label = ".L.gen.restore"
let dispatch_label = ".L.gen.dispatch"
let resume_label pc = Printf.sprintf ".L.gen.resume.%d" pc

(* The three fields every generator starts with; a method's own saved variables
   follow them, which is why these offsets are fixed and the rest computed. *)
let protocol_fields = [ ("$state", TInt); ("$pc", TInt); ("$resume", TAddr) ]
let state = Offset.Field 0
let pc = Offset.Field 1
let resume_address = Offset.Field 2

(* The value in [state]. [fresh] is zero so that the zero fill [lo_alloc] gives
   already reads as an unstarted generator, and the two states a resume may
   start from are the two below [running], so one comparison admits both. *)
module State = struct
  let fresh = 0l
  let suspended = 1l
  let running = 2l
  let finished = 3l
end

let invariantf fmt =
  Format.kasprintf
    (fun message -> failwith ("generator pass invariant violated: " ^ message))
    fmt

(* What a resume landing at [label] needs back from the generator: the
   variables live there, less a receive var, which the resume function delivers
   from its input parameter rather than from a field. *)
let landing_needs liveness (func : Func.t) label ~receive =
  let live = Loir_liveness.live_in liveness label in
  List.filter
    (fun (name, _) ->
      (not (Option.equal String.equal receive (Some name)))
      && Loir_liveness.Value_set.mem (Loir_liveness.Value.Var name) live)
    (func.params @ func.locals)

(* The protocol fields come first, so a saved variable's offset is its place in
   what follows them. *)
let fields ~saved = protocol_fields @ saved

let field ~saved variable =
  match
    Core.List.findi (fields ~saved) ~f:(fun _ (name, _) ->
        String.equal name variable)
  with
  | Some (index, _) -> Offset.Field index
  | None -> invariantf "no generator field for %s" variable

(* The suspensions a resume landing at [label] reaches before it suspends
   again. *)
let next_suspensions cfg label =
  let rec walk ((seen, found) as visited) label =
    if Loir_cfg.Label_set.mem label seen then visited
    else
      let seen = Loir_cfg.Label_set.add label seen in
      match Loir_cfg.find_node cfg label with
      | None -> (seen, found)
      | Some { block = { terminator = Suspend _; _ }; _ } ->
          (seen, label :: found)
      | Some node ->
          List.fold_left
            (fun visited (edge : Loir_cfg.edge) -> walk visited edge.target)
            (seen, found) node.successors
  in
  snd (walk (Loir_cfg.Label_set.empty, []) label)

(* The pointer fields a suspension must null because its landing does not need
   them, keyed by the suspension's block. The collector traces every pointer
   field, so a dead one left holding an object would keep it alive while the
   generator waits, though the body has dropped or replaced it. Only a field
   that may hold a pointer there is nulled. Leaving the entry, that is the
   pointer formals the factory stored; leaving a suspension, it is the pointers
   that suspension's landing needs, since it nulls the rest. *)
let releases cfg (func : Func.t) needs ~saved =
  let pointers = List.filter (fun (_, ty) -> ty = TPtr) in
  let holding =
    ( Loir_cfg.entry cfg,
      pointers
        (List.filter (fun (name, _) -> List.mem_assoc name func.params) saved)
    )
    :: List.filter_map
         (fun (block : Block.t) ->
           match block.terminator with
           | Suspend { resume; _ } ->
               Some (resume, pointers (List.assoc resume needs))
           | _ -> None)
         func.blocks
    |> List.map (fun (landing, held) -> (next_suspensions cfg landing, held))
  in
  List.filter_map
    (fun (block : Block.t) ->
      match block.terminator with
      | Suspend { resume; _ } ->
          let held =
            List.concat_map
              (fun (reached, held) ->
                if List.mem block.label reached then held else [])
              holding
          in
          let needed = List.assoc resume needs in
          Some
            ( block.label,
              List.filter
                (fun (name, _) ->
                  List.mem_assoc name held && not (List.mem_assoc name needed))
                (pointers saved) )
      | _ -> None)
    func.blocks

(* One generator method and what rewriting it takes: the body the lowering
   produced, the spec naming it, what each place a resume lands needs, keyed by
   its label (the body's entry, and each suspension's continuation), the
   variables some landing needs, which therefore get fields, and the pointer
   fields each suspension nulls. *)
type method_ = {
  body : Func.t;
  spec : Generator.t;
  needs : (label * (var * ty) list) list;
  saved : (var * ty) list;
  releases : (label * (var * ty) list) list;
}

let of_function (body : Func.t) (spec : Generator.t) =
  match Loir_cfg.build body with
  | Error _ -> invariantf "%s has no valid control-flow graph" body.name
  | Ok cfg ->
      let liveness = Loir_liveness.analyze cfg in
      let landings =
        (Loir_cfg.entry cfg, None)
        :: List.filter_map
             (fun (block : Block.t) ->
               match block.terminator with
               | Suspend { resume; receive; _ } -> Some (resume, receive)
               | _ -> None)
             body.blocks
      in
      let needs =
        List.map
          (fun (label, receive) ->
            (label, landing_needs liveness body label ~receive))
          landings
      in
      let saved =
        List.filter
          (fun (name, _) ->
            List.exists (fun (_, needed) -> List.mem_assoc name needed) needs)
          (body.params @ body.locals)
      in
      { body; spec; needs; saved; releases = releases cfg body needs ~saved }

(* Blocks accumulate here rather than through [Loir_builder]: this pass places
   whole blocks it already knows the shape of, and continues the body's own temp
   numbering so the two do not collide. *)
type emitter = {
  mutable temps_rev : (temp * ty) list;
  mutable next_temp : int;
  mutable blocks_rev : Block.t list;
}

let emitter (body : Func.t) =
  {
    temps_rev = List.rev body.temps;
    next_temp = List.length body.temps;
    blocks_rev = [];
  }

let temp e ty =
  let name = "t" ^ string_of_int e.next_temp in
  e.next_temp <- e.next_temp + 1;
  e.temps_rev <- (name, ty) :: e.temps_rev;
  name

let place e ~label ~hint instrs terminator =
  e.blocks_rev <-
    { Block.label; hint = Some hint; instrs; terminator } :: e.blocks_rev

let generator = Operand.Var generator_var

(* Storing a pointer into the generator goes through the collector's barrier. *)
let store ~offset ~ty value =
  if ty = TPtr then Gc_write_barrier { base = generator; offset; value }
  else Store { base = generator; offset; value }

let store_state value = store ~offset:state ~ty:TInt (Int value)

(* A generator's fields are compiler-internal, so their debug types are only as
   precise as the body's source names make them: a saved variable the source
   declares keeps its declared type, and anything else is described by its
   machine type. *)
let field_source_ty method_ name ty : Source.ty =
  let declared =
    Option.bind method_.body.source (fun (source : Source.func) ->
        List.find_opt (fun (v : Source.var) -> v.name = name) source.vars)
  in
  match declared with
  | Some var -> var.ty
  | None -> (
      match ty with
      | TBool -> Bool
      | TPtr -> Ref "String"
      | TInt | TAddr | TVoid -> Int)

(* The class the collector traces the generator through: no methods, since
   resumption goes through the resume address rather than a vtable. *)
let descriptor method_ =
  let class_name = Symbols.generator_class method_.spec in
  {
    Class.name = class_name;
    parent = None;
    fields =
      List.map
        (fun (name, ty) : Field.t ->
          {
            owner = class_name;
            name;
            ty;
            source = field_source_ty method_ name ty;
          })
        (fields ~saved:method_.saved);
    vtable = [];
  }

(* The original method keeps its symbol and vtable slot, so dispatch and
   overriding are unchanged; it now allocates the generator instead of running
   the body. State and pc start at zero, which reads as Fresh at pc zero, and
   the locals stay zeroed because the body's entry block assigns their defaults
   on the first resume. *)
let factory method_ =
  let object_ = "t0" in
  let saved_params =
    List.filter
      (fun (variable, _) -> List.mem_assoc variable method_.saved)
      method_.body.params
  in
  let instrs =
    Call
      {
        dest = Some object_;
        callee = "lo_alloc";
        args =
          [ Runtime.class_descriptor (Symbols.generator_class method_.spec) ];
      }
    :: Store
         {
           base = Temp object_;
           offset = resume_address;
           value = Global (Symbols.generator_resume method_.spec);
         }
    :: List.map
         (fun (variable, ty) ->
           let offset = field ~saved:method_.saved variable in
           if ty = TPtr then
             Gc_write_barrier
               { base = Temp object_; offset; value = Var variable }
           else Store { base = Temp object_; offset; value = Var variable })
         saved_params
  in
  {
    Func.name = method_.body.name;
    params = method_.body.params;
    locals = [];
    temps = [ (object_, TPtr) ];
    ret = TPtr;
    blocks =
      [
        {
          Block.label = method_.body.name;
          hint = Some "entry";
          instrs;
          terminator = Ret (Some (Temp object_));
        };
      ];
    (* The factory declares only the receiver and formals; the body's locals
       live in the resume function, so its debug information must not name
       them. *)
    source =
      Option.map
        (fun (source : Source.func) ->
          {
            source with
            vars =
              List.filter
                (fun (var : Source.var) ->
                  List.mem_assoc var.name method_.body.params)
                source.vars;
          })
        method_.body.source;
    generator = None;
  }

(* A [Suspend] the lowering left in the body, numbered from one: zero is the
   method entry, which is not a suspension. *)
type suspension = {
  pc : int;
  block : label;
  resume : label;
  receive : var option;
}

let suspensions (func : Func.t) =
  List.filter_map
    (fun (source : Block.t) ->
      match source.terminator with
      | Suspend { resume; receive; _ } -> Some (source.label, resume, receive)
      | _ -> None)
    func.blocks
  |> List.mapi (fun index (block, resume, receive) ->
      { pc = index + 1; block; resume; receive })

(* Somewhere dispatch may send a resume: one per suspension, plus the entry.
   [loads] are the saved variables it needs beyond those every point shares. *)
type point = {
  pc : int;
  entry : label;
  continuation : label;
  receive : var option;
  loads : (var * ty) list;
}

(* What every suspension's landing needs is restored once, before dispatch;
   each point loads only the rest. The method entry may load that shared set
   too: its fields hold the factory's arguments or zeroed locals, which the
   body's entry block overwrites, so the entry is left out of the intersection.
*)
let shared_restore method_ =
  match List.tl method_.needs with
  | [] -> List.assoc body_label method_.needs
  | (_, first) :: rest ->
      List.filter
        (fun (name, _) ->
          List.for_all (fun (_, needed) -> List.mem_assoc name needed) rest)
        first

(* The method entry is resumption point zero, so every point has the same
   shape. A point with nothing to load or deliver is entered directly, so its
   entry is the body block itself. *)
let resumption_points method_ ~shared =
  List.map
    (fun (pc, continuation, receive) ->
      let loads =
        List.filter
          (fun (name, _) -> not (List.mem_assoc name shared))
          (List.assoc continuation method_.needs)
      in
      let entry =
        if loads = [] && receive = None then continuation else resume_label pc
      in
      { pc; entry; continuation; receive; loads })
    ((0, body_label, None)
    :: List.map
         (fun (suspension : suspension) ->
           (suspension.pc, suspension.resume, suspension.receive))
         (suspensions method_.body))

(* Refuse an exhausted or re-entered generator, then claim it. Running is set
   before any body statement, so a recursive resume reaches the check. A resume
   that may proceed pays for one load and one comparison; telling the two
   refusals apart is left to the path that aborts. *)
let prologue e ~entry =
  let state_compared op value =
    let current = temp e TInt in
    let answer = temp e TBool in
    ( [
        Load { dest = current; base = generator; offset = state };
        Binary { dest = answer; op; lhs = Temp current; rhs = Int value };
      ],
      Temp answer )
  in
  let instrs, resumable = state_compared Ilt State.running in
  place e ~label:entry ~hint:"entry" instrs
    (Cbr { cond = resumable; if_true = claim_label; if_false = refuse_label });
  let instrs, is_done = state_compared Ieq State.finished in
  place e ~label:refuse_label ~hint:"refuse it" instrs
    (Cbr
       {
         cond = is_done;
         if_true = abort_exhausted_label;
         if_false = abort_reentered_label;
       });
  List.iter
    (fun (label, hint, callee) ->
      place e ~label ~hint [] (Abort { callee; args = [] }))
    [
      ( abort_exhausted_label,
        "refuse: exhausted",
        Runtime.abort_generator_exhausted );
      ( abort_reentered_label,
        "refuse: re-entered",
        Runtime.abort_generator_running );
    ];
  place e ~label:claim_label ~hint:"claim it"
    [ store_state State.running ]
    (Br restore_label)

(* Each variable is read back from its field into the variable itself. *)
let loads e method_ variables =
  List.concat_map
    (fun (variable, ty) ->
      let kept = temp e ty in
      [
        Load
          {
            dest = kept;
            base = generator;
            offset = field ~saved:method_.saved variable;
          };
        Copy { dest = variable; src = Temp kept };
      ])
    variables

let restore e method_ ~shared =
  place e ~label:restore_label ~hint:"restore" (loads e method_ shared)
    (Br dispatch_label)

(* The saved pc picks the point. Points are numbered densely from zero, so the
   pc indexes them directly and the last doubles as the default. *)
let dispatch e points =
  let stopped_at = temp e TInt in
  let entries = List.map (fun point -> point.entry) points in
  place e ~label:dispatch_label ~hint:"which point?"
    [ Load { dest = stopped_at; base = generator; offset = pc } ]
    (Switch
       {
         value = Temp stopped_at;
         cases = entries;
         default = List.nth entries (List.length entries - 1);
       })

(* A point with variables of its own to load, or a sent value to deliver, gets a
   block for them; every other point's entry is already the body. *)
let point_entries e method_ points =
  List.iter
    (fun point ->
      if point.entry <> point.continuation then
        place e ~label:point.entry ~hint:"resume here"
          (loads e method_ point.loads
          @ Option.fold ~none:[]
              ~some:(fun variable ->
                [ Copy { dest = variable; src = Operand.Var input_var } ])
              point.receive)
          (Br point.continuation))
    points

(* The variables the body assigns. Every local is assigned at least by the
   entry block's default, so the rest are formals the body only reads, such as
   the receiver: their fields keep what the factory stored, and saving them
   again would only rewrite the same value. *)
let assigned (func : Func.t) =
  List.concat_map
    (fun (block : Block.t) ->
      List.filter_map
        (function Copy { dest; _ } -> Some dest | _ -> None)
        block.instrs)
    func.blocks

(* A suspension saves what its own landing needs and the body may have changed,
   nulls the pointer fields its landing does not need, records where it stopped
   and returns the yielded value. A scalar field it leaves alone may hold a
   stale value, which is safe: a resume from here reassigns that variable
   before reading it. Running off the end is completion, which releases every
   pointer the generator still holds. *)
let body e method_ =
  let assigned = assigned method_.body in
  let pc_of_block =
    List.map
      (fun (suspension : suspension) -> (suspension.block, suspension.pc))
      (suspensions method_.body)
  in
  let save (variable, ty) =
    store ~offset:(field ~saved:method_.saved variable) ~ty (Var variable)
  in
  let release (variable, ty) =
    store ~offset:(field ~saved:method_.saved variable) ~ty Null
  in
  List.iter
    (fun (source : Block.t) ->
      let rewritten =
        match source.terminator with
        | Suspend { value; resume; _ } ->
            let suspending =
              List.filter_map
                (fun ((variable, _) as saved) ->
                  if List.mem variable assigned then Some (save saved) else None)
                (List.assoc resume method_.needs)
              @ List.map release (List.assoc source.label method_.releases)
              @ [
                  store ~offset:pc ~ty:TInt
                    (Int (Int32.of_int (List.assoc source.label pc_of_block)));
                  store_state State.suspended;
                ]
            in
            {
              source with
              instrs = source.instrs @ suspending;
              terminator = Ret (Some value);
            }
        | Ret None ->
            let completing =
              store_state State.finished
              :: List.filter_map
                   (fun ((_, ty) as saved) ->
                     if ty = TPtr then Some (release saved) else None)
                   method_.saved
            in
            {
              source with
              instrs = source.instrs @ completing;
              terminator = Ret (Some method_.spec.default);
            }
        | Ret (Some _) -> invariantf "%s returns a value" method_.body.name
        | _ -> source
      in
      e.blocks_rev <- rewritten :: e.blocks_rev)
    method_.body.blocks

let resume method_ =
  let e = emitter method_.body in
  let shared = shared_restore method_ in
  let points = resumption_points method_ ~shared in
  let entry = Symbols.generator_resume method_.spec in
  prologue e ~entry;
  restore e method_ ~shared;
  dispatch e points;
  point_entries e method_ points;
  body e method_;
  {
    Func.name = entry;
    params =
      [
        (generator_var, TPtr);
        (input_var, Option.value method_.spec.input ~default:TInt);
      ];
    locals = method_.body.params @ method_.body.locals;
    temps = List.rev e.temps_rev;
    ret = method_.body.ret;
    blocks = List.rev e.blocks_rev;
    source = None;
    generator = None;
  }

let pass : (Loir.t, Loir.t) Liveoak_support.Pass.t =
  Liveoak_support.Pass.make ~name:"generators"
    ~sentinel:Liveoak_support.Error_code.E_INTERNAL ~pp:Loir_print.pp
    ~pp_in:Loir_print.pp (fun (program : Loir.t) ->
      List.fold_left
        (fun (rewritten : Loir.t) (func : Func.t) ->
          match func.generator with
          | None ->
              { rewritten with functions = rewritten.functions @ [ func ] }
          | Some spec ->
              let method_ = of_function func spec in
              {
                rewritten with
                classes = rewritten.classes @ [ descriptor method_ ];
                functions =
                  rewritten.functions @ [ factory method_; resume method_ ];
              })
        { program with functions = [] }
        program.functions)
