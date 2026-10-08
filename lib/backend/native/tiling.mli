(** Instruction selection by maximal munch: a rule catalog is a tree grammar
    over {!Tree} operators, and choosing instructions is choosing a derivation.

    Selecting a tree takes two passes. Labelling, bottom-up, records which
    nonterminals each node's subtree can be derived from. Reduction, top-down
    from the goal, takes at each node the derivable rule that covers the most
    nodes, ties going to catalog order; reduces the nodes that rule exposes; and
    runs its template after theirs, so code comes out in post-order. *)

module Loir := Liveoak_ir.Loir

type nonterminal =
  | Reg  (** A value in a register. *)
  | Imm  (** A constant, free as an immediate. *)
  | Addr  (** An address, free inside a memory operand. *)
  | Flags  (** The condition a compare leaves behind. *)
  | Stmt  (** An effect with no value; the goal. *)

(** What a rule delivers for its nonterminal. *)
type value =
  | Reg_value of Mir.Vreg.t
  | Imm_value of int64
  | Addr_value of Mir.address
  | Flags_value of Mir.condition
  | Stmt_value

type leaf_kind =
  | Val  (** A variable or a temporary. *)
  | Num  (** A constant. *)
  | Sym  (** A symbol's address. *)

(** An operation tree: IR operators and leaves, with nonterminals where a rule
    stops and another takes over. *)
type pattern =
  | Nt of nonterminal  (** Exposes the node here, demanding the nonterminal. *)
  | Leaf of leaf_kind
  | Op of operator * pattern list

and operator = { name : string; matches : Tree.operator -> bool }

type env = {
  emit : Mir.instr -> unit;
  result : Loir.ty -> Mir.Vreg.t;
      (** The register for this rule's result: the destination its consumer
          proposed, or a fresh one. *)
  vreg_of_leaf : Tree.leaf -> Loir.ty -> Mir.Vreg.t;
  symbol_of_leaf : Tree.leaf -> string;
  finish : Mir.terminator -> unit;
}
(** What a template may do: emit code, make registers, and end the block. *)

type rule = {
  name : string;  (** The code template, as a reader would write it. *)
  lhs : nonterminal;
  pattern : pattern;
  template : env -> Tree.t -> value list -> value;
      (** Given the node the rule covers at its root and the values its exposed
          nodes delivered, left to right. *)
}

val select :
  catalog:rule list ->
  env:(target:Mir.Vreg.t option -> env) ->
  ?target:Mir.Vreg.t ->
  Tree.t ->
  nonterminal ->
  value
(** Derive the tree from the nonterminal and emit its code. [target] proposes a
    destination for the root's value; [env] builds a template's environment for
    the destination proposed to it. Raises [Invalid_argument] when the catalog
    cannot derive the tree. *)

val pp_pattern : Format.formatter -> pattern -> unit
