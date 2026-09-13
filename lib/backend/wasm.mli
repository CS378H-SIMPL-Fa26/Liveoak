(** LLVM-style WebAssembly assembly for a checked LO-3 program.

    The text targets [clang --target=wasm32-unknown-unknown -c], which encodes
    the relocatable object that [wasm-ld] links against the runtime archive.
    The emitted code follows the runtime ABI on wasm32: 12-byte object headers,
    32-byte class descriptors with vtables, shadow-stack frames carved from the
    linker's [__stack_pointer] stack, and the [lo_*] entry points for
    allocation, strings, I/O and aborts. *)

type t

val create : Liveoak_sema.Typed_ast.t -> t
(** Lay the program out: vtable slots, field offsets, and the class table the
    emission pass consults for forward references. *)

val to_string : t -> string
(** The complete assembly text: signatures, functions, entry point, and data. *)

val write : out_channel -> t -> unit
