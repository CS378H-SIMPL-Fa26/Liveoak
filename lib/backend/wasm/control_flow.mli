module Loir = Liveoak_ir.Loir
(** Beyond Relooper's dominator-tree translation of reducible LOIR CFGs. Branch
    targets remain symbolic until emission determines lexical depths. *)

type t =
  | Actions of Loir.label * Loir.Instr.t list
  | Block of Loir.label * t list
  | Loop of Loir.label * t list
  | If of Loir.Operand.t * t list * t list
  | Br of Loir.label
  | Switch of Loir.Operand.t * Loir.label list * Loir.label
      (** A [br_table]: every target is an enclosing label. *)
  | Ret of Loir.label * Loir.Operand.t option
  | Abort of Loir.label * Loir.symbol * Loir.Operand.t list

val of_cfg :
  Liveoak_ir.Loir_cfg.t -> (t list, Liveoak_ir.Loir_cfg.edge list) result
(** Translate reachable blocks exactly once. An error identifies irreducible
    backedges; run Loir_reducible first. *)
