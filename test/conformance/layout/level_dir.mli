(** One level directory, [root / LO-N], and its category directories. *)

type t

val of_path : root:string -> Lo_testcase.Level.t -> t Core.Or_error.t
val testcases : t -> Lo_testcase.t list Core.Or_error.t
