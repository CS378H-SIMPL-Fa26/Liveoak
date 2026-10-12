(** Live-variable analysis, live ranges and live intervals over selected machine
    code. Selection keeps every block, label and edge of the LOIR function, so
    the LOIR control-flow graph describes the machine code too. *)

module Position_set : Set.S with type elt = int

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

type live_interval = { first : int; last : int; holes : Position_set.t }
(** The span from a live range's first position to its last, with the positions
    inside it where the register is dead. *)

type t

val analyze : Liveoak_ir.Loir_cfg.t -> Mir.func -> t
(** The graph must have no unreachable blocks. Positions number the operations
    from 1 in reverse postorder. Raises [Invalid_argument] when the function's
    labels are not the graph's. *)

val instructions : t -> instruction_facts list
(** In reverse-postorder layout and increasing position. *)

val instruction_facts : t -> point -> instruction_facts option
val facts_at_position : t -> int -> instruction_facts option

val live_interval : t -> Mir.Vreg.t -> live_interval option
(** [None] exactly when the live range is empty. *)

val intervals : t -> live_interval Mir.Vreg_map.t

val crosses_call : t -> Mir.Vreg_set.t
(** The registers live across some call: live before and after it, and not the
    call's own result. A call clobbers every caller-saved register, so these may
    hold only callee-saved ones. *)
