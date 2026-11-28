module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Dom = Liveoak_ir.Loir_dominators
module M = Cfg.Label_map
module S = Cfg.Label_set

type t =
  | Actions of Loir.label * Loir.Instr.t list
  | Block of Loir.label * t list
  | Loop of Loir.label * t list
  | If of Loir.Operand.t * t list * t list
  | Br of Loir.label
  | Switch of Loir.Operand.t * Loir.label list * Loir.label
  | Ret of Loir.label * Loir.Operand.t option
  | Abort of Loir.label * Loir.symbol * Loir.Operand.t list

(* Norman Ramsey, Beyond Relooper (ICFP 2022), section 5. Forward joins
   follow enclosing blocks; backedges continue loops. Other successors are
   placed inline. Unlike a dispatcher, this does no dynamic label selection.
   A switch's [br_table] can only name enclosing labels, so each block it
   reaches by a forward edge is treated as a join, which gives it one. *)
let of_cfg cfg =
  let dom = Dom.compute cfg in
  match Dom.irreducible_edges cfg dom with
  | _ :: _ as edges -> Error edges
  | [] ->
      let ranks =
        List.mapi (fun i label -> (label, i)) (Cfg.reverse_postorder cfg)
        |> List.fold_left (fun map (label, i) -> M.add label i map) M.empty
      in
      let backward source target = M.find target ranks <= M.find source ranks in
      let predecessors label =
        List.filter
          (fun (edge : Cfg.edge) -> M.mem edge.source ranks)
          (Cfg.predecessors cfg label)
      in
      let headers, merges =
        List.fold_left
          (fun (headers, merges) label ->
            let incoming = predecessors label in
            let headers =
              if
                List.exists
                  (fun (edge : Cfg.edge) -> backward edge.source label)
                  incoming
              then S.add label headers
              else headers
            in
            let forward_sources =
              List.fold_left
                (fun sources (edge : Cfg.edge) ->
                  if backward edge.source label then sources
                  else S.add edge.source sources)
                S.empty incoming
            in
            let switched =
              List.exists
                (fun (edge : Cfg.edge) ->
                  (not (backward edge.source label))
                  &&
                  match (Option.get (Cfg.find_node cfg edge.source)).block with
                  | { terminator = Switch _; _ } -> true
                  | _ -> false)
                incoming
            in
            let merges =
              if S.cardinal forward_sources > 1 || switched then
                S.add label merges
              else merges
            in
            (headers, merges))
          (S.empty, S.empty)
          (Cfg.reverse_postorder cfg)
      in
      let header label = S.mem label headers in
      let merge label = S.mem label merges in
      let rec tree label =
        let joins = List.filter merge (Dom.children dom label) in
        let body = enclose label joins in
        if header label then [ Loop (label, body) ] else body
      and enclose label = function
        | join :: rest -> Block (join, enclose label rest) :: tree join
        | [] ->
            let block = (Option.get (Cfg.find_node cfg label)).block in
            let outgoing =
              match block.terminator with
              | Loir.Terminator.Br target -> branch label target
              | Cbr { cond; if_true; if_false } ->
                  if if_true = if_false then branch label if_true
                  else
                    [ If (cond, branch label if_true, branch label if_false) ]
              | Ret value -> [ Ret (label, value) ]
              | Abort { callee; args } -> [ Abort (label, callee, args) ]
              | Switch { value; cases; default } ->
                  [ Switch (value, cases, default) ]
              | Suspend _ ->
                  invalid_arg
                    "wasm control flow: a suspension survived the generator \
                     pass"
            in
            Actions (label, block.instrs) :: outgoing
      and branch source target =
        if backward source target || merge target then [ Br target ]
        else tree target
      in
      Ok (tree (Cfg.entry cfg))
