(** The lo-testing repository on disk: its root and the wanted level directories
    under it. *)

type t

val load :
  root:string -> levels:Lo_testcase.Level.t list option -> t Core.Or_error.t
(** The levels in [levels], or all three. Fails if any of them has no directory
    under [root]. *)

val testcases : t -> Lo_testcase.t list Core.Or_error.t
(** Every test in the suite, level by level. *)
