(** Emit WebAssembly assembly from the typed AST and class layout.

    Uses the wasm32 runtime ABI for object headers, class descriptors, GC roots,
    and runtime calls. Expressions and statements become instructions; methods
    and constructors become functions. *)

open Liveoak_sema
open Assembly

val program : Typed_ast.t * Liveoak_ir.Layout.t -> Assembly.t
(** Emit runtime declarations and helpers, class functions and data, the entry
    point, built-in I/O objects, and pooled literals. *)
