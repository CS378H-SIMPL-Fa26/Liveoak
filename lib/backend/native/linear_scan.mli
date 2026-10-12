(** Linear-scan register allocation over machine code.

    A virtual register holds its register over a half-open span of positions:
    from its first, through its last read, which hands the register on because
    every instruction reads its operands before writing its result; or one past
    a final write that nothing reads. Parameters start at position 0, where the
    prologue writes them all at once.

    Intervals are taken in order of start. Each takes the first free register it
    may hold, or else the interval among it and the active ones that ends last
    spills whole: it lives in its stack home everywhere. An interval that
    crosses a call, and every parameter, since the prologue calls the runtime,
    may hold only a callee-saved register. *)

type interval = {
  vreg : Mir.Vreg.t;
  start : int;
  end_exclusive : int;
  crosses_call : bool;
}

val intervals : Mir.func -> Mir_liveness.t -> interval list
(** In allocation order: by start, then end, then register number. *)

val allocate :
  ?caller_saved:Register.t list ->
  ?callee_saved:Register.t list ->
  Mir.func ->
  Mir_liveness.t ->
  Allocation.t
(** Pools default to {!Allocation.caller_saved} and {!Allocation.callee_saved},
    and are tried in that order. A custom pool must be a subset of its default;
    raises [Invalid_argument] otherwise. *)
