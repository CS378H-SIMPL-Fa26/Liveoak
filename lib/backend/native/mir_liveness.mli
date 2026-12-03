(** Live-variable analysis and live ranges over selected machine code. Selection
    keeps every block, label and edge of the LOIR function, so the LOIR
    control-flow graph describes the machine code too. The function's [kept]
    registers are live at every point, whatever writes them. *)

type point = { block : Liveoak_ir.Loir.label; instruction_index : int }
(** An instruction by its block and index; the terminator's index is the block's
    instruction count. *)

type operation = Instruction of Mir.instr | Terminator of Mir.terminator

type instruction_facts = {
  point : point;
  position : int;
  operation : operation;
  use : Mir.Vreg_set.t;
  def : Mir.Vreg_set.t;
  before : Mir.Vreg_set.t;
  after : Mir.Vreg_set.t;
}

type range = { from : int; until : int }
(** The half-open span [\[from, until)] of sub-points. The operation at position
    [p] reads its operands at sub-point [2p] and writes its results at [2p + 1];
    the prologue writes the parameters at sub-point 1. *)

val input : int -> int
(** The sub-point where the operation at a position reads. *)

val output : int -> int
(** The sub-point where the operation at a position writes. *)

type block_span = { label : Liveoak_ir.Loir.label; first : int; last : int }
(** A block's positions, its terminator's last. *)

type t

val analyze : Liveoak_ir.Loir_cfg.t -> Mir.func -> t
(** The graph must have no unreachable blocks. Positions number the operations
    from 1 in the order of the function's blocks, its layout. Raises
    [Invalid_argument] when the function's labels are not the graph's. *)

val instructions : t -> instruction_facts list
(** In increasing position. *)

val instruction_facts : t -> point -> instruction_facts option

val blocks : t -> block_span list
(** In layout order, which is the order of positions. *)

val back_edges : t -> (Liveoak_ir.Loir.label * Liveoak_ir.Loir.label) list
(** The edges that close loops, as source and target: each goes to a block still
    being visited by a depth-first walk from the entry. *)

val ranges : t -> Mir.Vreg.t -> range list
(** The sub-points where a register holds a value, in order, disjoint and not
    adjacent: live just before an operation, live just after it, or written by
    it. Empty for a register that is never live and never written. *)

val live_at_calls : t -> Mir.Vreg_set.t
(** The registers live just before some call, or before an abort, which calls
    the runtime. *)
