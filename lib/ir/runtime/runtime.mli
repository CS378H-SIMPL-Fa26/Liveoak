(** Calls into the LiveOak runtime, and the data it owns.

    Each routine fixes its own arity and result type here, so a call the runtime
    would reject cannot be written. The symbol names must agree with the runtime
    and with the backend's [Abi_constants]. *)

type value := (Loir_builder.t * Loir.Operand.t, Lower_error.t) result

val empty_string : Loir.Operand.t
(** The runtime's shared empty string, which every [String] starts out as. *)

val preamble_object : Liveoak_sema.Global.t -> Loir.Operand.t
(** The [in], [out] or [err] object the preamble provides. *)

val cast_check :
  Loir_builder.t -> Loir.Operand.t -> target:Loir.class_name -> value

val instance_of :
  Loir_builder.t -> Loir.Operand.t -> target:Loir.class_name -> value

val string_concat : Loir_builder.t -> Loir.Operand.t -> Loir.Operand.t -> value
val string_repeat : Loir_builder.t -> Loir.Operand.t -> Loir.Operand.t -> value
val string_reverse : Loir_builder.t -> Loir.Operand.t -> value

val string_compare : Loir_builder.t -> Loir.Operand.t -> Loir.Operand.t -> value
(** Negative, zero or positive, as the ordering of the two strings. *)

val preamble_call :
  Loir_builder.t ->
  Liveoak_sema.Global.t ->
  name:Loir.method_name ->
  ret:Loir.ty ->
  args:Loir.Operand.t list ->
  (Loir_builder.t * Loir.Operand.t option, Lower_error.t) result
(** An [Input] or [Output] method. The stream an [Output] writes to is passed as
    a trailing argument, so [out] and [err] share one routine. *)

module Initialize : sig
  (** The values uninitialized data starts out as. LiveOak has no uninitialized
      reads: a local, and a field the constructor never assigns, are the default
      for their type — zero, false, [""] or null. *)

  val allocate :
    Loir_builder.t ->
    Loir.class_name ->
    (Loir_builder.t * Loir.Operand.t, Lower_error.t) result
  (** A new instance with every field at its default. [lo_alloc] zero-fills,
      which already gives zero, false and null; only String needs a store. This
      is the only way to allocate, so the fields cannot be left unset. *)

  val locals :
    Loir_builder.t ->
    Liveoak_sema.Typed_ast.Var.t list ->
    (Loir_builder.t, Lower_error.t) result
  (** Every local set to its default, before the body runs. *)
end
