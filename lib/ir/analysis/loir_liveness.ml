open Loir

module Vreg = struct
  type t = Temp of temp | Var of var

  let compare = Stdlib.compare
end

module Vreg_set = Set.Make (Vreg)
module Vreg_map = Map.Make (Vreg)
module Position_set = Set.Make (Int)

type point = { block : label; instruction_index : int }

module Point_order = struct
  type t = point

  let compare = Stdlib.compare
end

module Point_map = Map.Make (Point_order)
module Position_map = Map.Make (Int)

type operation = Instruction of Instr.t | Terminator of Terminator.t
type use_def = { use : Vreg_set.t; def : Vreg_set.t }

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

type live_interval = {
  first : int;
  last : int;
  holes : Position_set.t;
}

type error =
  | Cfg_mismatch of symbol
  | Unreachable_blocks of label list
  | Unknown_vreg of Vreg.t

type t = {
  blocks : block_facts Loir_cfg.Label_map.t;
  instructions : instruction_facts list;
  by_point : instruction_facts Point_map.t;
  by_position : instruction_facts Position_map.t;
  types : ty Vreg_map.t;
  ranges : Position_set.t Vreg_map.t;
  intervals : live_interval Vreg_map.t;
}

let empty : use_def = { use = Vreg_set.empty; def = Vreg_set.empty }

let vreg_of_operand = function
  | Operand.Temp name -> Some (Vreg.Temp name)
  | Var name -> Some (Vreg.Var name)
  | Global _ | Str _ | Int _ | Bool _ | Null -> None

let uses_of_operands operands =
  List.fold_left
    (fun uses operand ->
      match vreg_of_operand operand with
      | Some vreg -> Vreg_set.add vreg uses
      | None -> uses)
    Vreg_set.empty operands

let use_def_of_instruction = function
  | Instr.Binary { dest; lhs; rhs; _ } ->
      {
        use = uses_of_operands [ lhs; rhs ];
        def = Vreg_set.singleton (Vreg.Temp dest);
      }
  | Unary { dest; operand; _ } ->
      {
        use = uses_of_operands [ operand ];
        def = Vreg_set.singleton (Vreg.Temp dest);
      }
  | Copy { dest; src } ->
      {
        use = uses_of_operands [ src ];
        def = Vreg_set.singleton (Vreg.Var dest);
      }
  | Load { dest; base; _ } ->
      {
        use = uses_of_operands [ base ];
        def = Vreg_set.singleton (Vreg.Temp dest);
      }
  | Store { base; value; _ } | Gc_write_barrier { base; value; _ } ->
      { use = uses_of_operands [ base; value ]; def = Vreg_set.empty }
  | Call { dest; args; _ } ->
      {
        use = uses_of_operands args;
        def =
          (match dest with
          | Some name -> Vreg_set.singleton (Vreg.Temp name)
          | None -> Vreg_set.empty);
      }
  | Call_indirect { dest; callee; args; _ } ->
      {
        use = uses_of_operands (callee :: args);
        def =
          (match dest with
          | Some name -> Vreg_set.singleton (Vreg.Temp name)
          | None -> Vreg_set.empty);
      }
  | Nullcheck { ptr; _ } ->
      { use = uses_of_operands [ ptr ]; def = Vreg_set.empty }

let use_def_of_terminator = function
  | Terminator.Br _ -> empty
  | Cbr { cond; _ } ->
      { use = uses_of_operands [ cond ]; def = Vreg_set.empty }
  | Ret operand ->
      {
        use =
          (match operand with
          | Some operand -> uses_of_operands [ operand ]
          | None -> Vreg_set.empty);
        def = Vreg_set.empty;
      }
  | Abort { args; _ } ->
      { use = uses_of_operands args; def = Vreg_set.empty }

let compose (left : use_def) (right : use_def) : use_def =
  {
    use = Vreg_set.union left.use (Vreg_set.diff right.use left.def);
    def = Vreg_set.union left.def right.def;
  }

let operations_of_block (block : Block.t) =
  List.map (fun instr -> Instruction instr) block.instrs
  @ [ Terminator block.terminator ]

let use_def_of_operation = function
  | Instruction instr -> use_def_of_instruction instr
  | Terminator terminator -> use_def_of_terminator terminator

let use_def_of_block block =
  List.fold_left
    (fun summary operation -> compose summary (use_def_of_operation operation))
    empty (operations_of_block block)

let type_map (func : Func.t) =
  let add_vars types bindings =
    List.fold_left
      (fun types (name, ty) -> Vreg_map.add (Vreg.Var name) ty types)
      types bindings
  in
  let types = add_vars Vreg_map.empty (func.params @ func.locals) in
  List.fold_left
    (fun types (name, ty) -> Vreg_map.add (Vreg.Temp name) ty types)
    types func.temps

let labels_of_func (func : Func.t) =
  List.map (fun (block : Block.t) -> block.label) func.blocks

let validate_cfg func cfg =
  if
    not (String.equal func.Func.name (Loir_cfg.function_name cfg))
    || labels_of_func func <> Loir_cfg.labels cfg
  then Error (Cfg_mismatch func.name)
  else
    let unreachable =
      List.filter
        (fun label ->
          not (Loir_cfg.Label_set.mem label (Loir_cfg.reachable cfg)))
        (Loir_cfg.labels cfg)
    in
    if unreachable = [] then Ok () else Error (Unreachable_blocks unreachable)

let validate_vregs types summaries =
  let referenced =
    List.fold_left
      (fun all ({ use; def } : use_def) ->
        Vreg_set.union all (Vreg_set.union use def))
      Vreg_set.empty summaries
  in
  match
    Vreg_set.elements referenced
    |> List.find_opt (fun vreg -> not (Vreg_map.mem vreg types))
  with
  | Some vreg -> Error (Unknown_vreg vreg)
  | None -> Ok ()

let solve_blocks func cfg (summaries : use_def Loir_cfg.Label_map.t) =
  let initial_sets =
    List.fold_left
      (fun map label -> Loir_cfg.Label_map.add label Vreg_set.empty map)
      Loir_cfg.Label_map.empty (Loir_cfg.labels cfg)
  in
  let live_in = ref initial_sets in
  let live_out = ref initial_sets in
  let queue = Queue.create () in
  let in_queue = ref Loir_cfg.Label_set.empty in
  List.iter
    (fun label ->
      Queue.add label queue;
      in_queue := Loir_cfg.Label_set.add label !in_queue)
    (Loir_cfg.postorder cfg);
  while not (Queue.is_empty queue) do
    let label = Queue.take queue in
    in_queue := Loir_cfg.Label_set.remove label !in_queue;
    let out =
      List.fold_left
        (fun out (edge : Loir_cfg.edge) ->
          Vreg_set.union out
            (Loir_cfg.Label_map.find edge.target !live_in))
        Vreg_set.empty (Loir_cfg.successors cfg label)
    in
    live_out := Loir_cfg.Label_map.add label out !live_out;
    let summary : use_def = Loir_cfg.Label_map.find label summaries in
    let new_in =
      Vreg_set.union summary.use (Vreg_set.diff out summary.def)
    in
    let old_in = Loir_cfg.Label_map.find label !live_in in
    if not (Vreg_set.equal new_in old_in) then (
      live_in := Loir_cfg.Label_map.add label new_in !live_in;
      List.iter
        (fun (edge : Loir_cfg.edge) ->
          let predecessor = edge.source in
          if not (Loir_cfg.Label_set.mem predecessor !in_queue) then (
            Queue.add predecessor queue;
            in_queue := Loir_cfg.Label_set.add predecessor !in_queue))
        (Loir_cfg.predecessors cfg label))
  done;
  List.fold_left
    (fun blocks (block : Block.t) ->
      let summary : use_def =
        Loir_cfg.Label_map.find block.label summaries
      in
      Loir_cfg.Label_map.add block.label
        {
          use = summary.use;
          def = summary.def;
          live_in = Loir_cfg.Label_map.find block.label !live_in;
          live_out = Loir_cfg.Label_map.find block.label !live_out;
        }
        blocks)
    Loir_cfg.Label_map.empty func.Func.blocks

type positioned_operation = {
  point : point;
  position : int;
  operation : operation;
}

let position_operations blocks_by_label cfg =
  let next = ref 1 in
  List.concat_map
    (fun label ->
      let block = Loir_cfg.Label_map.find label blocks_by_label in
      List.mapi
        (fun instruction_index operation ->
          let positioned =
            {
              point = { block = label; instruction_index };
              position = !next;
              operation;
            }
          in
          incr next;
          positioned)
        (operations_of_block block))
    (Loir_cfg.reverse_postorder cfg)

let instruction_liveness positioned block_results cfg =
  let by_block =
    List.fold_left
      (fun map positioned ->
        Loir_cfg.Label_map.update positioned.point.block
          (function
            | None -> Some [ positioned ]
            | Some operations -> Some (positioned :: operations))
          map)
      Loir_cfg.Label_map.empty positioned
    |> Loir_cfg.Label_map.map List.rev
  in
  List.concat_map
    (fun label ->
      let live =
        ref (Loir_cfg.Label_map.find label block_results).live_out
      in
      let facts_rev = ref [] in
      List.iter
        (fun positioned ->
          let ({ use; def } : use_def) =
            use_def_of_operation positioned.operation
          in
          let after = !live in
          let before = Vreg_set.union use (Vreg_set.diff after def) in
          facts_rev :=
            {
              point = positioned.point;
              position = positioned.position;
              operation = positioned.operation;
              use;
              def;
              before;
              after;
            }
            :: !facts_rev;
          live := before)
        (List.rev (Loir_cfg.Label_map.find label by_block));
      !facts_rev)
    (Loir_cfg.reverse_postorder cfg)

let build_ranges types (instructions : instruction_facts list) =
  let ranges = Vreg_map.map (fun _ -> Position_set.empty) types in
  List.fold_left
    (fun ranges (facts : instruction_facts) ->
      let passing = Vreg_set.inter facts.before facts.after in
      let members =
        Vreg_set.union facts.use (Vreg_set.union facts.def passing)
      in
      Vreg_set.fold
        (fun vreg ranges ->
          Vreg_map.update vreg
            (function
              | None -> Some (Position_set.singleton facts.position)
              | Some positions ->
                  Some (Position_set.add facts.position positions))
            ranges)
        members ranges)
    ranges instructions

let interval_of_range range =
  if Position_set.is_empty range then None
  else
    let first = Position_set.min_elt range in
    let last = Position_set.max_elt range in
    let rec collect_holes position holes =
      if position > last then holes
      else
        collect_holes (position + 1)
          (if Position_set.mem position range then holes
           else Position_set.add position holes)
    in
    Some { first; last; holes = collect_holes first Position_set.empty }

let analyze func cfg =
  match validate_cfg func cfg with
  | Error error -> Error error
  | Ok () ->
      let types = type_map func in
      let blocks_by_label, summaries, summary_list =
        List.fold_left
          (fun (blocks, summaries, summary_list) (block : Block.t) ->
            let summary = use_def_of_block block in
            ( Loir_cfg.Label_map.add block.label block blocks,
              Loir_cfg.Label_map.add block.label summary summaries,
              summary :: summary_list ))
          (Loir_cfg.Label_map.empty, Loir_cfg.Label_map.empty, []) func.Func.blocks
      in
      (match validate_vregs types summary_list with
      | Error error -> Error error
      | Ok () ->
          let blocks = solve_blocks func cfg summaries in
          let positioned = position_operations blocks_by_label cfg in
          let instructions = instruction_liveness positioned blocks cfg in
          let by_point, by_position =
            List.fold_left
              (fun (by_point, by_position) (facts : instruction_facts) ->
                ( Point_map.add facts.point facts by_point,
                  Position_map.add facts.position facts by_position ))
              (Point_map.empty, Position_map.empty) instructions
          in
          let ranges = build_ranges types instructions in
          let intervals =
            Vreg_map.fold
              (fun vreg range intervals ->
                match interval_of_range range with
                | None -> intervals
                | Some interval -> Vreg_map.add vreg interval intervals)
              ranges Vreg_map.empty
          in
          Ok
            {
              blocks;
              instructions;
              by_point;
              by_position;
              types;
              ranges;
              intervals;
            })

let block_facts analysis label =
  Loir_cfg.Label_map.find_opt label analysis.blocks

let instructions analysis = analysis.instructions
let instruction_facts analysis point = Point_map.find_opt point analysis.by_point

let facts_at_position analysis position =
  Position_map.find_opt position analysis.by_position

let type_of_vreg analysis vreg = Vreg_map.find_opt vreg analysis.types

let live_range analysis vreg =
  match Vreg_map.find_opt vreg analysis.ranges with
  | Some range -> range
  | None -> Position_set.empty

let live_interval analysis vreg = Vreg_map.find_opt vreg analysis.intervals
let ranges analysis = analysis.ranges
let intervals analysis = analysis.intervals

let roots_before analysis point =
  match instruction_facts analysis point with
  | None -> Vreg_set.empty
  | Some facts ->
      Vreg_set.filter
        (fun vreg -> type_of_vreg analysis vreg = Some TPtr)
        facts.before

let pp_vreg ppf = function
  | Vreg.Temp name -> Format.fprintf ppf "temp %s" name
  | Var name -> Format.fprintf ppf "var %s" name

let pp_error ppf = function
  | Cfg_mismatch function_name ->
      Format.fprintf ppf "CFG does not describe function %s" function_name
  | Unreachable_blocks labels ->
      Format.fprintf ppf "unreachable blocks must be removed before liveness: %s"
        (String.concat ", " labels)
  | Unknown_vreg vreg ->
      Format.fprintf ppf "undeclared virtual register %a" pp_vreg vreg
