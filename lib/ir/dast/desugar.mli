(** Rewrites the typed tree into the desugared one; see [Dast] for what goes. *)

val program : Liveoak_sema.Typed_ast.t -> Dast.t
(** Raises [Failure] on a program that breaks a typechecker invariant. *)

val pass : (Liveoak_sema.Typed_ast.t, Dast.t) Liveoak_support.Pass.t
