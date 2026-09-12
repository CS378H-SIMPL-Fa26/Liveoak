(** Statements leave the operand stack as they found it. A function body is the
    outermost block; a return leaves it with the value on the stack, so the
    block's type is the function's result. *)

module T := Liveoak_sema.Typed_ast
open Liveoak_wasm

val block : Frame.t -> T.Stmt.block -> Instr.t list
(** A method body. *)

val stmts : Frame.t -> T.Stmt.t list -> Instr.t list
(** A constructor body. *)

val leave : Instr.t list
(** Leave the body from its top level, as a return does. *)
