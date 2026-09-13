(** Statements leave the operand stack as they found it. A function body is the
    outermost block; a return parks its value in the frame's result local and
    leaves the block, so no branch carries a value. *)

module T := Liveoak_sema.Typed_ast
open Wasm

val block : Frame.t -> T.Stmt.block -> Instr.t list
(** A method body. *)

val stmts : Frame.t -> T.Stmt.t list -> Instr.t list
(** A constructor body. *)

val return_ : Frame.t -> Instr.t list
(** Return the value on the stack from the body's top level. *)
