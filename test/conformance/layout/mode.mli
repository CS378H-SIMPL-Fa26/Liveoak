(** How the toolchain is asked to process a program: liveoakc's subcommands. *)

type t = Check | Interpret | Compile | Native [@@deriving equal, compare, sexp]

val all : t list
val name : t -> string
val of_string : string -> t
