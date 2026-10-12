module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Label_map = Cfg.Label_map
module Label_set = Cfg.Label_set
module Vreg_set = Mir.Vreg_set
module Vreg_map = Mir.Vreg_map
module Position_set = Set.Make (Int)
module Position_map = Map.Make (Int)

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

type live_interval = { first : int; last : int; holes : Position_set.t }

type t = {
  instructions : instruction_facts list;
  by_point : instruction_facts Point_map.t;
  by_position : instruction_facts Position_map.t;
  intervals : live_interval Vreg_map.t;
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

(* Walk each block backward from its live-out set; number forward. *)
let instruction_liveness cfg code blocks =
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
          { point; position; operation; use; def; before; after } :: facts)
        [] (List.rev positioned))
    (Cfg.reverse_postorder cfg)

(* Where a register is read, written, or live straight through. *)
let build_ranges vregs instructions =
  let empty =
    List.fold_left
      (fun ranges vreg -> Vreg_map.add vreg Position_set.empty ranges)
      Vreg_map.empty vregs
  in
  List.fold_left
    (fun ranges (facts : instruction_facts) ->
      let through = Vreg_set.inter facts.before facts.after in
      Vreg_set.fold
        (fun vreg ranges ->
          Vreg_map.update vreg
            (fun positions ->
              Some
                (Position_set.add facts.position
                   (Option.value positions ~default:Position_set.empty)))
            ranges)
        (Vreg_set.union facts.use (Vreg_set.union facts.def through))
        ranges)
    empty instructions

let interval_of_range range =
  if Position_set.is_empty range then None
  else
    let first = Position_set.min_elt range in
    let last = Position_set.max_elt range in
    let holes =
      Seq.ints first
      |> Seq.take (last - first + 1)
      |> Seq.filter (fun position -> not (Position_set.mem position range))
      |> Position_set.of_seq
    in
    Some { first; last; holes }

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
  let instructions = instruction_liveness cfg code blocks in
  let by_point, by_position =
    List.fold_left
      (fun (by_point, by_position) (facts : instruction_facts) ->
        ( Point_map.add facts.point facts by_point,
          Position_map.add facts.position facts by_position ))
      (Point_map.empty, Position_map.empty)
      instructions
  in
  let ranges = build_ranges f.vregs instructions in
  let intervals = Vreg_map.filter_map (fun _ -> interval_of_range) ranges in
  { instructions; by_point; by_position; intervals }

let instructions t = t.instructions
let instruction_facts t point = Point_map.find_opt point t.by_point
let facts_at_position t position = Position_map.find_opt position t.by_position
let live_interval t vreg = Vreg_map.find_opt vreg t.intervals
let intervals t = t.intervals

let crosses_call t =
  List.fold_left
    (fun crossing facts ->
      match facts.operation with
      | Instruction (Mir.Call _) ->
          Vreg_set.union crossing
            (Vreg_set.diff (Vreg_set.inter facts.before facts.after) facts.def)
      | _ -> crossing)
    Vreg_set.empty t.instructions
