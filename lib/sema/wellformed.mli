val pass :
  (Liveoak_frontend.Ast.t, Liveoak_frontend.Ast.t) Liveoak_support.Pass.t
(** Reject programs that redeclare a name in the same (flat per-body) scope, or
    use [break] outside a [while] loop. *)
