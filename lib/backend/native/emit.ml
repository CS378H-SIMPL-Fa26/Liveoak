module Dwarf = Liveoak_debug.Dwarf
module Cfi = Liveoak_debug.Cfi
module Loir = Liveoak_ir.Loir
module Live = Mir_liveness
module Label_map = Liveoak_ir.Loir_cfg.Label_map
open Register

type ctx = {
  b : Buffer.t;
  allocation : Allocation.t;
  frame : Frame.t;
  liveness : Live.t;
  method_names : string list;
  function_id : string;
  clean : Mir.Vreg_set.t;
  roots : Mir.Vreg_set.t;
  mutable position : int;
  mutable next_label : int;
}

let width_of (ty : Loir.ty) = if Abi.is_wide ty then W64 else W32
let width (v : Mir.Vreg.t) = width_of v.ty

let local_label ctx name =
  let label = Printf.sprintf ".L%s_%s%d" ctx.function_id name ctx.next_label in
  ctx.next_label <- ctx.next_label + 1;
  label

let block_label ctx label =
  Printf.sprintf ".L%s_%s" ctx.function_id (Abi.sanitize label)

let x86_condition : Mir.condition -> X86.condition = function
  | Eq -> Equal
  | Ne -> Not_equal
  | Lt -> Less
  | Le -> Less_equal
  | Gt -> Greater
  | Ge -> Greater_equal

(* ------------------------------------------------------------------------ *)
(* Where values are                                                          *)

type place = In of Register.t | At of X86.Address.t

let place_of ctx v : Allocation.location -> place = function
  | Register r -> In r
  | Stack -> At (Frame.home ctx.frame v)

(* Where a value is for the operation at the current position: where it is
   read, or else where it is written. *)
let place ctx v =
  let at = Allocation.location_at ctx.allocation v in
  match at (Live.input ctx.position) with
  | Some location -> place_of ctx v location
  | None -> (
      match at (Live.output ctx.position) with
      | Some location -> place_of ctx v location
      | None ->
          invalid_arg
            (Format.asprintf "native emission: %a is nowhere at %d" Mir.pp_vreg
               v ctx.position))

let of_place : place -> X86.Operand.t = function
  | In r -> Register r
  | At address -> Memory address

let in_register ctx v r = place ctx v = In r

(* A machine address; a spilled base is reloaded into [scratch] first. *)
let address ctx ~scratch : Mir.address -> X86.Address.t = function
  | Rip symbol -> X86.Address.rip symbol
  | Base (base, disp) -> (
      match place ctx base with
      | In r -> X86.Address.base_disp r disp
      | At home ->
          X86.load ctx.b ~width:W64 ~dst:scratch ~src:home;
          X86.Address.base_disp scratch disp)

let operand ctx ~scratch : Mir.operand -> X86.Operand.t = function
  | Reg v -> of_place (place ctx v)
  | Imm n -> Immediate n
  | Mem a -> Memory (address ctx ~scratch a)

let arithmetic ctx op ~width ~dst ~src =
  X86.arithmetic ctx.b op ~width ~dst ~src

(* The register an instruction computes into: its destination's, or [r10]
   when the destination is spilled, stored home by [settle]. *)
let accumulator ctx dst = match place ctx dst with In r -> r | At _ -> R10

let settle ctx dst register =
  match place ctx dst with
  | In _ -> ()
  | At home -> X86.store ctx.b ~width:(width dst) ~dst:home ~src:register

(* ------------------------------------------------------------------------ *)
(* Instructions                                                              *)

let x86_alu : Mir.alu -> X86.arithmetic = function
  | Add -> Add
  | Sub -> Sub
  | Imul -> Imul
  | Xor -> Xor

(* [dst = lhs op rhs] on a two-address machine. *)
let alu ctx op dst lhs rhs =
  let width = width dst in
  let acc = accumulator ctx dst in
  let to_acc src = arithmetic ctx Mov ~width ~dst:(Register acc) ~src in
  let apply src = arithmetic ctx (x86_alu op) ~width ~dst:(Register acc) ~src in
  let lhs_operand = of_place (place ctx lhs) in
  let rhs_reads_acc =
    match rhs with
    | Mir.Reg v | Mem (Base (v, _)) -> in_register ctx v acc
    | Imm _ | Mem (Rip _) -> false
  in
  (if in_register ctx lhs acc then apply (operand ctx ~scratch:R11 rhs)
   else if not rhs_reads_acc then (
     to_acc lhs_operand;
     apply (operand ctx ~scratch:R11 rhs))
   else
     match rhs with
     | Reg _ when Mir.commutes op -> apply lhs_operand
     | Reg _ when op = Sub ->
         arithmetic ctx Sub ~width ~dst:(Register acc) ~src:lhs_operand;
         X86.negate ctx.b ~width (Register acc)
     | _ ->
         arithmetic ctx Mov ~width ~dst:(Register R11)
           ~src:(operand ctx ~scratch:R11 rhs);
         to_acc lhs_operand;
         apply (Register R11));
  settle ctx dst acc

let mov ctx dst src =
  let width = width dst in
  match (place ctx dst, src) with
  | In d, Mir.Reg s when in_register ctx s d -> ()
  | In d, _ ->
      arithmetic ctx Mov ~width ~dst:(Register d)
        ~src:(operand ctx ~scratch:R11 src)
  | At home, (Reg _ | Mem _) -> (
      match operand ctx ~scratch:R11 src with
      | Register r -> X86.store ctx.b ~width ~dst:home ~src:r
      | source ->
          arithmetic ctx Mov ~width ~dst:(Register R10) ~src:source;
          X86.store ctx.b ~width ~dst:home ~src:R10)
  | At home, Imm n ->
      arithmetic ctx Mov ~width ~dst:(Memory home) ~src:(Immediate n)

let store ctx dst src ty =
  let width = width_of ty in
  let dst = X86.Operand.Memory (address ctx ~scratch:R10 dst) in
  match operand ctx ~scratch:R11 src with
  | Memory _ as source ->
      arithmetic ctx Mov ~width ~dst:(Register R11) ~src:source;
      arithmetic ctx Mov ~width ~dst ~src:(Register R11)
  | source -> arithmetic ctx Mov ~width ~dst ~src:source

let compare ctx lhs rhs =
  let width = width lhs in
  match (place ctx lhs, operand ctx ~scratch:R11 rhs) with
  | At home, (Memory _ as source) ->
      arithmetic ctx Mov ~width ~dst:(Register R10) ~src:(Memory home);
      arithmetic ctx Cmp ~width ~dst:(Register R10) ~src:source
  | lhs, source -> arithmetic ctx Cmp ~width ~dst:(of_place lhs) ~src:source

(* LiveOak division is total: x / 0 = -1, x % 0 = x, and INT_MIN / -1 =
   INT_MIN with INT_MIN % -1 = 0, where idiv would fault. *)
let divide ctx op dst lhs rhs =
  let divisor =
    match place ctx rhs with
    | In r -> r
    | At home ->
        X86.load ctx.b ~width:W32 ~dst:R10 ~src:home;
        R10
  in
  let b = ctx.b in
  arithmetic ctx Mov ~width:W32 ~dst:(Register Rax)
    ~src:(of_place (place ctx lhs));
  let nonzero = local_label ctx "div_nonzero" in
  let divide = local_label ctx "divide" in
  let done_ = local_label ctx "div_done" in
  X86.mov b ~width:W32 ~dst:R11 ~src:Rax;
  X86.test b ~width:W32 ~dst:divisor ~src:divisor;
  X86.branch b X86.Not_equal nonzero;
  (match op with
  | Mir.Quotient -> X86.immediate b ~width:W32 ~dst:Rax (-1L)
  | Remainder -> X86.mov b ~width:W32 ~dst:Rax ~src:R11);
  X86.jump b done_;
  X86.label b nonzero;
  X86.cmp_immediate b ~width:W32 ~dst:Rax (-2147483648L);
  X86.branch b X86.Not_equal divide;
  X86.cmp_immediate b ~width:W32 ~dst:divisor (-1L);
  X86.branch b X86.Not_equal divide;
  if op = Remainder then X86.xor b ~width:W32 ~dst:Rax ~src:Rax;
  X86.jump b done_;
  X86.label b divide;
  X86.cdq b ~width:W32;
  X86.idiv b ~width:W32 divisor;
  if op = Remainder then X86.mov b ~width:W32 ~dst:Rax ~src:Rdx;
  X86.label b done_;
  match place ctx dst with
  | In r -> X86.mov b ~width:W32 ~dst:r ~src:Rax
  | At home -> X86.store b ~width:W32 ~dst:home ~src:Rax

(* The actuals past the sixth, pushed right to left onto an aligned stack;
   returns the bytes to release after the call. *)
let push_stack_arguments ctx args =
  let stack = List.filteri (fun i _ -> i >= Abi.argument_register_count) args in
  let padding = List.length stack mod 2 = 1 in
  if padding then
    X86.sub_immediate ctx.b ~width:W64 ~dst:Rsp (Int64.of_int Abi.slot_size);
  List.iter
    (fun arg -> X86.push_operand ctx.b (operand ctx ~scratch:R11 arg))
    (List.rev stack);
  Abi.slot_size * (List.length stack + if padding then 1 else 0)

let source_of ctx : Mir.operand -> Parallel_move.source = function
  | Reg v -> (
      match place ctx v with In r -> Register r | At home -> Memory home)
  | Imm n -> Immediate n
  | Mem _ -> invalid_arg "native emission: a memory call argument"

let operand_width : Mir.operand -> width = function
  | Reg v -> width v
  | Imm _ | Mem _ -> W64

let register_arguments ctx args =
  List.filteri (fun i _ -> i < Abi.argument_register_count) args
  |> List.mapi (fun i arg ->
      {
        Parallel_move.dst = Abi.argument_registers.(i);
        src = source_of ctx arg;
        width = operand_width arg;
      })

let facts ctx point =
  match Live.instruction_facts ctx.liveness point with
  | Some facts -> facts
  | None -> invalid_arg "native emission: no liveness at a call"

let call ctx point ~dst ~callee ~args =
  let facts = facts ctx point in
  Safepoint.save ctx.b ctx.frame ctx.allocation ~position:facts.position
    ~live:facts.before;
  let cleanup = push_stack_arguments ctx args in
  let target =
    match callee with
    | Mir.Direct _ -> []
    | Indirect v ->
        [
          { Parallel_move.dst = R11; src = source_of ctx (Reg v); width = W64 };
        ]
  in
  Parallel_move.emit ctx.b ~scratch:R10 (target @ register_arguments ctx args);
  (match callee with
  | Direct symbol -> X86.call ctx.b (Abi.callee_symbol symbol)
  | Indirect _ -> X86.call_register ctx.b R11);
  if cleanup <> 0 then
    X86.add_immediate ctx.b ~width:W64 ~dst:Rsp (Int64.of_int cleanup);
  Safepoint.reload ctx.b ctx.frame ctx.allocation ~position:facts.position
    ~live:(Mir.Vreg_set.diff facts.after facts.def);
  Option.iter
    (fun (v : Mir.Vreg.t) ->
      (* A runtime bool result defines only al. *)
      if v.ty = TBool then X86.zero_extend_byte ctx.b ~dst:Rax ~src:Rax;
      match place ctx v with
      | In r -> X86.mov ctx.b ~width:(width v) ~dst:r ~src:Rax
      | At home -> X86.store ctx.b ~width:(width v) ~dst:home ~src:Rax)
    dst

let assoc_index value values =
  let rec loop i = function
    | [] -> invalid_arg "native emission: an unnamed method"
    | x :: rest -> if String.equal x value then i else loop (i + 1) rest
  in
  loop 0 values

let nullcheck ctx ptr method_name =
  let ok = local_label ctx "null_ok" in
  (match place ctx ptr with
  | In r -> X86.test ctx.b ~width:W64 ~dst:r ~src:r
  | At home ->
      arithmetic ctx Cmp ~width:W64 ~dst:(Memory home) ~src:(Immediate 0L));
  X86.branch ctx.b X86.Not_equal ok;
  X86.lea ctx.b ~dst:Rdi
    ~src:
      (X86.Address.rip
         (Abi.label_of_method (assoc_index method_name ctx.method_names)));
  X86.immediate ctx.b ~width:W32 ~dst:Rsi
    (Int64.of_int (String.length method_name));
  X86.call ctx.b (Abi.Runtime_symbol.to_string Abort_null_receiver);
  X86.ud2 ctx.b;
  X86.label ctx.b ok

let instr ctx point = function
  | Mir.Mov { dst; src } -> mov ctx dst src
  | Lea { dst; src } ->
      let acc = accumulator ctx dst in
      X86.lea ctx.b ~dst:acc ~src:(address ctx ~scratch:R11 src);
      settle ctx dst acc
  | Store { dst; src; ty } -> store ctx dst src ty
  | Alu { op; dst; lhs; rhs } -> alu ctx op dst lhs rhs
  | Imul_imm { dst; src; imm } ->
      let acc = accumulator ctx dst in
      X86.imul_immediate ctx.b ~width:(width dst) ~dst:acc
        ~src:(operand ctx ~scratch:R11 src)
        imm;
      settle ctx dst acc
  | Neg { dst; src } ->
      let acc = accumulator ctx dst in
      if not (in_register ctx src acc) then
        arithmetic ctx Mov ~width:(width dst) ~dst:(Register acc)
          ~src:(of_place (place ctx src));
      X86.negate ctx.b ~width:(width dst) (Register acc);
      settle ctx dst acc
  | Cmp { lhs; rhs } -> compare ctx lhs rhs
  | Test v -> (
      match place ctx v with
      | In r -> X86.test ctx.b ~width:(width v) ~dst:r ~src:r
      | At home ->
          arithmetic ctx Cmp ~width:(width v) ~dst:(Memory home)
            ~src:(Immediate 0L))
  | Setcc { cond; dst } ->
      let acc = accumulator ctx dst in
      X86.set ctx.b (x86_condition cond) acc;
      X86.zero_extend_byte ctx.b ~dst:acc ~src:acc;
      settle ctx dst acc
  | Div { op; dst; lhs; rhs } -> divide ctx op dst lhs rhs
  | Call { dst; callee; args } -> call ctx point ~dst ~callee ~args
  | Source_line line -> Dwarf.source_line ctx.b Statement line
  | Nullcheck { ptr; method_name } -> nullcheck ctx ptr method_name

(* ------------------------------------------------------------------------ *)
(* Moves between pieces                                                      *)

(* What each value in [live] does to get from its place at sub-point [from] to
   its place at [until]. *)
let changes ctx live ~from ~until =
  Mir.Vreg_set.fold
    (fun v changes ->
      match
        ( Allocation.location_at ctx.allocation v from,
          Allocation.location_at ctx.allocation v until )
      with
      | Some before, Some after when before <> after ->
          (v, before, after) :: changes
      | _ -> changes)
    live []

(* Stores first, while every register still holds its old value, then loads
   and register moves at once; nothing here touches the flags. A value with a
   single definition went home when it was written, so leaving its register
   stores nothing. *)
let transfer ctx changes =
  List.iter
    (fun (v, (before : Allocation.location), (after : Allocation.location)) ->
      match (before, after) with
      | Register r, Stack when not (Mir.Vreg_set.mem v ctx.clean) ->
          X86.store ctx.b ~width:(width v) ~dst:(Frame.home ctx.frame v) ~src:r
      | _ -> ())
    changes;
  Parallel_move.emit ctx.b ~scratch:R10
    (List.filter_map
       (fun (v, (before : Allocation.location), (after : Allocation.location))
          ->
         match (before, after) with
         | Stack, Register r ->
             Some
               {
                 Parallel_move.dst = r;
                 src = Memory (Frame.home ctx.frame v);
                 width = width v;
               }
         | Register source, Register r ->
             Some
               { Parallel_move.dst = r; src = Register source; width = width v }
         | _ -> None)
       changes)

(* Every dead root's slot holds null, as the collector requires at each call:
   the prologue clears every slot a call could find unwritten, a slot is
   written only while its value is live, and it is cleared again where the
   value dies. *)
let clear ctx dying =
  List.iter
    (fun v ->
      X86.store_immediate ctx.b ~width:W64 ~dst:(Frame.home ctx.frame v) 0)
    dying

(* The roots that die at an operation: live before it but not after, or
   written into their slot by it and never read. *)
let dying ctx (facts : Live.instruction_facts) =
  Mir.Vreg_set.elements
    (Mir.Vreg_set.filter
       (fun v ->
         Mir.Vreg_set.mem v ctx.roots
         && (not (Mir.Vreg_set.mem v facts.after))
         && (Mir.Vreg_set.mem v facts.before
            || Allocation.location_at ctx.allocation v
                 (Live.output facts.position)
               = Some Stack))
       (Mir.Vreg_set.union facts.before facts.def))

(* An edge's moves, then its dying roots' slots cleared. *)
let cross ctx (changes, dying) =
  transfer ctx changes;
  clear ctx dying

(* A value with a single definition that ever needs its home goes there as
   soon as it is written. *)
let store_definitions ctx (facts : Live.instruction_facts) =
  Mir.Vreg_set.iter
    (fun v ->
      if Mir.Vreg_set.mem v ctx.clean && Allocation.spilled ctx.allocation v
      then
        match
          Allocation.location_at ctx.allocation v (Live.output facts.position)
        with
        | Some (Register r) ->
            X86.store ctx.b ~width:(width v) ~dst:(Frame.home ctx.frame v)
              ~src:r
        | Some Stack | None -> ())
    (Mir.Vreg_set.inter facts.def facts.after)

(* The values written exactly once where they are live afterwards, a
   parameter counting the prologue's write. *)
let single_definitions (f : Mir.func) liveness =
  let count counts v =
    Mir.Vreg_map.update v (fun n -> Some (1 + Option.value n ~default:0)) counts
  in
  let counts =
    List.fold_left
      (fun counts (facts : Live.instruction_facts) ->
        Mir.Vreg_set.fold
          (fun v counts -> count counts v)
          (Mir.Vreg_set.inter facts.def facts.after)
          counts)
      Mir.Vreg_map.empty
      (Live.instructions liveness)
  in
  let counts =
    List.fold_left
      (fun counts v ->
        match Live.ranges liveness v with
        | { from = 1; _ } :: _ -> count counts v
        | _ -> counts)
      counts f.params
  in
  Mir.Vreg_map.fold
    (fun v n clean -> if n = 1 then Mir.Vreg_set.add v clean else clean)
    counts Mir.Vreg_set.empty

(* ------------------------------------------------------------------------ *)
(* Block ends                                                                *)

let jump ctx ~next label =
  if next <> Some label then X86.jump ctx.b (block_label ctx label)

(* [leave] gives the work on the edge to a block; [target] where a branch to
   it goes, the block itself or a stub that does that work. *)
let terminator ctx point ~next ~epilogue ~ret ~leave ~target = function
  | Mir.Jmp label ->
      cross ctx (leave label);
      jump ctx ~next label
  | Jcc { cond; if_true; if_false } ->
      let direct label = target label = block_label ctx label in
      if next = Some if_false && direct if_false then
        X86.branch ctx.b (x86_condition cond) (target if_true)
      else if next = Some if_true && direct if_true then
        X86.branch ctx.b (x86_condition (Mir.negate cond)) (target if_false)
      else (
        X86.branch ctx.b (x86_condition cond) (target if_true);
        X86.jump ctx.b (target if_false))
  | Ret { value; keep = _ } ->
      (match (value, Frame.return_home ctx.frame) with
      | None, None -> ()
      | Some value, Some home -> (
          let width = width_of ret in
          match operand ctx ~scratch:R11 value with
          | Memory _ as source ->
              arithmetic ctx Mov ~width ~dst:(Register R10) ~src:source;
              X86.store ctx.b ~width ~dst:home ~src:R10
          | source -> arithmetic ctx Mov ~width ~dst:(Memory home) ~src:source)
      | Some value, None ->
          arithmetic ctx Mov ~width:(width_of ret) ~dst:(Register Rax)
            ~src:(operand ctx ~scratch:R11 value)
      | None, Some _ ->
          invalid_arg "native emission: a return that does not match");
      if next <> None then X86.jump ctx.b epilogue
  | Abort { callee; args; keep = _ } ->
      let facts = facts ctx point in
      Safepoint.save ctx.b ctx.frame ctx.allocation ~position:facts.position
        ~live:facts.before;
      Parallel_move.emit ctx.b ~scratch:R10 (register_arguments ctx args);
      X86.call ctx.b callee;
      X86.ud2 ctx.b

(* ------------------------------------------------------------------------ *)
(* The function                                                              *)

(* Every parameter's incoming value into its place, before anything calls. A
   parameter that is never read has none. *)
let receive_parameters ctx (f : Mir.func) =
  let incoming i : Parallel_move.source =
    if i < Abi.argument_register_count then Register Abi.argument_registers.(i)
    else Memory (X86.Address.base_disp Rbp (Abi.incoming_argument_offset i))
  in
  let placed =
    List.filter_map
      (fun (i, v) ->
        Allocation.location_at ctx.allocation v 1
        |> Option.map (fun location -> (i, v, place_of ctx v location)))
      (List.mapi (fun i v -> (i, v)) f.params)
  in
  let homed, held =
    List.partition_map
      (fun (i, v, place) ->
        match place with
        | At home -> Left (incoming i, home, width v)
        | In r ->
            Right { Parallel_move.dst = r; src = incoming i; width = width v })
      placed
  in
  List.iter
    (fun (source, home, width) ->
      match (source : Parallel_move.source) with
      | Register r -> X86.store ctx.b ~width ~dst:home ~src:r
      | Memory address ->
          X86.load ctx.b ~width ~dst:R10 ~src:address;
          X86.store ctx.b ~width ~dst:home ~src:R10
      | Immediate _ | Address _ -> assert false)
    homed;
  Parallel_move.emit ctx.b ~scratch:R10 held;
  List.iter
    (fun (_, v, place) ->
      match place with
      | In r
        when Mir.Vreg_set.mem v ctx.clean && Allocation.spilled ctx.allocation v
        ->
          X86.store ctx.b ~width:(width v) ~dst:(Frame.home ctx.frame v) ~src:r
      | In _ | At _ -> ())
    placed

type debug = {
  line : int;
  locals : Mir.Vreg_set.t;
  record_frame : Frame.t -> Liveoak_debug.Die.address_range list -> unit;
}

let function_ ?line ?debug b ~method_names ~ordinal (f : Mir.func) liveness
    allocation =
  let frame = Frame.create f liveness allocation in
  let cfi emit = if Option.is_some debug then emit () in
  let cfi_frame =
    {
      Cfi.register_name = Register.name W64;
      stack_pointer = Rsp;
      frame_pointer = Rbp;
      word_size = Abi.slot_size;
    }
  in
  let saved_registers = Frame.saved_registers frame in
  let cfi_save register slot =
    let cfa_offset = X86.Address.frame_offset slot - (2 * Abi.slot_size) in
    Cfi.save b cfi_frame register ~cfa_offset
  in
  let ctx =
    {
      b;
      allocation;
      frame;
      liveness;
      method_names;
      function_id = Printf.sprintf "f%d_%s" ordinal (Abi.sanitize f.name);
      clean = single_definitions f liveness;
      roots = Mir.Vreg_set.of_list (List.map fst (Frame.roots frame));
      position = 0;
      next_label = 0;
    }
  in
  let epilogue = Printf.sprintf ".L%s_epilogue" ctx.function_id in
  let spans =
    List.fold_left
      (fun spans (span : Live.block_span) ->
        Label_map.add span.label span spans)
      Label_map.empty (Live.blocks liveness)
  in
  let predecessors =
    List.fold_left
      (fun predecessors (block : Mir.block) ->
        List.fold_left
          (fun predecessors target ->
            Label_map.update target
              (fun sources ->
                Some (block.label :: Option.value sources ~default:[]))
              predecessors)
          predecessors
          (Mir.successors block.terminator))
      Label_map.empty f.blocks
  in
  let terminators =
    List.fold_left
      (fun map (block : Mir.block) ->
        Label_map.add block.label block.terminator map)
      Label_map.empty f.blocks
  in
  let entry = (List.hd f.blocks).label in
  let live_in label =
    (facts ctx { block = label; instruction_index = 0 }).before
  in
  let live_out label =
    let span = Label_map.find label spans in
    (facts ctx { block = label; instruction_index = span.last - span.first })
      .after
  in
  (* The moves on an edge, and the roots that die on it. *)
  let edge source target =
    ( changes ctx (live_in target)
        ~from:(Live.output (Label_map.find source spans).last)
        ~until:(Live.input (Label_map.find target spans).first),
      Mir.Vreg_set.elements
        (Mir.Vreg_set.inter ctx.roots
           (Mir.Vreg_set.diff (live_out source) (live_in target))) )
  in
  (* The work on an edge out of a branch goes at the start of a target that
     has no other way in, and otherwise in a stub on the edge alone. *)
  let only_way_in label =
    match Label_map.find_opt label predecessors with
    | Some [ source ] when label <> entry -> Some source
    | _ -> None
  in
  let stubs = ref [] in
  let target source label =
    match edge source label with
    | [], [] -> block_label ctx label
    | _ when only_way_in label <> None -> block_label ctx label
    | work ->
        let stub = local_label ctx "edge" in
        stubs := (stub, label, work) :: !stubs;
        stub
  in
  X86.global b f.name;
  X86.function_type b f.name;
  (* A root live at every call, and written on every path before the first,
     needs no null: each call finds its value in the slot, stored by the save
     or already there as its home. *)
  let unwritten =
    let calls =
      List.filter_map
        (fun (facts : Live.instruction_facts) ->
          match facts.operation with
          | Instruction (Mir.Call _) | Terminator (Mir.Abort _) ->
              Some facts.before
          | _ -> None)
        (Live.instructions liveness)
    in
    let written v =
      List.exists (Mir.Vreg.equal v) f.params
      || not (Mir.Vreg_set.mem v (live_in entry))
    in
    List.filter
      (fun (v, _) -> not (List.for_all (Mir.Vreg_set.mem v) calls && written v))
      (Frame.roots frame)
  in
  X86.label b f.name;
  Option.iter (Dwarf.source_line b Declaration) line;
  cfi (fun () -> Cfi.start b);
  X86.push b Rbp;
  cfi (fun () -> Cfi.state b cfi_frame Frame_pointer_saved);
  X86.mov b ~width:W64 ~dst:Rbp ~src:Rsp;
  cfi (fun () -> Cfi.state b cfi_frame Frame_established);
  if Frame.size frame <> 0 then
    X86.sub_immediate b ~width:W64 ~dst:Rsp (Int64.of_int (Frame.size frame));
  List.iter
    (fun (register, slot) ->
      X86.store b ~width:W64 ~dst:slot ~src:register;
      cfi (fun () -> cfi_save register slot))
    saved_registers;
  Option.iter
    (fun header ->
      X86.lea b ~dst:Rax ~src:header;
      X86.store_immediate b ~width:W64 ~dst:(X86.Address.base Rax) 0;
      X86.store_immediate b ~width:W32
        ~dst:(X86.Address.base_disp Rax Abi.shadow_count_offset)
        (Frame.root_count frame);
      List.iter
        (fun (_, slot) -> X86.store_immediate b ~width:W64 ~dst:slot 0)
        unwritten)
    (Frame.shadow_frame frame);
  receive_parameters ctx f;
  Option.iter
    (fun header ->
      X86.lea b ~dst:Rdi ~src:header;
      X86.call b (Abi.Runtime_symbol.to_string Push_frame))
    (Frame.shadow_frame frame);
  transfer ctx
    (changes ctx (live_in entry) ~from:1
       ~until:(Live.input (Label_map.find entry spans).first));
  (* Lowering initializes the named locals at the start of the entry block.
     A source breakpoint must land after their homes have been initialized. *)
  let pending_locals = ref (Option.map (fun debug -> debug.locals) debug) in
  let mark_prologue definitions =
    match (!pending_locals, debug) with
    | Some pending, Some debug ->
        let pending = Mir.Vreg_set.diff pending definitions in
        if Mir.Vreg_set.is_empty pending then (
          X86.label b (Dwarf.body_label ordinal);
          Dwarf.source_line b Prologue_end debug.line;
          pending_locals := None)
        else pending_locals := Some pending
    | _ -> ()
  in
  mark_prologue Mir.Vreg_set.empty;
  let rec blocks = function
    | [] -> ()
    | (block : Mir.block) :: rest ->
        let next =
          match rest with
          | (next : Mir.block) :: _ -> Some next.label
          | [] -> None
        in
        X86.label b (block_label ctx block.label);
        (match only_way_in block.label with
        | Some source
          when List.length (Mir.successors (Label_map.find source terminators))
               > 1 ->
            cross ctx (edge source block.label)
        | Some _ | None -> ());
        (* Between two operations, the moves where a piece ends and the next
           begins. *)
        let at instruction_index =
          let facts = facts ctx { block = block.label; instruction_index } in
          if instruction_index > 0 then
            transfer ctx
              (changes ctx facts.before
                 ~from:(Live.input facts.position - 1)
                 ~until:(Live.input facts.position));
          ctx.position <- facts.position;
          facts
        in
        List.iteri
          (fun instruction_index i ->
            let facts = at instruction_index in
            instr ctx facts.point i;
            store_definitions ctx facts;
            clear ctx (dying ctx facts);
            if block.label = entry then mark_prologue facts.def)
          block.instrs;
        let facts = at (List.length block.instrs) in
        terminator ctx facts.point ~next ~epilogue ~ret:f.ret
          ~leave:(edge block.label) ~target:(target block.label)
          block.terminator;
        blocks rest
  in
  blocks f.blocks;
  X86.label b epilogue;
  Option.iter
    (fun _ -> X86.call b (Abi.Runtime_symbol.to_string Pop_frame))
    (Frame.shadow_frame frame);
  Option.iter
    (fun home -> X86.load b ~width:(width_of f.ret) ~dst:Rax ~src:home)
    (Frame.return_home frame);
  List.iter
    (fun (register, slot) ->
      X86.load b ~width:W64 ~dst:register ~src:slot;
      cfi (fun () -> Cfi.restore b cfi_frame register))
    saved_registers;
  X86.leave b;
  cfi (fun () ->
      X86.label b (Dwarf.frame_end_label ordinal);
      Cfi.state b cfi_frame Entry);
  X86.ret b;
  if !stubs <> [] then
    cfi (fun () ->
        X86.label b (Dwarf.stubs_label ordinal);
        Cfi.state b cfi_frame Frame_established;
        List.iter
          (fun (register, slot) -> cfi_save register slot)
          saved_registers);
  List.iter
    (fun (stub, label, work) ->
      X86.label b stub;
      cross ctx work;
      X86.jump b (block_label ctx label))
    (List.rev !stubs);
  cfi (fun () ->
      Cfi.finish b;
      X86.label b (Dwarf.end_label ordinal));
  Option.iter
    (fun debug ->
      let live_ranges =
        if Option.is_some !pending_locals then []
        else
          {
            Liveoak_debug.Die.first = Dwarf.body_label ordinal;
            last = Dwarf.frame_end_label ordinal;
          }
          ::
          (if !stubs = [] then []
           else
             [
               {
                 Liveoak_debug.Die.first = Dwarf.stubs_label ordinal;
                 last = Dwarf.end_label ordinal;
               };
             ])
      in
      debug.record_frame frame live_ranges)
    debug;
  X86.function_size b f.name;
  X86.blank b
