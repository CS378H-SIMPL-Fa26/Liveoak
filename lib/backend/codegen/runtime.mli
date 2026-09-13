(** What the generated code assumes of its surroundings: the runtime entry
    points wasm-ld resolves against the archive, the host's stderr import, the
    linker's stack pointer, and the helpers that make LO's total integer
    division out of wasm's partial one. *)

open Wasm

val declarations : Decl.t list
(** The runtime's entry points, the host import, and the stack pointer:
    everything the object uses without defining. *)

val helpers : Func.t list
(** [lo.idiv] and [lo.imod], LO's total division over wasm's partial one. *)
