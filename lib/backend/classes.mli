(** The declaration pre-scan: every class is known before any body is emitted,
    so a call can find its vtable slot and a [new] its String fields. *)

module T := Liveoak_sema.Typed_ast

type t

val of_program : T.Class.t list -> t
val all : t -> T.Class.t list

val slot : t -> T.Method_ref.t -> int
(** The method's index in its owner's vtable: declaration order. *)

val string_fields : t -> string -> T.Field.t list
val instance_size : T.Class.t -> int
