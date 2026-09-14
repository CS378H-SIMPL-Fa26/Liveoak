(** Lowering a checked LO-3 program to WebAssembly, per the runtime ABI on
    wasm32: 12-byte object headers, 32-byte class descriptors with vtables,
    shadow-stack frames carved from the linker's [__stack_pointer] stack, and
    the [lo_*] entry points for allocation, strings, I/O and aborts.

    The modules here mirror the typed tree, each lowering its level to the model
    in [Wasm]: [Class] emits a class's functions and descriptor, [Method] and
    [Constructor] its functions, [Stmt] and [Expr] their bodies ([Construct] and
    [Call] the two forms with machinery of their own, over [Operands]), each
    against a [Frame]; [Abi_constants] turns the program's [Layout] into this
    target's sizes and offsets, [Literals] is the string pool, and [Runtime],
    [Preamble] and [Entry] the program's fixed parts. *)

module Layout := Liveoak_ir.Layout

val emit : Liveoak_sema.Typed_ast.t * Layout.t -> Wasm.Assembly.t
(** Everything the object holds: declarations, helpers, the classes' functions
    and data, the entry point, the preamble and the literals. *)
