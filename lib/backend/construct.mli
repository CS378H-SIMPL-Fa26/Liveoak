(** [new C(...)]: evaluate the actuals, allocate, default the String fields, run
    the constructor, and leave the object. *)

module T := Liveoak_sema.Typed_ast

val emit :
  expr:Operands.emitter ->
  Frame.t ->
  T.Constructor_ref.t ->
  T.Expr.t list ->
  Wasm.Instr.t list
