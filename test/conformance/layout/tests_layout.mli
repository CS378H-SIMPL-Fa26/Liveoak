(** The lo-testing repository: the wanted levels under its root. *)

type t

val load :
  root:string -> levels:Lo_testcase.Level.t list option -> t Core.Or_error.t
(** Fails if a wanted level has no directory. *)

val testcases : t -> Lo_testcase.t list Core.Or_error.t
