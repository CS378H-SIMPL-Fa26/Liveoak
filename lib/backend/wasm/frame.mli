type t
(** Stable homes for LOIR values. Traced pointers live at a safepoint live in
    shadow-stack roots; all other values live in wasm locals. Live pointer
    parameters are copied into roots before the frame is published; dead
    parameters start at null. A function without roots pushes no frame. *)

type place

val of_function :
  Liveoak_ir.Loir.Func.t ->
  at_safepoints:Liveoak_ir.Loir_liveness.Value_set.t ->
  t
(** [at_safepoints]: the values live at some call into the runtime or another
    function. Only those pointers get roots: the collector cannot observe the
    others, so their slots would hold null at every safepoint anyway. *)
val var : t -> string -> place
val temp : t -> string -> place
val result : t -> place
val read : t -> place -> Assembly.Body.t
val write : t -> place -> Assembly.Body.t -> Assembly.Body.t

val clear : t -> Liveoak_ir.Loir_liveness.Value_set.t -> Assembly.Body.t
(** Null the roots among the values; the rest have no root to clear. *)

val define :
  t ->
  live:Liveoak_ir.Loir_liveness.Value_set.t ->
  Assembly.Body.t ->
  Assembly.Func.t
(** Wrap the body in a return block and, when the function has roots, a
    shadow-frame prologue/epilogue. Returns must store [result] and branch out
    of the return block. *)
