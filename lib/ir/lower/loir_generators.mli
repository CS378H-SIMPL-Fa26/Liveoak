(** Replaces every generator body with the three functions that implement it: a
    class whose objects hold the suspended state, a factory under the method's
    original symbol, and a resume function that runs the body. Runs between
    lowering and both backends, which cannot emit a [Suspend]. *)

val pass : (Loir.t, Loir.t) Liveoak_support.Pass.t

(** The rest of this is what the lowering has to agree with the pass about. The
    remaining labels and field positions are the pass's own. *)

val body_label : Loir.label
(** The label a generator body's entry block takes, so that dispatch can branch
    to it without the pass renaming anything. *)

val state : Loir.Offset.t
(** Where the generator keeps its state, which [done] reads and [send] tests. *)

val resume_address : Loir.Offset.t
(** Where it keeps the address of its resume function, which [next] and [send]
    call through. *)

module State : sig
  (** [fresh] is zero, so the zero fill [lo_alloc] gives already reads as an
      unstarted generator. *)

  val fresh : int32
  val finished : int32
end
