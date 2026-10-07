module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Liveness = Liveoak_ir.Loir_liveness

type t = { func : Loir.Func.t; cfg : Cfg.t; liveness : Liveness.t }
type error = Cfg_errors of Cfg.error list | Liveness_error of Liveness.error

let create (func : Loir.Func.t) =
  let open Core.Result.Let_syntax in
  let build_cfg func =
    Result.map_error (fun errors -> Cfg_errors errors) (Cfg.build func)
  in
  let%bind cfg = build_cfg func in
  let reachable = Cfg.reachable cfg in
  let blocks =
    List.filter
      (fun (block : Loir.Block.t) -> Cfg.Label_set.mem block.label reachable)
      func.blocks
  in
  let func = { func with blocks } in
  let%bind cfg = build_cfg func in
  let%map liveness =
    Result.map_error
      (fun error -> Liveness_error error)
      (Liveness.analyze func cfg)
  in
  { func; cfg; liveness }

let func t = t.func
let cfg t = t.cfg
let liveness t = t.liveness

let pp_error formatter = function
  | Cfg_errors errors ->
      Format.pp_print_list
        ~pp_sep:(fun formatter () -> Format.fprintf formatter "; ")
        Cfg.pp_error formatter errors
  | Liveness_error error -> Liveness.pp_error formatter error
