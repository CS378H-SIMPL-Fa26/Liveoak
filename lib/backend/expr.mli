(** Expressions leave one [i32] on the operand stack. *)

module T := Liveoak_sema.Typed_ast
open Liveoak_wasm

val emit : Frame.t -> T.Expr.t -> Instr.t list

(** An entry of an operand list: an expression to evaluate, or a pointer already
    parked in the frame. *)
type operand = Value of T.Expr.t | Parked of Frame.held

val stage :
  ?always:bool -> Frame.t -> operand list -> Instr.t list * Instr.t list
(** Code that evaluates the operands left to right, and code that pushes their
    values, in that order. They are one and the same unless a pointer would sit
    on the operand stack, invisible to the collector, while a later operand
    collects: then every value is parked until all are computed. [always] parks
    them regardless, for a caller that collects in between. Temporaries claimed
    belong to the caller's [Frame.with_temps]. *)

val dispatch : Frame.t -> T.Expr.call -> Instr.t list
(** Receiver first, then the actuals, then the null check, then the vtable.
    Leaves the result, if the method has one. *)
