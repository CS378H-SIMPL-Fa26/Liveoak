(** How the conformance runner processes a program. *)

type t = Check | Interpret | Native | Wasm [@@deriving equal, compare, sexp]

val all : t list
val name : t -> string
val of_string : string -> t
