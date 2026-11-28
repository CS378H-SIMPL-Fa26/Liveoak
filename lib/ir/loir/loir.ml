type ty = TInt | TBool | TPtr | TAddr | TVoid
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

module Offset = struct
  type t = Descriptor | Vtable | Field of int | Slot of int
end

module Operand = struct
  type t =
    | Temp of temp
    | Var of var
    | Global of symbol
    | Str of string
    | Int of int32
    | Bool of bool
    | Null
end

module Instr = struct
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
      }
    | Call of { dest : temp option; callee : symbol; args : Operand.t list }
    | Call_indirect of {
        dest : temp option;
        callee : Operand.t;
        args : Operand.t list;
        dispatch : virtual_dispatch option;
      }
    | Nullcheck of { ptr : Operand.t; method_name : method_name }
    | Source_line of int
    | Keep_alive of var list
end

module Generator = struct
  type t = {
    owner : class_name;
    method_name : method_name;
    input : ty option;
    default : Operand.t;
  }
end

module Terminator = struct
  type t =
    | Br of label
    | Cbr of { cond : Operand.t; if_true : label; if_false : label }
    | Ret of Operand.t option
    | Abort of { callee : symbol; args : Operand.t list }
    | Suspend of { value : Operand.t; resume : label; receive : var option }
    | Switch of { value : Operand.t; cases : label list; default : label }
end

module Block = struct
  type t = {
    label : label;
    hint : string option;
    instrs : Instr.t list;
    terminator : Terminator.t;
  }
end

module Method_ref = struct
  type t = { owner : class_name; name : method_name }
end

module Source = struct
  type ty = Int | Bool | Ref of class_name | Generator
  type nonrec var = { name : var; ty : ty; line : Liveoak_support.Loc.t }

  type func = {
    name : string;
    line : Liveoak_support.Loc.t;
    ret : ty option;
    vars : var list;
  }
end

module Field = struct
  type t = {
    owner : class_name;
    name : field_name;
    ty : ty;
    source : Source.ty;
  }
end

module Class = struct
  type t = {
    name : class_name;
    parent : class_name option;
    fields : Field.t list;
    vtable : Method_ref.t list;
  }
end

module Func = struct
  type t = {
    name : symbol;
    params : (var * ty) list;
    locals : (var * ty) list;
    temps : (temp * ty) list;
    ret : ty;
    blocks : Block.t list;
    source : Source.func option;
    generator : Generator.t option;
  }
end

type t = {
  classes : Class.t list;
  literals : string list;
  functions : Func.t list;
}
