(** Lecture 11, slide 19: synchronize live pointers with shadow roots at calls.
*)

type t

val create : Prepared_function.t -> t
(** Reuse the prepared function's liveness; no analysis is performed here. *)

val save :
  Buffer.t ->
  t ->
  Liveoak_ir.Loir_liveness.point ->
  Frame.t ->
  Allocation.t ->
  unit

val reload :
  Buffer.t ->
  t ->
  Liveoak_ir.Loir_liveness.point ->
  Frame.t ->
  Allocation.t ->
  unit
