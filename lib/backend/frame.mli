(** A function's places: where each of its values lives, decided from its body
    before it is emitted, and the code that creates those places on entry and
    releases them on exit.

    A place is a slot in the function's shadow-stack frame — a block in linear
    memory the collector can see and update — or a wasm local. Pointers take
    slots, since the collector moves objects; scalars take locals. A variable's
    place is numbered by its typed-tree slot in both — root [this + slot] or
    wasm local [this + slot], the other unused — the same numbering the
    interpreter's frame uses. Temporaries, for values the emitter must hold
    across a call, follow; how many there are is counted from the body by the
    rule below, and emission claims them in order. Wasm locals: [this] and the
    formals are the parameters, then the hoisted locals, then the frame address,
    then the result local, then the scalar temporaries. *)

open Liveoak_sema
open Wasm

type t

(** {1 The rule for the operand stack}

    Every runtime entry point is a safepoint, and every method may reach one; a
    pointer sitting on the operand stack while one runs is invisible to the
    collector. So an operand list — a call's actuals, a binary operator's sides
    — is {e staged}: every operand is evaluated into a temporary first, then all
    are pushed — whenever a pointer operand would otherwise sit beneath a later
    operand that may collect. *)

val may_collect : Typed_ast.Expr.t -> bool

val staged : ?receiver:bool -> Typed_ast.Expr.t list -> bool
(** Whether the list must be staged; [receiver] says a pointer is pushed before
    the list. *)

(** {1 Laying out a function} *)

val of_method : Typed_ast.Method.t -> t
val of_constructor : Typed_ast.Constructor.t -> t

val of_entry : Typed_ast.Constructor_ref.t -> t
(** The frame of [lo.start]: no receiver, no variables, and the temporaries
    [new Main()] needs. *)

(** {1 Places} *)

type place

val place : t -> Typed_ast.Var.t -> place
val self : t -> place

val result : t -> place
(** Where a return leaves its value, for [define] to push once the frame is
    released. *)

val temporary : t -> pointer:bool -> place
(** The next temporary of that kind, in the order the body was counted. *)

val read : t -> place -> Body.t

val write : t -> place -> Body.t -> Body.t
(** [write frame place value] computes [value] and stores it in [place]. *)

(** {1 The function} *)

val define : t -> symbol:string -> Signature.t -> Body.t -> Func.t
(** The frame is registered on entry and released after the body's block, which
    every return branches to, its value left in [result] and pushed last.
    Pointer formals are copied into their slots and never read from their
    parameters again. *)
