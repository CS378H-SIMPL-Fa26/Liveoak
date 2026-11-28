(** A validated control-flow graph view of one LOIR function. *)

module Label_set : Set.S with type elt = Loir.label
module Label_map : Map.S with type key = Loir.label

type edge_kind =
  | Unconditional
  | True_branch
  | False_branch
  | Case of int
  | Default

type edge = { source : Loir.label; target : Loir.label; kind : edge_kind }

type node = {
  block : Loir.Block.t;
  successors : edge list;
  predecessors : edge list;
}

type error =
  | Empty_function of Loir.symbol
  | Duplicate_label of Loir.label
  | Missing_target of { source : Loir.label; target : Loir.label }

type t

val build : Loir.Func.t -> (t, error list) result
val function_name : t -> Loir.symbol
val entry : t -> Loir.label
val labels : t -> Loir.label list
val find_node : t -> Loir.label -> node option
val successors : t -> Loir.label -> edge list
val predecessors : t -> Loir.label -> edge list
val edges : t -> edge list
val reachable : t -> Label_set.t
val preorder : t -> Loir.label list
val postorder : t -> Loir.label list
val reverse_postorder : t -> Loir.label list
val back_edges : t -> edge list

val layout : t -> Loir.label list
(** Reachable reverse postorder followed by unreachable blocks in source order.
*)

val pp_error : Format.formatter -> error -> unit
val pp : Format.formatter -> t -> unit
