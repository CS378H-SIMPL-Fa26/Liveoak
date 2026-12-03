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
    analyses. [None] where no vtable is involved, as when a generator resumes
    through the address it carries. The runtime still selects the implementation
    from the receiver's vtable; this record only bounds the implementations that
    may occupy the selected slot. *)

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
        dispatch : virtual_dispatch option;
      }
    | Nullcheck of { ptr : Operand.t; method_name : method_name }
    | Source_line of int
        (** A debug-only boundary before the code for a source statement. *)
    | Keep_alive of var list
        (** Generates no code. Its variables are live at every point of the
            function, wherever it stands: a debug build puts its source
            variables in one, so a debugger can read each anywhere and the
            collector roots it throughout ([Loir_keep_named]). *)
end

module Generator : sig
  (** Carried by a [Func] that is a generator method: who it belongs to, and the
      protocol types its lowered signature no longer records. *)

  type t = {
    owner : class_name;
    method_name : method_name;
    input : ty option;
    default : Operand.t;
        (** What a completed generator returns: the default of the yielded type,
            which the lowered [Func.ret] cannot distinguish. *)
  }
end

module Terminator : sig
  type t =
    | Br of label
    | Cbr of { cond : Operand.t; if_true : label; if_false : label }
    | Ret of Operand.t option
    | Abort of { callee : symbol; args : Operand.t list }
    | Suspend of { value : Operand.t; resume : label; receive : var option }
        (** Yields [value] and stops; a resume continues at [resume], with any
            sent value delivered to [receive]. The generator pass replaces it.
        *)
    | Switch of { value : Operand.t; cases : label list; default : label }
        (** Continues at the [value]th of [cases], counting from zero, or at
            [default] when [value] is outside them. *)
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

(** What the source declared, as a debugger shows it. Lowering erases it from
    the instructions; debug information reads it back. *)
module Source : sig
  type ty =
    | Int
    | Bool
    | Ref of class_name  (** A string is [Ref "String"]. *)
    | Generator

  type nonrec var = { name : var; ty : ty; line : Liveoak_support.Loc.t }

  type func = {
    name : string;  (** The method's name, or a constructor's class. *)
    line : Liveoak_support.Loc.t;
    ret : ty option;  (** [None] for void. *)
    vars : var list;
        (** The variables the source names, in slot order: the receiver, the
            formals and the hoisted locals. *)
  }
end

module Field : sig
  type t = {
    owner : class_name;
    name : field_name;
    ty : ty;
    source : Source.ty;
  }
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
    source : Source.func option;
        (** [None] for a function the compiler makes up. The [locals] that
            [source] does not name are join variables lowering made. *)
    generator : Generator.t option;
        (** Set on a generator method's body, which carries [Suspend]
            terminators until the generator pass rewrites it. *)
  }
end

type t = {
  classes : Class.t list;
  literals : string list;  (** Sorted, deduplicated literal bytes. *)
  functions : Func.t list;
}
