(** Backward pointer liveness over LOIR, including branches and loop backedges.
    Variables and temporaries have distinct namespaces; TAddr is untraced. *)
module Value : sig
  type t = Var of string | Temp of string

  val compare : t -> t -> int
end

module Value_set : Set.S with type elt = Value.t

type t

val analyze : Liveoak_ir.Loir.Func.t -> t
val entry : t -> Liveoak_ir.Loir.label -> Value_set.t

val before : t -> Liveoak_ir.Loir.label -> Value_set.t list
(** Live pointer homes immediately before each instruction, in source order. *)

val before_terminator : t -> Liveoak_ir.Loir.label -> Value_set.t
