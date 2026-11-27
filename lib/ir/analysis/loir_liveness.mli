(** Backward liveness of LOIR variables and temporaries, over the whole CFG
    including loop back edges. Variables and temporaries are separate
    namespaces. Every value is tracked; a client that cares about some (a
    backend's GC roots, say) filters the sets itself.

    A [Keep_alive]'s variables are read by its block's exit rather than where
    the instruction stands, so they are still live at the terminator, a [Ret] or
    an [Abort] whose runtime call is a safepoint. A [Suspend]'s receive var dies
    on the edge to its resume block, which is where it is written. *)

module Value : sig
  type t = Var of Loir.var | Temp of Loir.temp

  val compare : t -> t -> int
end

module Value_set : Set.S with type elt = Value.t

type t

val definition : Loir.Instr.t -> Value.t option
(** The value an instruction writes, if any. *)

val analyze : Loir_cfg.t -> t
(** Facts for every block of the graph, reachable or not. *)

val live_in : t -> Loir.label -> Value_set.t

val before : t -> Loir.label -> Value_set.t list
(** Live immediately before each instruction, in order. *)

val before_terminator : t -> Loir.label -> Value_set.t
(** Live immediately before the terminator: what it and the block's exit read,
    and what is live into any successor. *)
