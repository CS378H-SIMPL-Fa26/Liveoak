let save b frame allocation ~position ~live =
  List.iter
    (fun (v, slot) ->
      if Mir.Vreg_set.mem v live then
        match
          Allocation.location_at allocation v (Mir_liveness.input position)
        with
        | Some (Allocation.Register src) ->
            X86.store b ~width:W64 ~dst:slot ~src
        | Some Stack | None -> ()
      else X86.store_immediate b ~width:W64 ~dst:slot 0)
    (Frame.roots frame)

let reload b frame allocation ~position ~live =
  List.iter
    (fun (v, slot) ->
      if Mir.Vreg_set.mem v live then
        match
          Allocation.location_at allocation v (Mir_liveness.output position)
        with
        | Some (Allocation.Register dst) -> X86.load b ~width:W64 ~dst ~src:slot
        | Some Stack | None -> ())
    (Frame.roots frame)
