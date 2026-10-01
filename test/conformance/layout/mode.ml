open Core

type t = Check | Interpret | Compile | Native [@@deriving equal, compare, sexp]

let all = [ Check; Interpret; Compile; Native ]

let name = function
  | Check -> "check"
  | Interpret -> "interpret"
  | Compile -> "compile"
  | Native -> "native"

let of_string s =
  match String.lowercase s with
  | "check" -> Check
  | "interpret" -> Interpret
  | "compile" -> Compile
  | "native" -> Native
  | _ -> failwithf "unknown mode %S (check|interpret|compile|native)" s ()
