(** A test case as the harness runs it: where it is in the suite, what its
    header promises, and the fixtures the pipeline feeds it and checks it
    against. The filesystem modules ([Tests_layout], [Level_dir], [Test_file])
    produce these. *)

(** The language levels the suite covers. The README lists [LO-2], [LO-3] and
    [LO-4]; there is no LO-1 directory. *)
module Level : sig
  type t = LO_2 | LO_3 | LO_4 [@@deriving equal, compare, sexp, enumerate]

  val to_string : t -> string
  (** "LO-2" *)

  val of_string : string -> t
  (** "LO-2"; fails on anything else, for the [--level] flag. *)
end

(** The README's three test categories: one directory under each level, and one
    shape of promise for the tests in it, read from the "// key: value" header
    lines at the top of a test's source. *)
module Category : sig
  type exit_code = Code of int | Wasm_trap [@@deriving sexp]

  type t =
    | Valid of { return_value : int }
        (** ValidPrograms: compiles, runs, and main returns this *)
    | Invalid of { error_code : string option }
        (** InvalidPrograms: rejected; tests predating the error-code vocabulary
            name no code *)
    | Runtime_abort of { exit : exit_code; stderr_substring : string option }
        (** RuntimeAbortPrograms (LO-3 and LO-4): runs, then aborts with this
            exit and, if given, this text on stderr *)
  [@@deriving sexp]

  (** {2 Reading a category from a test's source text}

      One reader per directory; the layout picks the reader for the directory it
      is walking. Each fails on a missing required line, a malformed number, or
      a line that belongs to another category. *)

  val valid_of_header : string -> t Core.Or_error.t
  (** Requires "main return value: N" (LO-2) or "main method return value: N".
  *)

  val invalid_of_header : string -> t Core.Or_error.t
  (** Takes "expected compile error: E_CODE" when present. *)

  val runtime_abort_of_header : string -> t Core.Or_error.t
  (** Requires "expected exit code: N" or "expected exit code: wasm-trap"; takes
      "expected stderr substring: TEXT" when present. *)

  val short : t -> string
  (** "Val", "Inv" or "Abt", for the report. *)
end

type t = {
  level : Level.t;
  name : string;  (** "test_80" *)
  source : string;  (** the .lo file *)
  category : Category.t;
  input : string option;  (** piped to the program *)
  expected_out : string option;  (** matched against stdout *)
}

val path : t -> string
(** "LO-2/ValidPrograms/test_80": the test's folder in the suite and in the
    output directory. *)

val label : t -> string
(** "LO-2/Val" *)
