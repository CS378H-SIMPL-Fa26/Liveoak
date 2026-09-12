(** What the generated code assumes of its surroundings: the runtime entry
    points wasm-ld resolves against the archive, the host's stderr import, the
    linker's stack pointer, and the helpers that make LO's total integer
    division out of wasm's partial one. *)

open Liveoak_wasm

val declarations : Decl.t list
val helpers : Func.t list
