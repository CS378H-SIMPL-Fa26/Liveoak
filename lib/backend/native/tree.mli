(** Low-level trees: a LOIR block's instructions regrown into the expression
    trees instruction selection tiles.

    A temporary defined by a pure instruction (an operator or a load) and read
    exactly once becomes an edge: its definition is folded into its reader.
    Folding keeps the block's order. A definition is folded only into the next
    instruction that consumes pending definitions, and only while it is the most
    recent one pending, so no other code runs between a folded computation's old
    place and its new one. Everything else is a leaf: a variable, a temporary
    read more than once (a shared node, which cuts the tree), a constant, or a
    symbol. Calls and the other fixed sequences keep their operands as leaves.
*)

module Loir := Liveoak_ir.Loir

type leaf =
  | Var of Loir.var
  | Temp of Loir.temp
  | Num of int64  (** An [int], a [bool] as 0 or 1, or [null] as 0. *)
  | Global of string
      (** A global symbol's address: a pre-bound object, a class descriptor, the
          shared empty string. *)
  | Str of string  (** A pooled literal's address, by its bytes. *)

type dest = To_var of Loir.var | To_temp of Loir.temp

type operator =
  | Binary of Loir.Instr.binop
      (** [int] arithmetic and comparisons; [Req] compares pointers. *)
  | Unary of Loir.Instr.unop
  | Address  (** [+ptr(base, displacement)], with a constant displacement. *)
  | Load  (** [load(address)]. *)
  | Store  (** [store(address, value)]; a statement. *)
  | Move of dest  (** [move(value)] into a register; a statement. *)
  | Branch of { if_true : Loir.label; if_false : Loir.label }
      (** [cbr(condition)]; ends a block. *)
  | Return  (** [ret] with zero or one child; ends a block. *)

type t =
  | Leaf of { leaf : leaf; ty : Loir.ty }
  | Node of { op : operator; kids : t list; ty : Loir.ty }
      (** Statements and block ends have type [TVoid]. *)

type statement =
  | Tree of t  (** Rooted at a [Store] or a [Move]. *)
  | Fixed of Loir.Instr.t
      (** A call, a write barrier or a null check, whose operands are leaves
          already. *)

type exit =
  | Exit_tree of t  (** Rooted at a [Branch] or a [Return]. *)
  | Jump of Loir.label
  | Abort of { callee : string; args : Loir.Operand.t list }

type block = {
  label : Loir.label;
  statements : statement list;
  exit : exit;
  keep : Loir.var list;
      (** Variables a [Return] or an [Abort] exit reads beyond its operands: the
          block's [Keep_alive]. *)
}

val build : Loir.Func.t -> block list
(** Every block of the function, in its order. *)

val pp : Format.formatter -> t -> unit
(** As an S-expression. *)
