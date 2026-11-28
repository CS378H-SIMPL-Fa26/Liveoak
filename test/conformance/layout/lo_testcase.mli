(** A test case: where it is in the suite, what its header promises, and its
    fixtures. *)

module Level : sig
  type t = LO_2 | LO_3 | LO_4 | LO_5
  [@@deriving equal, compare, sexp, enumerate]

  val to_string : t -> string
  val of_string : string -> t

  val compiler_flags : t -> string list
  (** What the compiler needs to accept the level: [-lo5] for LO-5's generators,
      nothing below it. *)
end

(** The README's three categories, with what each header declares. *)
module Category : sig
  type exit_code = Code of int | Wasm_trap [@@deriving equal, sexp]

  type t =
    | Valid of { return_value : int }
    | Invalid of { error_code : string option }
        (** LO-2 headers name no code *)
    | Runtime_abort of { exit : exit_code; stderr_substring : string option }
  [@@deriving equal, sexp]

  (** One reader per category directory. Each fails on a missing required line,
      a malformed number, or a line of another category. *)

  val valid_of_header : string -> t Core.Or_error.t
  val invalid_of_header : string -> t Core.Or_error.t
  val runtime_abort_of_header : string -> t Core.Or_error.t
end

type t = {
  level : Level.t;
  name : string;  (** "test_80" *)
  source : string;  (** the .lo file *)
  category : Category.t;
  input : string option;  (** piped to the program *)
  expected_out : string option;  (** matched against stdout *)
}
[@@deriving equal]

val path : t -> string
(** "LO-2/ValidPrograms/test_80" *)

val label : t -> string
(** "LO-2/Val" *)
