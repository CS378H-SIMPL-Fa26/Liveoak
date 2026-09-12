val pass :
  (Liveoak_frontend.Ast.t, Liveoak_frontend.Ast.t) Liveoak_support.Pass.t
(** Validate the class hierarchy from declarations alone: parents exist and form
    a forest, no field is shadowed, overrides keep their signature, inheriting
    classes declare constructors, and every [super] form has a parent (and, for
    [super.m(...)], an ancestor declaring [m]). Returns the input AST unchanged
    on success. Runs after [Wellformed], so class names are unique. *)
