open Core

type t = Check | Interpret | Native | Wasm [@@deriving equal, compare, sexp]

let all = [ Check; Interpret; Native; Wasm ]

let name = function
  | Check -> "check"
  | Interpret -> "interpret"
  | Native -> "native"
  | Wasm -> "wasm"

let of_string s =
  match String.lowercase s with
  | "check" -> Check
  | "interpret" -> Interpret
  | "native" -> Native
  | "wasm" | "compile" -> Wasm
  | _ -> failwithf "unknown mode %S (check|interpret|native|wasm)" s ()
