val emit_function :
  Buffer.t ->
  string list ->
  string list ->
  int ->
  Liveoak_ir.Loir.Func.t ->
  unit
(** Emit one LOIR function using stack homes for all bindings. *)
