(** A method call: receiver first, then actuals. Virtual calls null-check and
    dispatch through the receiver's vtable; direct [super] calls invoke their
    resolved ancestor symbol. Leaves the result, if the method has one. *)

module T := Liveoak_sema.Typed_ast

val emit : expr:Operands.emitter -> Frame.t -> T.Expr.call -> Wasm.Instr.t list
