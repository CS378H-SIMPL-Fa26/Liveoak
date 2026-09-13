(** A method call: receiver first, then the actuals, then the null check, then
    dispatch through the receiver's vtable. Leaves the result, if the method has
    one. *)

module T := Liveoak_sema.Typed_ast

val emit : expr:Operands.emitter -> Frame.t -> T.Expr.call -> Wasm.Instr.t list
