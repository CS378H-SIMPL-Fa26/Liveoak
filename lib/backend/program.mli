(** LLVM-style WebAssembly assembly for a checked LO-3 program.

    The text targets [clang --target=wasm32-unknown-unknown -c], which encodes
    the relocatable object that [wasm-ld] links against the runtime archive. The
    emitted code follows the runtime ABI on wasm32: 12-byte object headers,
    32-byte class descriptors with vtables, shadow-stack frames carved from the
    linker's [__stack_pointer] stack, and the [lo_*] entry points for
    allocation, strings, I/O and aborts.

    The modules of this library mirror the typed tree, each lowering its level
    to the assembly model in [Wasm], a qualified subdirectory of this library: [Class] emits a class's functions and
    descriptor, [Method] and [Constructor] its functions, [Stmt] and [Expr]
    their bodies, each against a [Frame]; [Abi] is the layout, [Classes] the
    pre-scanned class table, [Literals] the string pool, and [Runtime],
    [Preamble] and [Entry] the program's fixed parts. *)

val assemble : Liveoak_sema.Typed_ast.t -> Wasm.Assembly.t
(** Everything the object holds: declarations, helpers, the classes' functions
    and data, the entry point, the preamble and the literals. *)

val to_string : Liveoak_sema.Typed_ast.t -> string
val write : out_channel -> Liveoak_sema.Typed_ast.t -> unit
