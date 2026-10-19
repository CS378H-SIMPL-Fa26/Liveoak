(** Linear-scan register allocation with interval splitting, over machine code.

    Each virtual register starts as one piece covering its live ranges
    ({!Mir_liveness.ranges}), holes included. Pieces are taken in order of their
    first sub-point, ties by last. A piece takes the first register of its pool
    that is free over the whole piece, where a piece in a hole leaves its
    register free. Otherwise the register whose holders are next used furthest
    away is taken from them, unless the piece itself is used later still: then
    the piece waits in its stack home until just before its next use that
    requires a register, and the rest is a new piece. A holder that gives up its
    register is cut where it meets the piece, or earlier at a block boundary in
    the least deeply nested loop; it waits in its stack home, and is reloaded
    into a new piece just before its next use that requires a register. A call's
    operands require none. Next uses are counted in the linear order of
    positions.

    Cuts fall between operations, never inside one. A piece that is live across
    a call, or that holds a parameter while the prologue pushes the shadow
    frame, may hold only a callee-saved register. A piece that is live across a
    division, or holds its divisor, may hold neither [rax] nor [rdx]. *)

val allocate :
  ?caller_saved:Register.t list ->
  ?callee_saved:Register.t list ->
  Mir.func ->
  Mir_liveness.t ->
  Allocation.t
(** Pools default to {!Allocation.caller_saved} and {!Allocation.callee_saved},
    and are tried in that order, earlier registers first. A custom pool must be
    a subset of its default; raises [Invalid_argument] otherwise. *)
