(** Keeping the collector's view current around a call. Before it, every live
    root in a register is published to its slot; after it, every live root in a
    register is re-read, since the collector may have moved its object. A root
    in its stack home is in its slot already, and a dead root's slot is null
    already: the rewrite clears it where the root dies. *)

val save :
  Buffer.t ->
  Frame.t ->
  Allocation.t ->
  position:int ->
  live:Mir.Vreg_set.t ->
  unit
(** [live]: the registers live just before the call at [position]. *)

val reload :
  Buffer.t ->
  Frame.t ->
  Allocation.t ->
  position:int ->
  live:Mir.Vreg_set.t ->
  unit
(** [live]: the registers live just after the call at [position], its result
    excluded. *)
