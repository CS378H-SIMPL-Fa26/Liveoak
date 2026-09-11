val parse_classes : Lexer.t -> Ast.t
(** Parse LO-3 class declarations and consume the complete input. *)

val pass : (Lexer.t, Ast.t) Liveoak_support.Pass.t
(** The LO-3 parse pass. *)
