val pass :
  ( Liveoak_frontend.Ast.t,
    Liveoak_frontend.Ast.t * Symtab.t )
  Liveoak_support.Pass.t
(** Collect class/member signatures and flat body scopes, validate declared
    class types and variable names, and resolve constructor arities/delegations.
    Delegation graphs must be acyclic. Receiver-dependent method lookup and
    expression typing are deferred. The source AST is returned unchanged. *)
