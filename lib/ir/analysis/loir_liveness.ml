module Cfg = Loir_cfg
module Label_map = Cfg.Label_map
module Label_set = Cfg.Label_set

module Value = struct
  type t = Var of Loir.var | Temp of Loir.temp

  let compare = compare
end

module Value_set = Set.Make (Value)

type block = {
  live_in : Value_set.t;
  before : Value_set.t list;
  terminator : Value_set.t;
}

type t = block Label_map.t

let operand : Loir.Operand.t -> Value_set.t = function
  | Var name -> Value_set.singleton (Var name)
  | Temp name -> Value_set.singleton (Temp name)
  | Global _ | Str _ | Int _ | Bool _ | Null -> Value_set.empty

let operands values =
  List.fold_left
    (fun set value -> Value_set.union set (operand value))
    Value_set.empty values

let uses : Loir.Instr.t -> Value_set.t = function
  | Binary { lhs; rhs; _ } -> operands [ lhs; rhs ]
  | Unary { operand = value; _ } | Copy { src = value; _ } -> operand value
  | Load { base; _ } -> operand base
  | Store { base; value; _ } | Gc_write_barrier { base; value; _ } ->
      operands [ base; value ]
  | Call { args; _ } -> operands args
  | Call_indirect { callee; args; _ } -> operands (callee :: args)
  | Nullcheck { ptr; _ } -> operand ptr
  | Source_line _ | Keep_alive _ -> Value_set.empty

let definition : Loir.Instr.t -> Value.t option = function
  | Binary { dest; _ } | Unary { dest; _ } | Load { dest; _ } ->
      Some (Temp dest)
  | Copy { dest; _ } -> Some (Var dest)
  | Call { dest; _ } | Call_indirect { dest; _ } ->
      Option.map (fun name -> Value.Temp name) dest
  | Store _ | Gc_write_barrier _ | Nullcheck _ | Source_line _ | Keep_alive _ ->
      None

(* What the block's exit reads: the terminator's operands. *)
let exit_uses (block : Loir.Block.t) =
  match block.terminator with
  | Br _ -> Value_set.empty
  | Cbr { cond; _ } -> operand cond
  | Ret value -> Option.fold ~none:Value_set.empty ~some:operand value
  | Abort { args; _ } -> operands args
  | Suspend { value; _ } | Switch { value; _ } -> operand value

(* Every [Keep_alive]'s variables, which are live everywhere. *)
let kept blocks =
  List.fold_left
    (fun set (block : Loir.Block.t) ->
      List.fold_left
        (fun set -> function
          | Loir.Instr.Keep_alive vars ->
              Value_set.union set
                (Value_set.of_list (List.map (fun v -> Value.Var v) vars))
          | _ -> set)
        set block.instrs)
    Value_set.empty blocks

let transfer instr after =
  let after =
    Option.fold ~none:after
      ~some:(fun value -> Value_set.remove value after)
      (definition instr)
  in
  Value_set.union (uses instr) after

(* The block read as one operation, [live_in = use + (live_out - def)]. *)
let summarize (block : Loir.Block.t) =
  List.fold_right
    (fun instr (use, def) ->
      let def' =
        Option.fold ~none:Value_set.empty ~some:Value_set.singleton
          (definition instr)
      in
      ( Value_set.union (uses instr) (Value_set.diff use def'),
        Value_set.union def def' ))
    block.instrs
    (exit_uses block, Value_set.empty)

let analyze cfg =
  let block label = (Option.get (Cfg.find_node cfg label)).block in
  let summaries =
    List.fold_left
      (fun map label -> Label_map.add label (summarize (block label)) map)
      Label_map.empty (Cfg.labels cfg)
  in
  let live_in = ref (Label_map.map (fun _ -> Value_set.empty) summaries) in
  let live_out label =
    (* A Suspend's receive var is written by the resume that lands in its
       successor, not carried across the suspension, so it dies on that edge. *)
    let killed =
      match (block label).terminator with
      | Suspend { receive = Some var; _ } -> Value_set.singleton (Value.Var var)
      | _ -> Value_set.empty
    in
    List.fold_left
      (fun out (edge : Cfg.edge) ->
        Value_set.union out
          (Value_set.diff (Label_map.find edge.target !live_in) killed))
      Value_set.empty (Cfg.successors cfg label)
  in
  (* A worklist seeded in postorder: successors settle before predecessors. *)
  let queue = Queue.create () in
  let queued = ref Label_set.empty in
  let enqueue label =
    if not (Label_set.mem label !queued) then (
      Queue.add label queue;
      queued := Label_set.add label !queued)
  in
  List.iter enqueue (Cfg.postorder cfg);
  List.iter enqueue (Cfg.labels cfg);
  while not (Queue.is_empty queue) do
    let label = Queue.take queue in
    queued := Label_set.remove label !queued;
    let use, def = Label_map.find label summaries in
    let next = Value_set.union use (Value_set.diff (live_out label) def) in
    if not (Value_set.equal next (Label_map.find label !live_in)) then (
      live_in := Label_map.add label next !live_in;
      List.iter
        (fun (edge : Cfg.edge) -> enqueue edge.source)
        (Cfg.predecessors cfg label))
  done;
  (* Without the kept variables, the solution above; they join every set
     afterwards, so no write of one ends its life. *)
  let kept = kept (List.map block (Cfg.labels cfg)) in
  let everywhere = Value_set.union kept in
  Label_map.mapi
    (fun label live_in ->
      let block = block label in
      let terminator = Value_set.union (exit_uses block) (live_out label) in
      let _, before =
        List.fold_right
          (fun instr (after, before) ->
            let live = transfer instr after in
            (live, everywhere live :: before))
          block.instrs (terminator, [])
      in
      {
        live_in = everywhere live_in;
        before;
        terminator = everywhere terminator;
      })
    !live_in

let live_in t label = (Label_map.find label t).live_in
let before t label = (Label_map.find label t).before
let before_terminator t label = (Label_map.find label t).terminator
