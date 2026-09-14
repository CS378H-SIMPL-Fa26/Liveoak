(** The runtime ABI at the wasm pointer width: object and frame layout, the
    symbols generated code and data are named by, and which LO types are
    collector roots. *)

open Liveoak_frontend
module T := Liveoak_sema.Typed_ast
module Layout := Liveoak_ir.Layout

val header_size : int
(** class_descriptor, gc_bits, flags; fields follow, one [i32] each. *)

val field_offset : int -> int
val descriptor_size : int
val descriptor_vtable_offset : int
val string_length_offset : int
val string_data_offset : int

val root_offset : int -> int
(** A ShadowFrame is parent, num_roots, then the roots. *)

val frame_size : int -> int
(** Bytes for a frame of that many roots, keeping the stack 16-byte aligned. *)

val stream_offset : int
(** The Output singletons' hidden field: 0 for stdout, 1 for stderr. *)

val is_pointer : Ast.ty -> bool
(** Strings and objects are references into linear memory. *)

val instance_size : Layout.t -> string -> int
(** Header plus the effective fields; Output carries one hidden field, its
    stream. *)

val pointer_offsets : Layout.t -> string -> int list
(** Byte offsets of every effective pointer field, for the class descriptor. *)

val signature_of : T.Method_ref.t -> Wasm.Signature.t
(** [this] first; one result unless the method returns void. *)

val method_symbol : owner:string -> string -> string
val constructor_symbol : owner:string -> int -> string
val class_symbol : string -> string
val vtable_symbol : string -> string
val pointers_symbol : string -> string
val name_symbol : string -> string
val global_symbol : T.Binding.global -> string
val empty_string : string
val stack_pointer : string
