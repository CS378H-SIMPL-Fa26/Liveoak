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
    collector and stale afterwards. So a pointer is never left there: every
    operand list — a call's actuals, a binary operator's sides — is evaluated
    into temporaries first, a root slot for a pointer and a wasm local for a
    scalar (which must leave the stack too, to keep its order), and pushed only
    once all are computed. *)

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
(** Where a return leaves its value, for [wrap] to push once the frame is
    released. *)

val temporary : t -> Liveoak_frontend.Ast.ty -> place
(** The next place for an unnamed value of that type, in the order the body was
    counted: a root for a pointer, a wasm local for a scalar. *)

val read : t -> place -> Body.t

val write : t -> place -> Body.t -> Body.t
(** [write frame place value] computes [value] and stores it in [place]. *)

(** {1 The function} *)

val wrap : t -> Body.t -> Body.t
(** The body with the frame around it: registered on entry, released after the
    body's block — which every return branches to, its value left in [result] —
    and the result pushed last. Pointer formals are copied into their slots and
    never read from their parameters again. *)

val locals : t -> int
(** The wasm locals a function declares after its parameters: the hoisted
    locals, the frame address, the result, and the scalar intermediates. *)
