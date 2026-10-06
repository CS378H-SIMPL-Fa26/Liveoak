type allocated = { func : Liveoak_ir.Loir.Func.t; allocation : Allocation.t }

type error =
  | Cfg_errors of Liveoak_ir.Loir_cfg.error list
  | Liveness_error of Liveoak_ir.Loir_liveness.error
  | Invalid_register_pool
  | Invalid_declarations of string

val allocate :
  ?registers:Register.t list ->
  Liveoak_ir.Loir.Func.t ->
  (allocated, error) result
(** Returns the pruned function and its scalar allocation. Registers default to
    [Allocation.registers]; a custom pool must be a unique subset. *)

val pp_error : Format.formatter -> error -> unit
