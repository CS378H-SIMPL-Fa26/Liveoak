(** The declaration pre-scan. Before any body is emitted, every class's layout
    is decided once — its vtable slots, its String fields, its instance size —
    so a call can find its slot and a [new] its defaults regardless of
    declaration order. *)

module T := Liveoak_sema.Typed_ast

type t

val of_program : T.Class.t list -> t

val slot : t -> T.Method_ref.t -> int
(** The method's index in its owner's vtable: declaration order. *)

val string_fields : t -> string -> T.Field.t list
(** The fields a [new] must set to the empty string after [lo_alloc]. *)

val instance_size : t -> string -> int
(** Header plus fields; Output carries one hidden field, its stream. *)
