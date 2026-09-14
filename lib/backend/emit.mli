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

val program : Typed_ast.t * Liveoak_ir.Layout.t -> Assembly.t
(** Every declaration, the runtime helpers, the classes' functions and data, the
    synthesized entry, the preamble's objects, and the literals. *)
