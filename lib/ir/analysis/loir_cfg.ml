open Loir
module Label_set = Set.Make (String)
module Label_map = Map.Make (String)

type edge_kind =
  | Unconditional
  | True_branch
  | False_branch
  | Case of int
  | Default

type edge = { source : label; target : label; kind : edge_kind }

type node = {
  block : Block.t;
  successors : edge list;
  predecessors : edge list;
}

type error =
  | Empty_function of symbol
  | Duplicate_label of label
  | Missing_target of { source : label; target : label }

type t = {
  function_name : symbol;
  entry : label;
  labels : label list;
  nodes : node Label_map.t;
  edges : edge list;
  reachable : Label_set.t;
  preorder : label list;
  postorder : label list;
  reverse_postorder : label list;
  back_edges : edge list;
}

let edges_of_terminator source = function
  | Terminator.Br target -> [ { source; target; kind = Unconditional } ]
  | Cbr { if_true; if_false; _ } ->
      [
        { source; target = if_true; kind = True_branch };
        { source; target = if_false; kind = False_branch };
      ]
  | Suspend { resume; _ } ->
      [ { source; target = resume; kind = Unconditional } ]
  | Switch { cases; default; _ } ->
      List.mapi
        (fun index target -> { source; target; kind = Case index })
        cases
      @ [ { source; target = default; kind = Default } ]
  | Ret _ | Abort _ -> []

let graph_orders nodes entry =
  let visited = ref Label_set.empty in
  let active = ref Label_set.empty in
  let preorder_rev = ref [] in
  let reverse_postorder = ref [] in
  let back_edges_rev = ref [] in
  let rec visit label =
    visited := Label_set.add label !visited;
    active := Label_set.add label !active;
    preorder_rev := label :: !preorder_rev;
    let node = Label_map.find label nodes in
    List.iter
      (fun edge ->
        if Label_set.mem edge.target !active then
          back_edges_rev := edge :: !back_edges_rev
        else if not (Label_set.mem edge.target !visited) then visit edge.target)
      node.successors;
    active := Label_set.remove label !active;
    reverse_postorder := label :: !reverse_postorder
  in
  visit entry;
  ( !visited,
    List.rev !preorder_rev,
    List.rev !reverse_postorder,
    !reverse_postorder,
    List.rev !back_edges_rev )

let build (func : Func.t) =
  match func.blocks with
  | [] -> Error [ Empty_function func.name ]
  | entry_block :: _ ->
      let block_index, errors_rev =
        List.fold_left
          (fun (index, errors) (block : Block.t) ->
            if Label_map.mem block.label index then
              (index, Duplicate_label block.label :: errors)
            else (Label_map.add block.label block index, errors))
          (Label_map.empty, []) func.blocks
      in
      let all_edges =
        List.concat_map
          (fun (block : Block.t) ->
            edges_of_terminator block.label block.terminator)
          func.blocks
      in
      let errors_rev =
        List.fold_left
          (fun errors edge ->
            if Label_map.mem edge.target block_index then errors
            else
              Missing_target { source = edge.source; target = edge.target }
              :: errors)
          errors_rev all_edges
      in
      if errors_rev <> [] then Error (List.rev errors_rev)
      else
        let successors =
          List.fold_left
            (fun map (block : Block.t) ->
              Label_map.add block.label
                (edges_of_terminator block.label block.terminator)
                map)
            Label_map.empty func.blocks
        in
        let predecessors =
          List.fold_left
            (fun map (block : Block.t) -> Label_map.add block.label [] map)
            Label_map.empty func.blocks
          |> fun map ->
          List.fold_left
            (fun map edge ->
              Label_map.update edge.target
                (function
                  | None -> Some [ edge ]
                  | Some incoming -> Some (edge :: incoming))
                map)
            map all_edges
        in
        let nodes =
          List.fold_left
            (fun map (block : Block.t) ->
              let node =
                {
                  block;
                  successors = Label_map.find block.label successors;
                  predecessors =
                    List.rev (Label_map.find block.label predecessors);
                }
              in
              Label_map.add block.label node map)
            Label_map.empty func.blocks
        in
        let reachable, preorder, postorder, reverse_postorder, back_edges =
          graph_orders nodes entry_block.label
        in
        Ok
          {
            function_name = func.name;
            entry = entry_block.label;
            labels = List.map (fun (block : Block.t) -> block.label) func.blocks;
            nodes;
            edges = all_edges;
            reachable;
            preorder;
            postorder;
            reverse_postorder;
            back_edges;
          }

let function_name graph = graph.function_name
let entry graph = graph.entry
let labels graph = graph.labels
let find_node graph label = Label_map.find_opt label graph.nodes

let successors graph label =
  match find_node graph label with Some node -> node.successors | None -> []

let predecessors graph label =
  match find_node graph label with Some node -> node.predecessors | None -> []

let edges graph = graph.edges
let reachable graph = graph.reachable
let preorder graph = graph.preorder
let postorder graph = graph.postorder
let reverse_postorder graph = graph.reverse_postorder
let back_edges graph = graph.back_edges

let layout graph =
  let unreachable =
    List.filter
      (fun label -> not (Label_set.mem label graph.reachable))
      graph.labels
  in
  graph.reverse_postorder @ unreachable

let pp_error ppf = function
  | Empty_function name ->
      Format.fprintf ppf "function %s contains no basic blocks" name
  | Duplicate_label label ->
      Format.fprintf ppf "duplicate basic-block label %s" label
  | Missing_target { source; target } ->
      Format.fprintf ppf "block %s branches to missing block %s" source target

let pp_edge ppf edge =
  let kind =
    match edge.kind with
    | Unconditional -> ""
    | True_branch -> "true:"
    | False_branch -> "false:"
    | Case index -> string_of_int index ^ ":"
    | Default -> "default:"
  in
  Format.fprintf ppf "%s%s" kind edge.target

let pp ppf graph =
  Format.fprintf ppf "cfg %s entry %s@." graph.function_name graph.entry;
  List.iter
    (fun label ->
      let node = Label_map.find label graph.nodes in
      Format.fprintf ppf "  %s -> %a%s@." label
        (Format.pp_print_list
           ~pp_sep:(fun ppf () -> Format.fprintf ppf ", ")
           pp_edge)
        node.successors
        (if Label_set.mem label graph.reachable then "" else " [unreachable]"))
    graph.labels
