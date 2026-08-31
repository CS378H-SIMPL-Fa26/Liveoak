val parse : Lexer.t -> Ast.t
(** Parse a whole program and check that the input is fully consumed. *)

val pass : (Lexer.t, Ast.t) Liveoak_support.Pass.t
