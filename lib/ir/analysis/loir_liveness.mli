(** Live-variable analysis, live ranges, and live intervals for one LOIR
    function. The definitions and algorithms follow Lecture 10. *)

module Vreg : sig
  type t = Temp of Loir.temp | Var of Loir.var

  val compare : t -> t -> int
end

module Vreg_set : Set.S with type elt = Vreg.t
module Vreg_map : Map.S with type key = Vreg.t
module Position_set : Set.S with type elt = int

type point = { block : Loir.label; instruction_index : int }

module Point_map : Map.S with type key = point

type operation = Instruction of Loir.Instr.t | Terminator of Loir.Terminator.t

type use_def = { use : Vreg_set.t; def : Vreg_set.t }

type block_facts = {
  use : Vreg_set.t;
  def : Vreg_set.t;
  live_in : Vreg_set.t;
  live_out : Vreg_set.t;
}

type instruction_facts = {
  point : point;
  position : int;
  operation : operation;
  use : Vreg_set.t;
  def : Vreg_set.t;
  before : Vreg_set.t;
  after : Vreg_set.t;
}

type live_interval = {
  first : int;
  last : int;
  holes : Position_set.t;
}

type error =
  | Cfg_mismatch of Loir.symbol
  | Unreachable_blocks of Loir.label list
  | Unknown_vreg of Vreg.t

type t

val use_def_of_instruction : Loir.Instr.t -> use_def
val use_def_of_terminator : Loir.Terminator.t -> use_def
val use_def_of_block : Loir.Block.t -> use_def

(** Requires a CFG for [func] whose unreachable blocks have already been
    removed, as assumed by the Lecture 10 algorithm. *)
val analyze : Loir.Func.t -> Loir_cfg.t -> (t, error) result

val block_facts : t -> Loir.label -> block_facts option

(** Instruction facts in reverse-postorder layout and increasing position. *)
val instructions : t -> instruction_facts list

val instruction_facts : t -> point -> instruction_facts option
val facts_at_position : t -> int -> instruction_facts option
val type_of_vreg : t -> Vreg.t -> Loir.ty option

(** Definition 19. Empty for a declared virtual register that never occurs. *)
val live_range : t -> Vreg.t -> Position_set.t

(** Definition 20. [None] exactly when the live range is empty. *)
val live_interval : t -> Vreg.t -> live_interval option

val ranges : t -> Position_set.t Vreg_map.t
val intervals : t -> live_interval Vreg_map.t

(** Pointer-typed virtual registers live immediately before the instruction. *)
val roots_before : t -> point -> Vreg_set.t

val pp_vreg : Format.formatter -> Vreg.t -> unit
val pp_error : Format.formatter -> error -> unit
