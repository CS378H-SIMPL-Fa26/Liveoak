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

type virtual_dispatch = {
  receiver_class : class_name;
  method_owner : class_name;
  method_name : method_name;
  slot : int;
}
(** Static information retained at an indirect call site for whole-program
    analyses. The runtime still selects the implementation from the receiver's
    vtable; this record only bounds the implementations that may occupy the
    selected slot. *)

(** [Field] and [Slot] carry logical indices, not byte offsets. [Descriptor] and
    [Field] use an object base; [Vtable] uses a descriptor base; [Slot] uses a
    vtable base. The backend resolves each to a byte offset. *)
module Offset : sig
  type t = Descriptor | Vtable | Field of int | Slot of int
end

module Operand : sig
  type t =
    | Temp of temp
    | Var of var
    | Global of symbol
    | Str of string
    | Int of int32
    | Bool of bool
    | Null
end

(** Instructions. String operations have no opcode of their own: they are
    lowered to runtime calls. *)
module Instr : sig
  type binop = Iadd | Isub | Imul | Idiv | Imod | Ilt | Igt | Ieq | Req
  type unop = Ineg | Not

  type t =
    | Binary of { dest : temp; op : binop; lhs : Operand.t; rhs : Operand.t }
    | Unary of { dest : temp; op : unop; operand : Operand.t }
    | Copy of { dest : var; src : Operand.t }
    | Load of { dest : temp; base : Operand.t; offset : Offset.t }
    | Store of { base : Operand.t; offset : Offset.t; value : Operand.t }
    | Gc_write_barrier of {
        base : Operand.t;
        offset : Offset.t;
        value : Operand.t;
      }  (** [offset] is a [Field]. The call performs the pointer store too. *)
    | Call of { dest : temp option; callee : symbol; args : Operand.t list }
    | Call_indirect of {
        dest : temp option;
        callee : Operand.t;
        args : Operand.t list;
        dispatch : virtual_dispatch;
      }
    | Nullcheck of { ptr : Operand.t; method_name : method_name }
    | Source_line of int
        (** A debug-only boundary before the code for a source statement. *)
    | Keep_alive of var list
        (** Generates no code; the block's exit reads the variables. Debug
            builds put one before every exit, so a variable stays live, and a GC
            root, until the function leaves ([Loir_keep_named]). *)
end

module Terminator : sig
  type t =
    | Br of label
    | Cbr of { cond : Operand.t; if_true : label; if_false : label }
    | Ret of Operand.t option
    | Abort of { callee : symbol; args : Operand.t list }
end

module Block : sig
  type t = {
    label : label;
    hint : string option;
    instrs : Instr.t list;
    terminator : Terminator.t;
  }
end

module Method_ref : sig
  type t = { owner : class_name; name : method_name }
end

module Field : sig
  type t = { owner : class_name; name : field_name; ty : ty }
end

module Class : sig
  type t = {
    name : class_name;
    parent : class_name option;
    fields : Field.t list;  (** Effective fields in offset order. *)
    vtable : Method_ref.t list;  (** Effective implementations in slot order. *)
  }
end

module Func : sig
  type t = {
    name : symbol;
    params : (var * ty) list;
    locals : (var * ty) list;
    temps : (temp * ty) list;
        (** Types of generated temporaries, used to identify GC roots. *)
    ret : ty;
    blocks : Block.t list;  (** The first block is the entry. *)
    line : Liveoak_support.Loc.t;
        (** Where the source declares it; [Loc.dummy] for a function the
            compiler makes up. *)
    named : var list;
        (** The variables the source names, in slot order: the receiver, the
            formals and the hoisted locals. The rest of [locals] are join
            variables that lowering made. *)
  }
end

(** Source facts preserved by debug lowering. The native backend supplies
    addresses, stack slots, and byte offsets. *)
module Debug : sig
  type ty = Int | Bool | Class of string

  type variable = {
    name : string;
    ty : ty;
    line : int;
    parameter : bool;
    artificial : bool;
  }

  type procedure = {
    name : string;
    linkage : symbol;
    line : int;
    ret : ty option;
    variables : variable list;
  }

  type field = { name : string; ty : ty; index : int }

  type class_ = {
    name : string;
    parent : string option;
    fields : field list;
    field_count : int;
  }

  type t = { classes : class_ list; procedures : (symbol * procedure) list }
end

type t = {
  classes : Class.t list;
  literals : string list;  (** Sorted, deduplicated literal bytes. *)
  functions : Func.t list;
  debug : Debug.t option;
}
