(** The synthesized entry [lo_entry]: initialize the runtime, construct [Main]
    with its zero-argument constructor, and return what [main] returns. *)

open Liveoak_wasm

val declarations : Decl.t list
val emit : Classes.t -> Func.t
