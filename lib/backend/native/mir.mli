(** Machine IR: x86-64 instructions over virtual registers, which instruction
    selection produces and register allocation consumes.

    Arithmetic is three-address here; the machine's two-address form is the
    fixup's business once registers are known. A few instructions stand for
    fixed sequences that no tiling may cut — a call, a division, a null check —
    and are expanded only after allocation. Widths follow the virtual registers'
    LOIR types: 32 bits for [int] and [bool], 64 for pointers and raw addresses.
*)

module Loir := Liveoak_ir.Loir

module Vreg : sig
  type t = { id : int; ty : Loir.ty; name : string }
  (** [id] alone identifies a virtual register; [name] is for printing. *)

  val compare : t -> t -> int
  val equal : t -> t -> bool
end

module Vreg_set : Set.S with type elt = Vreg.t
module Vreg_map : Map.S with type key = Vreg.t

type address =
  | Base of Vreg.t * int  (** [[base + displacement]] *)
  | Rip of string  (** [[rip + symbol]]: a global's or a literal's address *)

type operand = Reg of Vreg.t | Imm of int64 | Mem of address

(** The signed conditions; the subset has no unsigned ones (§8.2.4). *)
type condition = Eq | Ne | Lt | Le | Gt | Ge

val negate : condition -> condition
(** The condition that holds exactly when this one does not. *)

val swap : condition -> condition
(** The condition on swapped operands: [a < b] is [b > a]. *)

type alu = Add | Sub | Imul | Xor

val commutes : alu -> bool

type division = Quotient | Remainder
type callee = Direct of string | Indirect of Vreg.t

type instr =
  | Mov of { dst : Vreg.t; src : operand }
  | Lea of { dst : Vreg.t; src : address }
  | Store of { dst : address; src : operand; ty : Loir.ty }
      (** [src] is a register or an immediate of type [ty]. *)
  | Alu of { op : alu; dst : Vreg.t; lhs : Vreg.t; rhs : operand }
      (** [dst = lhs op rhs]. *)
  | Imul_imm of { dst : Vreg.t; src : operand; imm : int64 }
      (** The three-operand [imul], which overwrites nothing it reads. *)
  | Neg of { dst : Vreg.t; src : Vreg.t }
  | Cmp of { lhs : Vreg.t; rhs : operand }
  | Test of Vreg.t  (** Flags from a boolean: zero exactly when false. *)
  | Setcc of { cond : condition; dst : Vreg.t }
      (** Reads the flags the instruction before it set. *)
  | Div of { op : division; dst : Vreg.t; lhs : Vreg.t; rhs : Vreg.t }
      (** LiveOak's total division: the guards, [cdq] and [idiv] as one
          sequence. *)
  | Call of { dst : Vreg.t option; callee : callee; args : operand list }
      (** A safepoint. Arguments are registers or immediates. *)
  | Source_line of int
  | Nullcheck of { ptr : Vreg.t; method_name : string }

type terminator =
  | Jmp of Loir.label
  | Jcc of { cond : condition; if_true : Loir.label; if_false : Loir.label }
      (** Reads the flags the block's last instruction set. *)
  | Ret of { value : operand option; keep : Vreg.t list }
  | Abort of { callee : string; args : operand list; keep : Vreg.t list }
      (** An exit also reads [keep], which generates no code: the variables a
          debug build keeps alive until the function leaves. *)

type block = {
  label : Loir.label;
  instrs : instr list;
  terminator : terminator;
}

type func = {
  name : string;
  params : Vreg.t list;  (** In argument order, the receiver first. *)
  vregs : Vreg.t list;  (** Every virtual register, parameters included. *)
  ret : Loir.ty;
  blocks : block list;  (** In layout order; the first is the entry. *)
}

val use_def : instr -> Vreg_set.t * Vreg_set.t
(** The virtual registers an instruction reads and writes. *)

val terminator_uses : terminator -> Vreg_set.t
val successors : terminator -> Loir.label list
val pp_vreg : Format.formatter -> Vreg.t -> unit
val pp_func : Format.formatter -> func -> unit
