module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Live = Liveoak_ir.Loir_liveness

type t = Live.t

let create (func : Loir.Func.t) =
  let cfg =
    match Cfg.build func with
    | Ok cfg -> cfg
    | Error _ -> invalid_arg "native safepoints: invalid CFG"
  in
  let reachable = Cfg.reachable cfg in
  let func =
    {
      func with
      blocks =
        List.filter
          (fun (block : Loir.Block.t) ->
            Cfg.Label_set.mem block.label reachable)
          func.blocks;
    }
  in
  match Cfg.build func with
  | Error _ -> assert false
  | Ok cfg -> (
      match Live.analyze func cfg with
      | Ok liveness -> liveness
      | Error error -> invalid_arg (Format.asprintf "%a" Live.pp_error error))

let roots allocation =
  Allocation.virtual_registers allocation
  |> List.filter_map (fun (vreg, ty) ->
      if ty = Loir.TPtr then Some vreg else None)

let home frame = function
  | Allocation.Vreg.Var name -> Frame.var_home frame name
  | Allocation.Vreg.Temp name -> Frame.temp_home frame name

let address frame vreg =
  X86.Address.base_disp Register.Rbp (-Frame.offset (home frame vreg))

let save b t point frame allocation =
  let live = Live.roots_before t point in
  List.iter
    (fun vreg ->
      let dst = address frame vreg in
      if Live.Vreg_set.mem vreg live then
        match Allocation.location allocation vreg with
        | Allocation.Stack -> ()
        | Allocation.Register src -> X86.store b ~width:Register.W64 ~dst ~src
      else X86.store_immediate b ~width:Register.W64 ~dst 0)
    (roots allocation)

let reload b t point frame allocation =
  match Live.instruction_facts t point with
  | None -> ()
  | Some facts ->
      (* The result is not an incoming root, even if it reuses an argument's register. *)
      let live = Live.Vreg_set.diff facts.after facts.def in
      List.iter
        (fun vreg ->
          if Live.Vreg_set.mem vreg live then
            match Allocation.location allocation vreg with
            | Allocation.Stack -> ()
            | Allocation.Register dst ->
                X86.load b ~width:Register.W64 ~dst ~src:(address frame vreg))
        (roots allocation)
