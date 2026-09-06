(** Type-check a name-resolved program and construct a fresh AST in which
    every expression carries its static type. *)

val pass :
  (Liveoak_frontend.Ast.t * Symtab.t, Typed_ast.t)
  Liveoak_support.Pass.t
