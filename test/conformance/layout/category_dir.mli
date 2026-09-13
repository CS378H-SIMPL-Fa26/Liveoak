(** One category directory, [root / LO-N / <Category>Programs], and its test
    files in test_N order. *)

type t

val of_path : level:Lo_testcase.Level.t -> string -> t Core.Or_error.t
(** A directory that is not one of the three categories is an error. *)

val testcases : t -> Lo_testcase.t list Core.Or_error.t
