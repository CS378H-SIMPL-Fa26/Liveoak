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
  | KW_GEN (* LO-5 *)
  | KW_YIELD (* LO-5 *)
  | LBRACE
  | RBRACE
  | LBRACKET
  | RBRACKET
  | LPAREN
  | RPAREN
  | DOT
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
