type t
(** A validated, reachable function and the analyses of that exact function.
    Construction validates the original CFG before pruning unreachable blocks.
*)

type error =
  | Cfg_errors of Liveoak_ir.Loir_cfg.error list
  | Liveness_error of Liveoak_ir.Loir_liveness.error

val create : Liveoak_ir.Loir.Func.t -> (t, error) result
val func : t -> Liveoak_ir.Loir.Func.t
val cfg : t -> Liveoak_ir.Loir_cfg.t
val liveness : t -> Liveoak_ir.Loir_liveness.t
val pp_error : Format.formatter -> error -> unit
