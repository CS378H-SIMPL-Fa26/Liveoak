module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg

type t = {
  func : Mir.func;
  cfg : Cfg.t;
  liveness : Mir_liveness.t;
  variables : (string * Mir.Vreg.t) list;
}

type error = Cfg_errors of Cfg.error list

let create ~literals (func : Loir.Func.t) =
  let open Core.Result.Let_syntax in
  let build_cfg func =
    Result.map_error (fun errors -> Cfg_errors errors) (Cfg.build func)
  in
  let%bind cfg = build_cfg func in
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
  let%map cfg = build_cfg func in
  let func, variables = Select.func ~literals func in
  { func; cfg; variables; liveness = Mir_liveness.analyze cfg func }

let func t = t.func
let cfg t = t.cfg
let liveness t = t.liveness
let variables t = t.variables

let pp_error formatter (Cfg_errors errors) =
  Format.pp_print_list
    ~pp_sep:(fun formatter () -> Format.fprintf formatter "; ")
    Cfg.pp_error formatter errors
