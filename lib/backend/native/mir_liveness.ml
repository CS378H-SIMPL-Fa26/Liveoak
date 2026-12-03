module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Label_map = Cfg.Label_map
module Label_set = Cfg.Label_set
module Vreg_set = Mir.Vreg_set
module Vreg_map = Mir.Vreg_map

type point = { block : Loir.label; instruction_index : int }

module Point_map = Map.Make (struct
  type t = point

  let compare = Stdlib.compare
end)

type operation = Instruction of Mir.instr | Terminator of Mir.terminator

type block_facts = {
  use : Vreg_set.t;
  def : Vreg_set.t;
  live_in : Vreg_set.t;
  live_out : Vreg_set.t;
}

type instruction_facts = {
  point : point;
  position : int;
  operation : operation;
  use : Vreg_set.t;
  def : Vreg_set.t;
  before : Vreg_set.t;
  after : Vreg_set.t;
}

type range = { from : int; until : int }
type block_span = { label : Loir.label; first : int; last : int }

let input position = 2 * position
let output position = (2 * position) + 1

type t = {
  instructions : instruction_facts list;
  by_point : instruction_facts Point_map.t;
  blocks : block_span list;
  ranges : range list Vreg_map.t;
  back_edges : (Loir.label * Loir.label) list;
}

let use_def = function
  | Instruction instr -> Mir.use_def instr
  | Terminator terminator -> (Mir.terminator_uses terminator, Vreg_set.empty)

let operations (block : Mir.block) =
  List.map (fun instr -> Instruction instr) block.instrs
  @ [ Terminator block.terminator ]

(* The block read as one operation: what it reads before writing, and
   everything it writes. *)
let summarize block =
  List.fold_left
    (fun (use, def) operation ->
      let use', def' = use_def operation in
      (Vreg_set.union use (Vreg_set.diff use' def), Vreg_set.union def def'))
    (Vreg_set.empty, Vreg_set.empty)
    (operations block)

(* The worklist solution of the backward equations, seeded in postorder. *)
let solve_blocks cfg summaries =
  let empty_sets =
    List.fold_left
      (fun map label -> Label_map.add label Vreg_set.empty map)
      Label_map.empty (Cfg.labels cfg)
  in
  let live_in = ref empty_sets in
  let live_out = ref empty_sets in
  let queue = Queue.create () in
  let queued = ref Label_set.empty in
  let enqueue label =
    if not (Label_set.mem label !queued) then (
      Queue.add label queue;
      queued := Label_set.add label !queued)
  in
  List.iter enqueue (Cfg.postorder cfg);
  while not (Queue.is_empty queue) do
    let label = Queue.take queue in
    queued := Label_set.remove label !queued;
    let out =
      List.fold_left
        (fun out (edge : Cfg.edge) ->
          Vreg_set.union out (Label_map.find edge.target !live_in))
        Vreg_set.empty (Cfg.successors cfg label)
    in
    live_out := Label_map.add label out !live_out;
    let use, def = Label_map.find label summaries in
    let new_in = Vreg_set.union use (Vreg_set.diff out def) in
    if not (Vreg_set.equal new_in (Label_map.find label !live_in)) then (
      live_in := Label_map.add label new_in !live_in;
      List.iter
        (fun (edge : Cfg.edge) -> enqueue edge.source)
        (Cfg.predecessors cfg label))
  done;
  Label_map.mapi
    (fun label (use, def) ->
      {
        use;
        def;
        live_in = Label_map.find label !live_in;
        live_out = Label_map.find label !live_out;
      })
    summaries

(* Walk each block backward from its live-out set; number forward. The kept
   registers join every set afterwards, so no write of one ends its life. *)
let instruction_liveness (f : Mir.func) code blocks =
  let everywhere = Vreg_set.union f.kept in
  let next = ref 1 in
  List.concat_map
    (fun label ->
      let positioned =
        List.mapi
          (fun instruction_index operation ->
            let position = !next in
            incr next;
            ({ block = label; instruction_index }, position, operation))
          (operations (Label_map.find label code))
      in
      let live = ref (Label_map.find label blocks).live_out in
      List.fold_left
        (fun facts (point, position, operation) ->
          let use, def = use_def operation in
          let after = !live in
          let before = Vreg_set.union use (Vreg_set.diff after def) in
          live := before;
          {
            point;
            position;
            operation;
            use;
            def;
            before = everywhere before;
            after = everywhere after;
          }
          :: facts)
        [] (List.rev positioned))
    (List.map (fun (block : Mir.block) -> block.label) f.blocks)

(* The sub-points a register occupies, merged into maximal runs. *)
let build_ranges (f : Mir.func) instructions =
  let add vreg point occupied =
    Vreg_map.update vreg
      (fun points -> Some (point :: Option.value points ~default:[]))
      occupied
  in
  let occupied =
    List.fold_left
      (fun occupied (facts : instruction_facts) ->
        let occupied =
          Vreg_set.fold
            (fun vreg -> add vreg (input facts.position))
            facts.before occupied
        in
        Vreg_set.fold
          (fun vreg -> add vreg (output facts.position))
          (Vreg_set.union facts.after facts.def)
          occupied)
      Vreg_map.empty instructions
  in
  (* The prologue writes the parameters the entry block reads. *)
  let occupied =
    match instructions with
    | entry :: _ ->
        List.fold_left
          (fun occupied param ->
            if Vreg_set.mem param entry.before then add param 1 occupied
            else occupied)
          occupied f.params
    | [] -> occupied
  in
  Vreg_map.map
    (fun points ->
      List.fold_left
        (fun ranges point ->
          match ranges with
          | { from; until } :: rest when until = point ->
              { from; until = point + 1 } :: rest
          | ranges -> { from = point; until = point + 1 } :: ranges)
        []
        (List.sort_uniq Int.compare points)
      |> List.rev)
    occupied

let block_spans instructions =
  List.fold_left
    (fun spans (facts : instruction_facts) ->
      match spans with
      | span :: rest when span.label = facts.point.block ->
          { span with last = facts.position } :: rest
      | spans ->
          {
            label = facts.point.block;
            first = facts.position;
            last = facts.position;
          }
          :: spans)
    [] instructions
  |> List.rev

let analyze cfg (f : Mir.func) =
  let code =
    List.fold_left
      (fun code (block : Mir.block) -> Label_map.add block.label block code)
      Label_map.empty f.blocks
  in
  if
    List.sort compare (Cfg.labels cfg)
    <> List.sort compare (List.map fst (Label_map.bindings code))
  then invalid_arg ("machine code does not match the graph of " ^ f.name);
  let blocks = solve_blocks cfg (Label_map.map summarize code) in
  let instructions = instruction_liveness f code blocks in
  let by_point =
    List.fold_left
      (fun by_point (facts : instruction_facts) ->
        Point_map.add facts.point facts by_point)
      Point_map.empty instructions
  in
  {
    instructions;
    by_point;
    blocks = block_spans instructions;
    ranges = build_ranges f instructions;
    back_edges =
      List.map
        (fun (edge : Cfg.edge) -> (edge.source, edge.target))
        (Cfg.back_edges cfg);
  }

let instructions t = t.instructions
let instruction_facts t point = Point_map.find_opt point t.by_point
let blocks t = t.blocks
let back_edges t = t.back_edges
let ranges t vreg = Option.value (Vreg_map.find_opt vreg t.ranges) ~default:[]

let live_at_calls t =
  List.fold_left
    (fun live facts ->
      match facts.operation with
      | Instruction (Mir.Call _) | Terminator (Mir.Abort _) ->
          Vreg_set.union live facts.before
      | _ -> live)
    Vreg_set.empty t.instructions
