val hoisted_decls :
  Liveoak_frontend.Ast.block -> Liveoak_frontend.Ast.var_decl list
(** Every [VarDecl] of a body in source order, nested blocks included: LO has
    flat per-body scoping, so this list is the body's whole local namespace. *)

val pass :
  (Liveoak_frontend.Ast.t, Liveoak_frontend.Ast.t) Liveoak_support.Pass.t
(** Reject programs that redeclare a name in the same (flat per-body) scope, or
    use [break] outside a [while] loop. *)
