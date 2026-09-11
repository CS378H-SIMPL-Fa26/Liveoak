(** A test's files on disk: [test_N.lo] and the optional [test_N.input.txt] and
    [test_N.expected.out] beside it. *)

type t

val of_path : string -> t
(** From the path of a .lo file; looks for its fixtures next to it. *)

val name : t -> string
(** "test_80" *)

val testcase :
  level:Lo_testcase.Level.t ->
  of_header:(string -> Lo_testcase.Category.t Core.Or_error.t) ->
  t ->
  Lo_testcase.t Core.Or_error.t
(** Reads the header with the [Category] reader for the file's directory. The
    error names the file. *)
