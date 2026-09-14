(** The declaration pre-scan. Before any body is emitted, every class's
    effective layout is decided once — parent-first fields, inherited vtable
    slots, String fields, pointer map, and instance size — so calls and [new]
    work regardless of declaration order. *)

module T := Liveoak_sema.Typed_ast

type t

val of_program : T.Class.t list -> t

val slot : t -> T.Method_ref.t -> int
(** The method's index in its owner's effective vtable. Inherited methods keep
    their parent slot; overrides replace that slot; new methods append. *)

val string_fields : t -> string -> T.Field.t list
(** The effective fields a [new] must set to the empty string after [lo_alloc].
*)

val pointer_offsets : t -> string -> int list
(** Byte offsets of every effective pointer field, for the class descriptor. *)

val methods : t -> string -> T.Method_ref.t list
(** The effective vtable entries in slot order. *)

val instance_size : t -> string -> int
(** Header plus fields; Output carries one hidden field, its stream. *)
