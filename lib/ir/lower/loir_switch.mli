(** Replaces every [Switch] with a chain of comparisons, for a backend without a
    multiway branch. The value is copied into a fresh variable that each test
    reads, so no temporary outlives its block; a case that goes where the
    default does needs no test. *)

val func : Loir.Func.t -> Loir.Func.t
