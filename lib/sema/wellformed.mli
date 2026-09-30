val hoisted_decls :
  Liveoak_frontend.Ast.Stmt.block -> Liveoak_frontend.Ast.Var_decl.t list
(** Every [VarDecl] of a body in source order, nested blocks included: LO has
    flat per-body scoping, so this list is the body's whole local namespace. *)

val hoisted_stmt_decls :
  Liveoak_frontend.Ast.Stmt.t list -> Liveoak_frontend.Ast.Var_decl.t list
(** Declarations nested in statements, in source order. Prepend constructor
    top-level declarations to obtain its complete flat scope. *)

val pass :
  (Liveoak_frontend.Ast.t, Liveoak_frontend.Ast.t) Liveoak_support.Pass.t
(** returns the input AST unchanged on success

    Checks for: -- declaration uniqueness -- flat body scopes -- break nesting
    -- return structure -- constructure arities and body emptiness -- void
    fields/formals/locals -- return statements in void methods or constructors

    Does not: -- resolve names -- check expressions -- synthesize constructors
*)
