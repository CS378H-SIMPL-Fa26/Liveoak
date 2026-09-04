val pass :
  ( Liveoak_frontend.Ast.t,
    Liveoak_frontend.Ast.t * Symtab.t )
  Liveoak_support.Pass.t
(** Name resolution: bind every variable use to its formal or local, and every
    call to a declared method. *)
