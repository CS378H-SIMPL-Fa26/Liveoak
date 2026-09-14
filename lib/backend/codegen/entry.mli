(** The synthesized entry [lo_entry]: initialize the runtime, construct [Main]
    with its zero-argument constructor, and return what [main] returns. *)

module Layout := Liveoak_ir.Layout

val emit : Layout.t -> Literals.t -> Wasm.Func.t
