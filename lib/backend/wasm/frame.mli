type t
(** Stable homes for LOIR values. Traced pointers live in shadow-stack roots;
    all other values live in wasm locals. Live pointer parameters are copied
    into roots before the frame is published; dead parameters start at null. *)

type place

val of_function : Liveoak_ir.Loir.Func.t -> t
val var : t -> string -> place
val temp : t -> string -> place
val result : t -> place
val read : t -> place -> Assembly.Body.t
val write : t -> place -> Assembly.Body.t -> Assembly.Body.t

val clear_dead : t -> Liveoak_ir.Loir_liveness.Value_set.t -> Assembly.Body.t
(** Null every pointer home outside the supplied live set before a safepoint. *)

val define :
  t ->
  live:Liveoak_ir.Loir_liveness.Value_set.t ->
  Assembly.Body.t ->
  Assembly.Func.t
(** Wrap the body in a return block and a shadow-frame prologue/epilogue.
    Returns must store [result] and branch out of the return block. *)
