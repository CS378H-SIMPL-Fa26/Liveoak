(** Calls into the LiveOak runtime, and the data it owns.

    Each routine fixes its own arity and result type here, so a call the runtime
    would reject cannot be written. The symbol names must agree with the runtime
    and with the backend's [Abi_constants]. *)

type value := (Loir_builder.t * Loir.Operand.t, Lower_error.t) result

val empty_string : Loir.Operand.t
(** The runtime's shared empty string, which every [String] starts out as. *)

val class_descriptor : Loir.class_name -> Loir.Operand.t
(** The descriptor [lo_alloc], a cast and [instanceof] identify a class by. A
    class the compiler synthesizes, such as a generator's, has one too. *)

val abort_generator_exhausted : Loir.symbol
(** Exit 103: resuming a generator that has run off the end of its body. *)

val abort_generator_running : Loir.symbol
(** Exit 104: resuming a generator from inside its own body. *)

val abort_generator_unstarted : Loir.symbol
(** Exit 105: sending to a generator that has not been started. Codegen calls
    these three through an [Abort], so unlike the routines below they appear
    here as names rather than as something that emits the call. *)

val preamble_object : Liveoak_sema.Global.t -> Loir.Operand.t
(** The [in], [out] or [err] object the preamble provides. *)

val primitive_call : Loir_builder.t -> Dast.Expr.prim -> Loir.Operand.t list -> value
(** The primitive's routine on its operands, or [Prim_arity] when they are not
    the primitive's own. *)

module Initialize : sig
  (** The values uninitialized data starts out as. LiveOak has no uninitialized
      reads: a local, and a field the constructor never assigns, are the default
      for their type — zero, false, [""] or null. *)

  val default_value : Liveoak_frontend.Ty.t -> Loir.Operand.t option
  (** [None] for void, which has no value. *)

  val allocate :
    Loir_builder.t ->
    Loir.class_name ->
    (Loir_builder.t * Loir.Operand.t, Lower_error.t) result
  (** A new instance with every field at its default. [lo_alloc] zero-fills,
      which already gives zero, false and null; only String needs a store. This
      is the only way to allocate, so the fields cannot be left unset. *)

  val locals :
    Loir_builder.t -> Dast.Var.t list -> (Loir_builder.t, Lower_error.t) result
  (** Every local set to its default, before the body runs. *)
end
