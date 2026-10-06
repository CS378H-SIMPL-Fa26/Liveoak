(** Lecture 11, slide 19: synchronize live pointers with shadow roots at calls.
*)

type t

val create : Liveoak_ir.Loir.Func.t -> t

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
