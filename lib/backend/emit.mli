(** Lowering a checked program to WebAssembly, per the runtime ABI on wasm32:
    12-byte object headers, 32-byte class descriptors with vtables, shadow-stack
    frames carved from the linker's [__stack_pointer] stack, and the [lo_*]
    entry points for allocation, strings, I/O and aborts.

    One emitter per nonterminal of the typed tree, in the tree's order. Each
    lowers its level to the parts in [Wasm]: expressions and statements to
    assembly lines, methods and constructors to functions, a class to its
    functions and data, the program to the object. The other modules of this
    library are the helpers these draw on: [Frame], [Layout] (from lib/ir),
    [Literals], [Abi_constants], and [Skeleton], what every object is built on.
*)

open Liveoak_sema
open Wasm

type env = {
  layout : Liveoak_ir.Layout.t;
  frame : Frame.t;
  claimed : Frame.claimed;
}
(** What a body is emitted against: the program's class layout, the function's
    frame, and how many of its temporaries the body has claimed so far. Each
    emitter returns its code and the env after it. *)

val expr : env -> Typed_ast.Expr.t -> Body.t * env
(** Leaves one [i32] on the operand stack. *)

val call : env -> Typed_ast.Expr.call -> Body.t * env
(** Receiver, then the actuals, then the null check, then dispatch; leaves the
    result, if the method has one. Shared by [MethodCall] and [CallStmt]. *)

val block : env -> Typed_ast.Stmt.block -> Body.t * env
(** A method body: leaves the operand stack as it found it; a return parks its
    value in the frame's result local and leaves the body. *)

val method_ : Liveoak_ir.Layout.t -> Typed_ast.Method.t -> Func.t
val constructor : Liveoak_ir.Layout.t -> Typed_ast.Constructor.t -> Func.t

val class_ :
  Liveoak_ir.Layout.t -> Typed_ast.Class.t -> Func.t list * Data.t list
(** Its methods and constructors; its name, pointer offsets, vtable and
    descriptor. *)

val program : Typed_ast.t * Liveoak_ir.Layout.t -> Assembly.t
(** Every declaration, the runtime helpers, the classes' functions and data, the
    synthesized entry, the preamble's objects, and the literals. *)
