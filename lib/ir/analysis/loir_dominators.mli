type t
(** Immediate dominators of reachable LOIR blocks, computed by the iterative
    reverse-postorder algorithm of Cooper, Harvey and Kennedy. *)

val compute : Loir_cfg.t -> t

val immediate : t -> Loir.label -> Loir.label option
(** None for the entry and for unreachable blocks. *)

val dominates : t -> Loir.label -> Loir.label -> bool

val children : t -> Loir.label -> Loir.label list
(** Immediate children, in descending reverse postorder. *)

val irreducible_edges : Loir_cfg.t -> t -> Loir_cfg.edge list
(** DFS backedges whose targets do not dominate their sources. A reachable CFG
    is reducible exactly when this list is empty. *)
