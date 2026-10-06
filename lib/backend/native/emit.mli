val emit_function :
  Buffer.t ->
  string list ->
  string list ->
  int ->
  Liveoak_ir.Loir.Func.t ->
  allocation:Allocation.t ->
  unit
(** Emit a function using the supplied whole-function allocation. *)
