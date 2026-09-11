(** One category directory of a level, [root / LO-N / <Category>Programs], and
    the test files in it. *)

type t

val of_path : level:Lo_testcase.Level.t -> string -> t Core.Or_error.t
(** Lists the .lo files, in test_N order. A directory that is not ValidPrograms,
    InvalidPrograms or RuntimeAbortPrograms is an error. *)

val testcases : t -> Lo_testcase.t list Core.Or_error.t
(** Reads every file's header with the reader its directory selects. *)
