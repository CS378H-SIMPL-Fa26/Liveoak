(** Target-independent three-address IR. *)

type ty =
  | TInt
  | TBool
  | TPtr
  | TAddr
  | TVoid
      (** [TPtr] is a GC-traced object reference; [TAddr] is an untraced
          address. *)

type temp = string
type var = string
type label = string
type symbol = string
type class_name = string
type field_name = string
type method_name = string

(** [Field] and [Slot] carry logical indices, not byte offsets. [Descriptor] and
    [Field] use an object base; [Vtable] uses a descriptor base; [Slot] uses a
    vtable base. The backend resolves each to a byte offset. *)
type offset = Descriptor | Vtable | Field of int | Slot of int

type operand =
  | Temp of temp
  | Var of var
  | Global of symbol
  | Str of string
  | Int of int32
  | Bool of bool
  | Null

(** String operations are lowered to runtime calls. *)
type binop = Iadd | Isub | Imul | Idiv | Imod | Ilt | Igt | Ieq | Req

type unop = Ineg | Not

type instr =
  | Binary of { dest : temp; op : binop; lhs : operand; rhs : operand }
  | Unary of { dest : temp; op : unop; operand : operand }
  | Copy of { dest : var; src : operand }
  | Load of { dest : temp; base : operand; offset : offset }
  | Store of { base : operand; offset : offset; value : operand }
  | Gc_write_barrier of { base : operand; offset : offset; value : operand }
      (** [offset] is a [Field]. The call performs the pointer store too. *)
  | Call of { dest : temp option; callee : symbol; args : operand list }
  | Call_indirect of {
      dest : temp option;
      callee : operand;
      args : operand list;
    }
  | Nullcheck of { ptr : operand; method_name : method_name }

type terminator =
  | Br of label
  | Cbr of { cond : operand; if_true : label; if_false : label }
  | Ret of operand option
  | Abort of { callee : symbol; args : operand list }

type block = {
  label : label;
  hint : string option;
  instrs : instr list;
  terminator : terminator;
}

module Method_ref : sig
  type t = { owner : class_name; name : method_name }
end

module Field : sig
  type t = { owner : class_name; name : field_name; ty : ty }
end

type class_ = {
  name : class_name;
  parent : class_name option;
  fields : Field.t list;  (** Effective fields in offset order. *)
  vtable : Method_ref.t list;  (** Effective implementations in slot order. *)
}

type func = {
  name : symbol;
  params : (var * ty) list;
  locals : (var * ty) list;
  temps : (temp * ty) list;
      (** Types of generated temporaries, used to identify GC roots. *)
  ret : ty;
  blocks : block list;  (** The first block is the entry. *)
}

type t = {
  classes : class_ list;
  literals : string list;  (** Sorted, deduplicated literal bytes. *)
  functions : func list;
}
