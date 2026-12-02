module Loir = Liveoak_ir.Loir
module Live = Liveoak_ir.Loir_liveness
open Assembly

let i32 n = "i32.const " ^ string_of_int n
let address symbol = "i32.const " ^ symbol
let literal_object bytes = Abi_constants.literal_symbol bytes ^ ".object"

let offset : Loir.Offset.t -> int = function
  | Descriptor -> 0
  | Vtable -> Abi_constants.descriptor_vtable_offset
  | Field index -> Abi_constants.field_offset index
  | Slot index -> 4 * index

let operand frame : Loir.Operand.t -> Body.t = function
  | Var name -> Frame.read frame (Frame.var frame name)
  | Temp name -> Frame.read frame (Frame.temp frame name)
  | Global symbol -> [ address symbol ]
  | Str bytes -> [ address (literal_object bytes) ]
  | Int n -> [ "i32.const " ^ Int32.to_string n ]
  | Bool b -> [ i32 (if b then 1 else 0) ]
  | Null -> [ i32 0 ]

let binary : Loir.Instr.binop -> string = function
  | Iadd -> "i32.add"
  | Isub -> "i32.sub"
  | Imul -> "i32.mul"
  | Idiv -> "call lo.idiv"
  | Imod -> "call lo.imod"
  | Ilt -> "i32.lt_s"
  | Igt -> "i32.gt_s"
  | Ieq | Req -> "i32.eq"

let instruction frame (instruction : Loir.Instr.t) =
  let read = operand frame in
  let write dest value = Frame.write frame (Frame.temp frame dest) value in
  let call dest code =
    Option.fold ~none:code ~some:(fun dest -> write dest code) dest
  in
  match instruction with
  | Binary { dest; op; lhs; rhs } ->
      write dest (read lhs @ read rhs @ [ binary op ])
  | Unary { dest; op = Ineg; operand } ->
      write dest ((i32 0 :: read operand) @ [ "i32.sub" ])
  | Unary { dest; op = Not; operand } ->
      write dest (read operand @ [ "i32.eqz" ])
  | Copy { dest; src } -> Frame.write frame (Frame.var frame dest) (read src)
  | Load { dest; base; offset = off } ->
      write dest (read base @ [ "i32.load " ^ string_of_int (offset off) ])
  | Store { base; offset = off; value } ->
      read base @ read value @ [ "i32.store " ^ string_of_int (offset off) ]
  | Gc_write_barrier { base; offset = off; value } ->
      read base
      @ [ i32 (offset off) ]
      @ read value
      @ [ "call lo_gc_write_barrier" ]
  | Call { dest; callee; args } ->
      call dest (List.concat_map read args @ [ "call " ^ callee ])
  | Call_indirect { dest; callee; args; _ } ->
      let signature : Signature.t =
        { params = List.length args; results = (if dest = None then 0 else 1) }
      in
      call dest
        (List.concat_map read args @ read callee
        @ [ "call_indirect " ^ Signature.to_string signature ])
  | Nullcheck { ptr; method_name } ->
      read ptr @ [ "i32.eqz" ]
      @ Body.if_
          [
            address (Abi_constants.literal_symbol method_name);
            i32 (String.length method_name);
            "call lo_abort_null_receiver";
            "unreachable";
          ]
          []
  | Source_line _ | Keep_alive _ -> []

let cfg_result name = function
  | Ok value -> value
  | Error errors ->
      Liveoak_support.Diag.errorf ~code:E_INTERNAL "Wasm CFG %s: %s" name
        (String.concat "; "
           (List.map (Format.asprintf "%a" Liveoak_ir.Loir_cfg.pp_error) errors))

(* Repair only multi-entry loops, then translate the reducible dominator
   tree. Symbolic branch targets become depths here, where all surrounding
   blocks, loops and conditionals are known. The frame owns the outer return
   block, one level beyond this lexical context. *)
let function_ (source : Loir.Func.t) =
  if Option.is_some source.generator then
    Liveoak_support.Diag.errorf ~code:E_INTERNAL
      "Wasm: the generator pass has not run on %s" source.name;
  let module Cfg = Liveoak_ir.Loir_cfg in
  let func = cfg_result source.name (Liveoak_ir.Loir_reducible.func source) in
  let cfg = cfg_result func.name (Cfg.build func) in
  let structured =
    match Control_flow.of_cfg cfg with
    | Ok structured -> structured
    | Error _ ->
        Liveoak_support.Diag.errorf ~code:E_INTERNAL
          "Wasm CFG %s remains irreducible after repair" func.name
  in
  let liveness = Live.analyze cfg in
  (* A safepoint is any call into the runtime or another function; the
     arithmetic helpers never collect. A failing null check and an abort call
     the runtime too. *)
  let at_safepoints =
    List.fold_left
      (fun live (block : Loir.Block.t) ->
        let live =
          List.fold_left2
            (fun live before (instr : Loir.Instr.t) ->
              match instr with
              | Call _ | Call_indirect _ | Gc_write_barrier _ | Nullcheck _ ->
                  Live.Value_set.union live before
              | Binary _ | Unary _ | Copy _ | Load _ | Store _ | Source_line _
              | Keep_alive _ ->
                  live)
            live
            (Live.before liveness block.label)
            block.instrs
        in
        match block.terminator with
        | Abort _ ->
            Live.Value_set.union live
              (Live.before_terminator liveness block.label)
        | Br _ | Cbr _ | Ret _ | Suspend _ | Switch _ -> live)
      Live.Value_set.empty func.blocks
  in
  let frame = Frame.of_function func ~at_safepoints in
  let branch_depth target context =
    let rec find depth = function
      | [] ->
          Liveoak_support.Diag.errorf ~code:E_INTERNAL
            "Wasm CFG %s: branch target %s is outside its lexical scope"
            func.name target
      | Some label :: _ when label = target -> depth
      | _ :: rest -> find (depth + 1) rest
    in
    find 0 context
  in
  (* Every dead root's slot holds null, as the runtime requires at each
     safepoint: the prologue nulls the roots not live on entry, a slot is
     written only by its value's definition, and it is nulled again where the
     value dies. A value dies after the instruction that last reads or writes
     it, or on an edge into a block it is dead in; that block nulls it on
     entry, where every edge into it arrives, back edges included. *)
  let instructions label instrs =
    let dead_on_entry =
      Live.Value_set.diff
        (List.fold_left
           (fun live (edge : Cfg.edge) ->
             Live.Value_set.union live
               (Live.before_terminator liveness edge.source))
           Live.Value_set.empty
           (Cfg.predecessors cfg label))
        (Live.live_in liveness label)
    in
    let before = Live.before liveness label in
    let after = List.tl (before @ [ Live.before_terminator liveness label ]) in
    Frame.clear frame dead_on_entry
    @ List.concat
        (List.map2
           (fun (live, after) instr ->
             let touched =
               Option.fold ~none:live
                 ~some:(fun value -> Live.Value_set.add value live)
                 (Live.definition instr)
             in
             instruction frame instr
             @ Frame.clear frame (Live.Value_set.diff touched after))
           (List.combine before after)
           instrs)
  in
  let rec emit context code = List.concat_map (node context) code
  and node context : Control_flow.t -> Body.t = function
    | Actions (label, instrs) -> instructions label instrs
    | Block (label, body) -> Body.block (emit (Some label :: context) body)
    | Loop (label, body) -> Body.loop (emit (Some label :: context) body)
    | If (cond, yes, no) ->
        operand frame cond
        @ Body.if_ (emit (None :: context) yes) (emit (None :: context) no)
    | Br target -> [ "br " ^ string_of_int (branch_depth target context) ]
    | Switch (value, cases, default) ->
        let depth target = string_of_int (branch_depth target context) in
        operand frame value
        @ [
            (* The default comes last in the label list. *)
            "br_table {"
            ^ String.concat ", " (List.map depth (cases @ [ default ]))
            ^ "}";
          ]
    | Ret (_, value) ->
        Option.fold ~none:[]
          ~some:(fun value ->
            Frame.write frame (Frame.result frame) (operand frame value))
          value
        @ [ "br " ^ string_of_int (List.length context) ]
    | Abort (_, callee, args) ->
        List.concat_map (operand frame) args
        @ [ "call " ^ callee; "unreachable" ]
  in
  Frame.define frame
    ~live:(Live.live_in liveness (Cfg.entry cfg))
    (emit [] structured @ [ "unreachable" ])

let class_ (c : Loir.Class.t) =
  let ptrs =
    List.filter_map Fun.id
      (List.mapi
         (fun index (f : Loir.Field.t) ->
           if f.ty = TPtr then Some (Abi_constants.field_offset index) else None)
         c.fields)
  in
  let rodata symbol contents = { Data.symbol; section = Rodata; contents } in
  [
    rodata (Abi_constants.name_symbol c.name) [ Ascii c.name; Byte 0 ];
    rodata
      (Abi_constants.pointers_symbol c.name)
      (List.map (fun o -> Data.Int32 o) ptrs);
    rodata
      (Abi_constants.vtable_symbol c.name)
      (List.map
         (fun (m : Loir.Method_ref.t) ->
           Data.Address (Abi_constants.method_symbol ~owner:m.owner m.name))
         c.vtable);
    rodata
      (Abi_constants.class_symbol c.name)
      [
        Address (Abi_constants.name_symbol c.name);
        Int32 (String.length c.name);
        (match c.parent with
        | None -> Int32 0
        | Some parent -> Address (Abi_constants.class_symbol parent));
        Int32
          (Abi_constants.header_size
          + (4 * List.length c.fields)
          + if c.name = "Output" then 4 else 0);
        Address (Abi_constants.pointers_symbol c.name);
        Int32 (List.length ptrs);
        Int32 (List.length c.vtable);
        Address (Abi_constants.vtable_symbol c.name);
      ];
  ]

let program (program : Loir.t) : Assembly.t =
  let names =
    List.concat_map
      (fun (f : Loir.Func.t) ->
        List.concat_map
          (fun (b : Loir.Block.t) ->
            List.filter_map
              (function
                | Loir.Instr.Nullcheck { method_name; _ } -> Some method_name
                | _ -> None)
              b.instrs)
          f.blocks)
      program.functions
    |> List.sort_uniq String.compare
  in
  let skeleton =
    Skeleton.assembly ~literals:(List.map literal_object program.literals)
  in
  let functions = skeleton.functions @ List.map function_ program.functions in
  let bytes value =
    {
      Data.symbol = Abi_constants.literal_symbol value;
      section = Rodata;
      contents = [ Bytes value ];
    }
  in
  let literal value =
    {
      Data.symbol = literal_object value;
      section = Rodata;
      contents =
        [
          Address "LO_STRING_CLASS";
          Int32 0;
          Int32 0;
          Int32 (String.length value);
          Bytes value;
        ];
    }
  in
  {
    declarations =
      skeleton.declarations
      @ List.map
          (fun (f : Func.t) -> Decl.Functype (f.symbol, f.signature))
          functions;
    functions;
    data =
      skeleton.data
      @ List.concat_map class_ program.classes
      @ List.map bytes names
      @ List.map literal program.literals;
  }
