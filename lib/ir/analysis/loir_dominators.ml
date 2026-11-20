module Cfg = Loir_cfg
module M = Cfg.Label_map

type t = {
  entry : Loir.label;
  parents : Loir.label M.t;
  children : Loir.label list M.t;
}

let compute cfg =
  let order = Cfg.reverse_postorder cfg in
  let ranks =
    List.mapi (fun i label -> (label, i)) order
    |> List.fold_left (fun map (label, i) -> M.add label i map) M.empty
  in
  let entry = Cfg.entry cfg in
  let rank label = M.find label ranks in
  let rec intersect parents a b =
    if a = b then a
    else if rank a > rank b then intersect parents (M.find a parents) b
    else intersect parents a (M.find b parents)
  in
  let rec solve parents =
    let next =
      List.fold_left
        (fun parents label ->
          if label = entry then parents
          else
            match
              List.filter_map
                (fun (edge : Cfg.edge) ->
                  if M.mem edge.source parents then Some edge.source else None)
                (Cfg.predecessors cfg label)
            with
            | [] -> parents
            | first :: rest ->
                M.add label
                  (List.fold_left (intersect parents) first rest)
                  parents)
        parents order
    in
    if M.equal String.equal parents next then next else solve next
  in
  let parents = solve (M.singleton entry entry) in
  let children =
    List.fold_left
      (fun children label ->
        if label = entry then children
        else
          let parent = M.find label parents in
          M.update parent
            (fun previous -> Some (label :: Option.value ~default:[] previous))
            children)
      M.empty order
  in
  { entry; parents; children }

let immediate t label =
  if label = t.entry then None else M.find_opt label t.parents

let children t label = Option.value ~default:[] (M.find_opt label t.children)

let dominates t ancestor label =
  let rec walk label =
    label = ancestor || (label <> t.entry && walk (M.find label t.parents))
  in
  M.mem ancestor t.parents && M.mem label t.parents && walk label

let irreducible_edges cfg t =
  List.filter
    (fun (edge : Cfg.edge) -> not (dominates t edge.target edge.source))
    (Cfg.back_edges cfg)
