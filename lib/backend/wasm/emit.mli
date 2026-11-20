val program : Liveoak_ir.Loir.t -> Assembly.t
(** Emit relocatable wasm32 assembly from target-independent LOIR, including
    runtime adapters, class descriptors, static strings and the entry wrapper.
*)
