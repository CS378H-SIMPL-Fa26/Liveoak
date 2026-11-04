(* The language level the front end accepts. Each level is a superset of the
   one before it: LO-4 is the graded language, LO-5 adds generators. The level
   gates only what the lexer reserves and the parser admits; a program is
   analysed the same way whatever level let it in. *)

type t = Lo4 | Lo5

let default : t = Lo4
