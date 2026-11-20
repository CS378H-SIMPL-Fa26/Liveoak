module Loir = Liveoak_ir.Loir

(* Variables and temporaries occupy separate namespaces in LOIR. Only TPtr
   homes participate: a TAddr has pointer width but must never be traced. *)
module Value = struct
  type t = Var of string | Temp of string

  let compare = compare
end

module Value_set = Set.Make (Value)
module Label_map = Map.Make (String)

type block = {
  entry : Value_set.t;
  before : Value_set.t list;
  terminator : Value_set.t;
}

type t = block Label_map.t

let entry liveness label = (Label_map.find label liveness).entry
let before liveness label = (Label_map.find label liveness).before

let before_terminator liveness label =
  (Label_map.find label liveness).terminator

let analyze (func : Loir.Func.t) =
  let pointers =
    let add kind values set =
      List.fold_left
        (fun set (name, ty) ->
          if ty = Loir.TPtr then Value_set.add (kind name) set else set)
        set values
    in
    Value_set.empty
    |> add (fun name -> Value.Var name) (func.params @ func.locals)
    |> add (fun name -> Value.Temp name) func.temps
  in
  let operand : Loir.Operand.t -> Value_set.t = function
    | Var name -> Value_set.inter pointers (Value_set.singleton (Var name))
    | Temp name -> Value_set.inter pointers (Value_set.singleton (Temp name))
    | Global _ | Str _ | Int _ | Bool _ | Null -> Value_set.empty
  in
  let operands values =
    List.fold_left
      (fun set value -> Value_set.union set (operand value))
      Value_set.empty values
  in
  let uses : Loir.Instr.t -> Value_set.t = function
    | Binary { lhs; rhs; _ } -> operands [ lhs; rhs ]
    | Unary { operand = value; _ } | Copy { src = value; _ } -> operand value
    | Load { base; _ } -> operand base
    | Store { base; value; _ } | Gc_write_barrier { base; value; _ } ->
        operands [ base; value ]
    | Call { args; _ } -> operands args
    | Call_indirect { callee; args; _ } -> operands (callee :: args)
    | Nullcheck { ptr; _ } -> operand ptr
    | Keep_alive vars -> operands (List.map (fun v -> Loir.Operand.Var v) vars)
  in
  let define : Loir.Instr.t -> Value.t option = function
    | Binary { dest; _ } | Unary { dest; _ } | Load { dest; _ } ->
        Some (Temp dest)
    | Copy { dest; _ } -> Some (Var dest)
    | Call { dest; _ } | Call_indirect { dest; _ } ->
        Option.map (fun name -> Value.Temp name) dest
    | Store _ | Gc_write_barrier _ | Nullcheck _ | Keep_alive _ -> None
  in
  let transfer instr after =
    let remaining =
      Option.fold ~none:after
        ~some:(fun value -> Value_set.remove value after)
        (define instr)
    in
    Value_set.union (uses instr) remaining
  in
  let terminator entries : Loir.Terminator.t -> Value_set.t = function
    | Br label -> Label_map.find label entries
    | Cbr { cond; if_true; if_false } ->
        Value_set.union (operand cond)
          (Value_set.union
             (Label_map.find if_true entries)
             (Label_map.find if_false entries))
    | Ret value -> Option.fold ~none:Value_set.empty ~some:operand value
    | Abort { args; _ } -> operands args
  in
  let initial =
    List.fold_left
      (fun entries (block : Loir.Block.t) ->
        Label_map.add block.label Value_set.empty entries)
      Label_map.empty func.blocks
  in
  let rec solve entries =
    let next =
      List.fold_left
        (fun entries (block : Loir.Block.t) ->
          let live =
            List.fold_right transfer block.instrs
              (terminator entries block.terminator)
          in
          Label_map.add block.label live entries)
        entries (List.rev func.blocks)
    in
    if Label_map.equal Value_set.equal entries next then next else solve next
  in
  let entries = solve initial in
  List.fold_left
    (fun result (block : Loir.Block.t) ->
      let _, before =
        List.fold_right
          (fun instr (after, before) ->
            let live = transfer instr after in
            (live, live :: before))
          block.instrs
          (terminator entries block.terminator, [])
      in
      Label_map.add block.label
        {
          entry = Label_map.find block.label entries;
          before;
          terminator = terminator entries block.terminator;
        }
        result)
    Label_map.empty func.blocks
