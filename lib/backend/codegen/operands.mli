(** Operand lists — a call's actuals, a binary operator's sides — evaluated left
    to right and pushed together, kept safe across collections. *)

module T := Liveoak_sema.Typed_ast

type emitter = Frame.t -> T.Expr.t -> Wasm.Instr.t list
(** The expression emitter, supplied by [Expr] to tie the recursion. *)

(** An entry: an expression to evaluate, or a pointer already parked in the
    frame. *)
type t = Value of T.Expr.t | Parked of Frame.held

val may_collect : T.Expr.t -> bool
(** Every runtime entry point is a safepoint, and every method may reach one. *)

val stage :
  ?always:bool ->
  expr:emitter ->
  Frame.t ->
  t list ->
  Wasm.Instr.t list * Wasm.Instr.t list
(** Code that evaluates the operands, and code that pushes their values, in that
    order. They are one and the same unless a pointer would sit on the operand
    stack, invisible to the collector, while a later operand collects: then
    every value is parked until all are computed. [always] parks them
    regardless, for a caller that collects in between. Temporaries claimed
    belong to the caller's [Frame.with_temps]. *)
