(** Tokens of LiveOak, copied from [lib/frontend/token.mli]. Keywords for levels
    3 and 4 are lexed now so they cannot be used as identifiers. *)

open Sexplib0.Sexp_conv
open Ppx_compare_lib.Builtin

type t =
  | INT of int32
  | STRING of string (* decoded value: escapes resolved, valid UTF-8 bytes *)
  | IDENT of string
  | TRUE
  | FALSE
  | KW_INT
  | KW_BOOL
  | KW_STRING
  | KW_IF
  | KW_ELSE
  | KW_WHILE
  | KW_BREAK
  | KW_RETURN
  | KW_CLASS
  | KW_EXTENDS
  | KW_THIS
  | KW_SUPER
  | KW_NEW
  | KW_NULL
  | KW_INSTANCEOF
  | KW_VOID
  | LBRACE
  | RBRACE
  | LPAREN
  | RPAREN
  | SEMI
  | COMMA
  | QUESTION
  | COLON
  | PLUS
  | MINUS
  | STAR
  | SLASH
  | PERCENT
  | AMP
  | BAR
  | LT
  | GT
  | EQ
  | TILDE
  | BANG
  | EOF
[@@deriving sexp_of, equal]

(** Source spelling of a token, for error messages. *)
let describe : t -> string = function
  | INT _ -> "an integer literal"
  | STRING _ -> "a string literal"
  | IDENT s -> Printf.sprintf "identifier '%s'" s
  | EOF -> "end of input"
  | TRUE -> "keyword 'true'"
  | FALSE -> "keyword 'false'"
  | KW_INT -> "keyword 'int'"
  | KW_BOOL -> "keyword 'bool'"
  | KW_STRING -> "keyword 'String'"
  | KW_IF -> "keyword 'if'"
  | KW_ELSE -> "keyword 'else'"
  | KW_WHILE -> "keyword 'while'"
  | KW_BREAK -> "keyword 'break'"
  | KW_RETURN -> "keyword 'return'"
  | KW_CLASS -> "keyword 'class'"
  | KW_EXTENDS -> "keyword 'extends'"
  | KW_THIS -> "keyword 'this'"
  | KW_SUPER -> "keyword 'super'"
  | KW_NEW -> "keyword 'new'"
  | KW_NULL -> "keyword 'null'"
  | KW_INSTANCEOF -> "keyword 'instanceof'"
  | KW_VOID -> "keyword 'void'"
  | LBRACE -> "'{'"
  | RBRACE -> "'}'"
  | LPAREN -> "'('"
  | RPAREN -> "')'"
  | SEMI -> "';'"
  | COMMA -> "','"
  | QUESTION -> "'?'"
  | COLON -> "':'"
  | PLUS -> "'+'"
  | MINUS -> "'-'"
  | STAR -> "'*'"
  | SLASH -> "'/'"
  | PERCENT -> "'%'"
  | AMP -> "'&'"
  | BAR -> "'|'"
  | LT -> "'<'"
  | GT -> "'>'"
  | EQ -> "'='"
  | TILDE -> "'~'"
  | BANG -> "'!'"

let is_keyword : t -> bool = function
  | TRUE | FALSE | KW_INT | KW_BOOL | KW_STRING | KW_IF | KW_ELSE | KW_WHILE
  | KW_BREAK | KW_RETURN | KW_CLASS | KW_EXTENDS | KW_THIS | KW_SUPER | KW_NEW
  | KW_NULL | KW_INSTANCEOF | KW_VOID ->
      true
  | _ -> false
