(** Class layout and dispatch tables shared by the interpreter and backend.

    Uses the checked hierarchy and field indices to collect inherited fields,
    assign vtable slots, and index method and constructor bodies. Field indices
    and vtable slots are logical; byte offsets are defined by the backend ABI.
*)

module T := Liveoak_sema.Typed_ast

type t

val of_program : T.t -> t
(** Raises [Failure] on a program that breaks a typechecker invariant. *)

val pass : (T.t, T.t * t) Liveoak_support.Pass.t
(** Carries the program through unchanged beside its layout. *)

val dump : Format.formatter -> t -> unit

val ancestors : t -> string -> string list
(** The parent chain, nearest first; empty at a root. *)

val subtype : t -> sub:string -> super:string -> bool
(** Reflexive: [sub] is [super] or has it as an ancestor. This is the walk the
    runtime does for a cast or an [instanceof]. *)

val fields : t -> string -> T.Field.t list
(** The effective fields: the parent's, then the class's own, in index order.
    Position equals [Field.index]. *)

val vtable : t -> string -> T.Method_ref.t list
(** Implementations in slot order. An inherited method keeps its parent's slot
    and implementation, an override replaces the implementation in that slot,
    and a new method takes the next slot. *)

val slot : t -> T.Method_ref.t -> int
(** A method's slot, which is the same in every descendant of its declaring
    class. *)

val dispatch : t -> runtime_class:string -> name:string -> T.Method_ref.t
(** The implementation a virtual call reaches on an object of [runtime_class]:
    the named entry of its vtable. *)

val method_body : t -> T.Method_ref.t -> T.Method.t
val constructor_body : t -> T.Constructor_ref.t -> T.Constructor.t

val entry : t -> T.Constructor_ref.t * T.Method_ref.t
(** How a run starts: Main's zero-argument constructor, then its [main]. The
    entry-point pass proved both exist. *)

val literals : t -> string list
(** Sorted, deduplicated nonempty string literals and called method names.
    Method names are included for null-receiver error messages. *)
