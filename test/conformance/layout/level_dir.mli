(** One level directory of the suite, [root / LO-N], and the category
    directories in it. *)

type t

val of_path : root:string -> Lo_testcase.Level.t -> t Core.Or_error.t
(** Every subdirectory, each of which must be a category directory. *)

val testcases : t -> Lo_testcase.t list Core.Or_error.t
(** Every test in the level, category directory by directory. *)
