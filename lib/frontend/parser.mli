val parse_classes : Lexer.t -> Ast.t
(** LO-3 and later: parse a sequence of class declarations and check that the
    input is fully consumed. *)

val parse_methods : Lexer.t -> Ast.t
(** LO-2: parse a sequence of top-level method declarations and check that the
    input is fully consumed. *)

val pass : (Lexer.t -> Ast.t) -> (Lexer.t, Ast.t) Liveoak_support.Pass.t
(** The parse pass built on one of the entry points above. *)
