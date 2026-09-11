(** A test's files on disk: [test_N.lo] and the optional [.input.txt] and
    [.expected.out] beside it. *)

type t

val of_path : string -> t
val name : t -> string

val testcase :
  level:Lo_testcase.Level.t ->
  of_header:(string -> Lo_testcase.Category.t Core.Or_error.t) ->
  t ->
  Lo_testcase.t Core.Or_error.t
(** Reads the header with the reader for the file's directory; the error names
    the file. *)
