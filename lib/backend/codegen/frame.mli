(** One function under emission, and its shadow-stack frame.

    Pointer-typed variables live only in the frame's root slots, where the
    collector can see and update them; scalars and the frame address live in
    wasm locals. Wasm local numbering: [this] and the formals are the
    parameters, then the hoisted locals, then the frame address, then the scalar
    temporaries. *)

module T := Liveoak_sema.Typed_ast
open Wasm

type t

val create :
  ?receiver:bool ->
  Classes.t ->
  Literals.t ->
  formals:T.Var.t list ->
  locals:T.Var.t list ->
  t
(** [receiver] (default true): the function takes [this] as its first parameter,
    root 0. *)

val classes : t -> Classes.t
val literals : t -> Literals.t

val this : t -> Instr.t list
(** Push the receiver. *)

val read : t -> T.Var.t -> Instr.t list
(** Push a formal or local. *)

val write : t -> T.Var.t -> Instr.t list -> Instr.t list
(** [write frame v value] stores what [value] computes into [v]. *)

(** {1 Temporaries}

    A value parked while later operands are evaluated: in a root if it is a
    pointer, else in a wasm local. Temporaries are claimed while an operand list
    is evaluated and released once it is pushed. *)

type held

val hold : t -> pointer:bool -> held

val park : t -> held -> Instr.t list -> Instr.t list
(** [park frame h value] computes [value] and parks it in [h]. *)

val unpark : t -> held -> Instr.t list
(** Push the parked value. *)

val with_temps : t -> (unit -> 'a) -> 'a
(** Temporaries claimed while the function runs are released afterwards. *)

val define :
  ?prelude:Instr.t list ->
  t ->
  symbol:string ->
  Signature.t ->
  Instr.t list ->
  Func.t
(** The finished function: [prelude] runs first, before the frame exists; then
    the frame is registered on entry and released after the body's block, which
    every return branches to with its value. Pointer formals are copied into
    their roots and never read from their parameters again. *)
