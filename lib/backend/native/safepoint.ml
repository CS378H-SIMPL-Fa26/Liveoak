let save b frame allocation ~live =
  List.iter
    (fun (v, slot) ->
      if Mir.Vreg_set.mem v live then
        match Allocation.location allocation v with
        | Allocation.Register src -> X86.store b ~width:W64 ~dst:slot ~src
        | Stack -> ()
      else X86.store_immediate b ~width:W64 ~dst:slot 0)
    (Frame.roots frame)

let reload b frame allocation ~live =
  List.iter
    (fun (v, slot) ->
      if Mir.Vreg_set.mem v live then
        match Allocation.location allocation v with
        | Allocation.Register dst -> X86.load b ~width:W64 ~dst ~src:slot
        | Stack -> ())
    (Frame.roots frame)
