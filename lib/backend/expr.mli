(** Expressions leave one [i32] on the operand stack. *)

module T := Liveoak_sema.Typed_ast

val emit : Frame.t -> T.Expr.t -> Wasm.Instr.t list

val call : Frame.t -> T.Expr.call -> Wasm.Instr.t list
(** [Call.emit] with this emitter; a call statement is the void case. *)

val stage :
  ?always:bool ->
  Frame.t ->
  Operands.t list ->
  Wasm.Instr.t list * Wasm.Instr.t list
(** [Operands.stage] with this emitter. *)
