open Core

type t = Check | Interpret | Compile [@@deriving equal, compare, sexp]

let all = [ Check; Interpret; Compile ]

let name = function
  | Check -> "check"
  | Interpret -> "interpret"
  | Compile -> "compile"

let of_string s =
  match String.lowercase s with
  | "check" -> Check
  | "interpret" -> Interpret
  | "compile" -> Compile
  | _ -> failwithf "unknown mode %S (check|interpret|compile)" s ()
