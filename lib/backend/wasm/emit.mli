(** Emit WebAssembly assembly from the typed AST and class layout.

    Uses the wasm32 runtime ABI for object headers, class descriptors, GC roots,
    and runtime calls. Expressions and statements become instructions; methods
    and constructors become functions. *)

module Dast = Liveoak_ir.Dast
open Assembly

val program : Dast.t * Liveoak_ir.Layout.t -> Assembly.t
(** Emit runtime declarations and helpers, class functions and data, the entry
    point, built-in I/O objects, and pooled literals. *)
