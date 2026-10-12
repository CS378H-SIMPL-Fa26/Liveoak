(** Keeping the collector's view current around a call. Before it, every root in
    a register is published to its slot and every dead root's slot is cleared;
    after it, every live root in a register is re-read, since the collector may
    have moved its object. A spilled root lives in its slot already. *)

val save : Buffer.t -> Frame.t -> Allocation.t -> live:Mir.Vreg_set.t -> unit
(** [live]: the registers live just before the call. *)

val reload : Buffer.t -> Frame.t -> Allocation.t -> live:Mir.Vreg_set.t -> unit
(** [live]: the registers live just after the call, its result excluded. *)
