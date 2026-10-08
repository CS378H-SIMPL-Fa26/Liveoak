(** The x86-64 rule catalog: every instruction pattern the selector may use, in
    tie-breaking order. Where an immediate form and a register form share an
    operation tree, the immediate form comes first. *)

val rules : Tiling.rule list
