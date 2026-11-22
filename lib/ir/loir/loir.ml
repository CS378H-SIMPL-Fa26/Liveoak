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
        dispatch : virtual_dispatch;
      }
    | Nullcheck of { ptr : Operand.t; method_name : method_name }
    | Source_line of int
    | Keep_alive of var list
end

module Terminator = struct
  type t =
    | Br of label
    | Cbr of { cond : Operand.t; if_true : label; if_false : label }
    | Ret of Operand.t option
    | Abort of { callee : symbol; args : Operand.t list }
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

module Field = struct
  type t = { owner : class_name; name : field_name; ty : ty }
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
    line : Liveoak_support.Loc.t;
    named : var list;
  }
end

module Debug = struct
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
  literals : string list;
  functions : Func.t list;
  debug : Debug.t option;
}
