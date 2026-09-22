type ty = TInt | TBool | TPtr | TAddr | TVoid
type temp = string
type var = string
type label = string
type symbol = string
type class_name = string
type field_name = string
type method_name = string

type operand =
  | Temp of temp
  | Var of var
  | Global of symbol
  | Str of string
  | Int of int32
  | Bool of bool
  | Null

type binop = Iadd | Isub | Imul | Idiv | Imod | Ilt | Igt | Ieq | Req
type unop = Ineg | Not

type instr =
  | Binary of { dest : temp; op : binop; lhs : operand; rhs : operand }
  | Unary of { dest : temp; op : unop; operand : operand }
  | Copy of { dest : var; src : operand }
  | Load of { dest : temp; base : operand; offset : int }
  | Store of { base : operand; offset : int; value : operand }
  | Gc_write_barrier of { base : operand; offset : int; value : operand }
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

module Method_ref = struct
  type t = { owner : class_name; name : method_name }
end

module Field = struct
  type t = { owner : class_name; name : field_name; ty : ty; offset : int }
end

type class_ = {
  name : class_name;
  parent : class_name option;
  fields : Field.t list;
  vtable : Method_ref.t list;
}

type func = {
  name : symbol;
  params : (var * ty) list;
  locals : (var * ty) list;
  (* Temporary types identify GC-visible pointers for later passes. *)
  temps : (temp * ty) list;
  ret : ty;
  blocks : block list;
}

type t = {
  classes : class_ list;
  literals : string list;
  functions : func list;
}

module T = Liveoak_sema.Typed_ast

(* x86-64 objects have a 16-byte header and 8-byte field slots. *)
let field_offset index = 16 + (8 * index)

let lower_ty : Liveoak_frontend.Ast.ty -> ty = function
  | TInt -> TInt
  | TBool -> TBool
  | TString | TClass _ | TNull -> TPtr
  | TVoid -> TVoid

let lower_class layout (c : T.Class.t) =
  {
    name = c.name;
    parent = c.parent;
    fields =
      List.map
        (fun (f : T.Field.t) ->
          {
            Field.owner = f.owner;
            name = f.name;
            ty = lower_ty f.ty;
            offset = field_offset f.index;
          })
        (Layout.fields layout c.name);
    vtable =
      List.map
        (fun (m : T.Method_ref.t) ->
          { Method_ref.owner = m.owner; name = m.name })
        (Layout.vtable layout c.name);
  }

let lower (T.Program classes) layout : t =
  {
    classes = List.map (lower_class layout) classes;
    literals = Layout.literals layout;
    functions = [];
    (*TODO: implement the recursive descent w/ the 3-address-design*)
  }
