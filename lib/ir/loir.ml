type ty = TInt | TBool | TPtr | TVoid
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

type dest = Temp_dest of temp | Var_dest of var

(* The backend resolves symbolic offsets according to its target layout. *)
type offset =
  | Descriptor
  | Field of class_name * field_name
  | Vtable
  | Slot of class_name * method_name

type binop =
  | Iadd
  | Isub
  | Imul
  | Idiv
  | Imod
  | Ilt
  | Igt
  | Ieq
  | Sconcat
  | Srepeat
  | Slt
  | Sgt
  | Seq
  | Req

type unop = Ineg | Srev | Not

type instr =
  | Binary of { dest : temp; op : binop; lhs : operand; rhs : operand }
  | Unary of { dest : temp; op : unop; operand : operand }
  | Copy of { dest : dest; src : operand }
  | Load of { dest : temp; base : operand; offset : offset }
  | Store of { base : operand; offset : offset; value : operand }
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
  | Unreachable

type block = {
  label : label;
  hint : string option;
  instrs : instr list;
  terminator : terminator;
}

type method_ref = { owner : class_name; name : method_name }
type field = { owner : class_name; name : field_name; ty : ty }
type vtable_entry = { name : method_name; implementation : method_ref }

type class_ = {
  name : class_name;
  parent : class_name option;
  fields : field list;
  vtable : vtable_entry list;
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
          { owner = f.owner; name = f.name; ty = lower_ty f.ty })
        (Layout.fields layout c.name);
    vtable =
      List.map
        (fun (m : T.Method_ref.t) ->
          { name = m.name; implementation = { owner = m.owner; name = m.name } })
        (Layout.vtable layout c.name);
  }

let lower (T.Program classes) layout : t =
  {
    classes = List.map (lower_class layout) classes;
    literals = Layout.literals layout;
    functions = []; (*TODO: implement the recursive descent w/ the 3-address-design*)
  }
