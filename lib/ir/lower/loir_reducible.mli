(** Repair irreducible LOIR control flow without duplicating source blocks.

    Like LLVM's WebAssemblyFixIrreducibleControlFlow, recursively inspect loop
    regions and give each multi-entry loop a single dispatch header. Only edges
    to those loop entries acquire selector assignments. Reducible code has no
    dispatch state. This target-independent transform can also handle the
    mid-loop entry edges introduced by generator resume lowering. *)
val func : Loir.Func.t -> (Loir.Func.t, Loir_cfg.error list) result
(** Validate the CFG, remove unreachable blocks and repair multi-entry loops.
    Reapplying this transform to its output leaves it unchanged. *)
