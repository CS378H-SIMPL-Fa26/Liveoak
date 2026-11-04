(** Lowering expressions. Every expression produces a value, so each of these
    yields an operand to read it from; none of them can reach a statement, which
    is why this module does not depend on [Lower_stmt]. *)

type value := (Loir_builder.t * Loir.Operand.t, Lower_error.t) result

val lower : Loir_builder.t -> Dast.Expr.t -> value

val unsupported_generator : loc:Liveoak_support.Loc.t -> 'a
(** Reports a generator construct, which this backend cannot compile yet. *)

val lower_list :
  Loir_builder.t ->
  Dast.Expr.t list ->
  (Loir_builder.t * Loir.Operand.t list, Lower_error.t) result
(** Left to right, which is the order LiveOak evaluates actuals in. *)

val lower_new :
  Loir_builder.t -> Dast.Constructor_ref.t -> Dast.Expr.t list -> value
(** A new object: actuals left to right, allocation, then the constructor. *)

val call :
  Loir_builder.t ->
  Dast.Expr.call ->
  (Loir_builder.t * Loir.Operand.t option, Lower_error.t) result
(** [None] when the callee returns void, so a call statement can discard it. *)

val branch :
  Loir_builder.t ->
  Dast.Expr.t ->
  if_true:Loir.label ->
  if_false:Loir.label ->
  (Loir_builder.t, Lower_error.t) result
(** Closes the open block, jumping to [if_true] or [if_false] on a boolean
    without materializing it where it can: [&], [|] and [!] become jumps. *)
