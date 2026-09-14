(** The function under emission: a map from its values to the places they live,
    and the code that creates those places on entry and releases them on exit.

    A place is a slot in the function's shadow-stack frame — a block in linear
    memory the collector can see and update — or a wasm local. Pointers take
    slots, since the collector moves objects; scalars take locals. Entries are
    made at creation for the function's variables and on demand for the values
    the emitter must hold across a call; the map only grows. Wasm local
    numbering: [this] and the formals are the parameters, then the hoisted
    locals, then the frame address, then the result local, then the scalar
    temporaries. *)

open Liveoak_sema
open Wasm
module Layout := Liveoak_ir.Layout

type t

val create :
  ?receiver:bool ->
  Layout.t ->
  Literals.t ->
  formals:Typed_ast.Var.t list ->
  locals:Typed_ast.Var.t list ->
  t
(** [receiver] (default true): the function takes [this] as its first parameter.
*)

val layout : t -> Layout.t
val literals : t -> Literals.t

type place

val place : t -> Typed_ast.Var.t -> place
(** A formal's or local's. *)

val self : t -> place
(** The receiver's. *)

val result : t -> place
(** Where a return leaves its value, for [define] to push once the frame is
    released. *)

val temporary : t -> pointer:bool -> place
(** A fresh place for a value with no name. *)

val read : t -> place -> Body.t
(** Push the place's value. *)

val write : t -> place -> Body.t -> Body.t
(** [write frame place value] computes [value] and stores it in [place]. *)

val define : t -> symbol:string -> Signature.t -> Body.t -> Func.t
(** The finished function: the frame is registered on entry and released after
    the body's block, which every return branches to, its value left in [result]
    and pushed last. Pointer formals are copied into their slots and never read
    from their parameters again. *)
