(** Type-check a name-resolved program. The pass validates the program and
    preserves the AST and symbol table for the next compiler phase. *)

val pass :
  ( Liveoak_frontend.Ast.t * Symtab.t,
    Liveoak_frontend.Ast.t * Symtab.t )
  Liveoak_support.Pass.t

