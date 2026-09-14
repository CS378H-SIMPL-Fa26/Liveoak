(** The synthesized entry [lo_entry]: initialize the runtime, construct [Main]
    with its zero-argument constructor, and return what [main] returns. *)

val emit : Liveoak_ir.Layout.t -> Literals.t -> Wasm.Func.t
