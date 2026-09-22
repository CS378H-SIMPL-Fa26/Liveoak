(** What an instance of each class looks like and how a method is found from
    one, computed once from the checked program for every consumer that runs it:
    the interpreter and the code generators.

    Nothing here decides anything about the language. The typechecker numbered
    every field after the ones its class inherits, resolved every call to its
    declaring class, and the inherit pass proved the hierarchy a forest with
    invariant overrides and no shadowed fields, so the layout is a straight-line
    walk over those facts. Word sizes, header sizes and byte offsets are not
    layout facts: they differ per target and belong to each backend's ABI
    constants. *)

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
(** Every distinct string the program's code names, sorted: its non-empty string
    literals and the name of every method it calls (which the null-receiver
    abort prints). A back end pools these once. *)
