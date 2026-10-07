type allocated = { func : Liveoak_ir.Loir.Func.t; allocation : Allocation.t }

type error =
  | Preparation_error of Prepared_function.error
  | Invalid_register_pool
  | Invalid_declarations of string

val allocate_prepared :
  ?registers:Register.t list ->
  Prepared_function.t ->
  (Allocation.t, error) result
(** Allocate an already prepared function without repeating its analyses. Uses
    normalized half-open intervals and whole-function locations; spilling an
    interval puts all of its accesses on the stack. *)

val allocate :
  ?registers:Register.t list ->
  Liveoak_ir.Loir.Func.t ->
  (allocated, error) result
(** Returns the pruned function and its allocation. Registers default to
    [Allocation.registers]; a custom pool must be a unique subset. *)

val pp_error : Format.formatter -> error -> unit
