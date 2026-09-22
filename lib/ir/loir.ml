type ty =
  | TInt
  | TBool
  | TPtr
  | TVoid

type temp = string
type var = string
type label = string
type symbol = string
type class_name = string
type field_name = string
type method_name = string

(* ---------------------------------------------------------------------- *)
(* Operands and destinations                                               *)

type operand =
  | Temp of temp
  | Var of var
  | Global of symbol
  | Str of string
  | Int of int32
  | Bool of bool
  | Null

type dest =
  | Temp_dest of temp
  | Var_dest of var

(* Symbolic offsets. The backend resolves these to byte offsets according
   to the native object/vtable layout. *)
type offset =
  | Descriptor
  | Field of class_name * field_name
  | Vtable
  | Slot of class_name * method_name

(* ---------------------------------------------------------------------- *)
(* Operators                                                               *)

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

type unop =
  | Ineg
  | Srev
  | Not

(* ---------------------------------------------------------------------- *)
(* Instructions                                                            *)

type instr =
  | Binary of {
      dest : temp;
      op : binop;
      lhs : operand;
      rhs : operand;
    }
  | Unary of {
      dest : temp;
      op : unop;
      operand : operand;
    }
  | Copy of {
      dest : dest;
      src : operand;
    }
  | Load of {
      dest : temp;
      base : operand;
      offset : offset;
    }
  | Store of {
      base : operand;
      offset : offset;
      value : operand;
    }
  | Call of {
      dest : temp option;
      callee : symbol;
      args : operand list;
    }
  | Call_indirect of {
      dest : temp option;
      callee : operand;
      args : operand list;
    }
  | Nullcheck of {
      ptr : operand;
      method_name : method_name;
    }
  | Phi of {
      dest : temp;
      incoming : (operand * label) list;
    }

(* ---------------------------------------------------------------------- *)
(* Control flow                                                            *)

type terminator =
  | Br of label
  | Cbr of {
      cond : operand;
      if_true : label;
      if_false : label;
    }
  | Ret of operand option
  | Unreachable

type block = {
  label : label;
  hint : string option;
  instrs : instr list;
  terminator : terminator;
}

(* ---------------------------------------------------------------------- *)
(* Module metadata                                                         *)

type class_ = {
  name : class_name;
  parent : class_name option;

  (* Effective fields, in logical layout order. The backend determines
     their actual byte offsets. *)
  fields : (field_name * ty) list;

  (* Effective vtable, in slot order:
       method name * implementing function symbol
  *)
  vtable : (method_name * symbol) list;
}

type func = {
  name : symbol;
  params : (var * ty) list;
  locals : (var * ty) list;

  (* Every generated temporary and its value type. This lets later passes
     distinguish integer/boolean values from GC-visible pointers without
     reconstructing types from defining instructions. *)
  temps : (temp * ty) list;

  ret : ty;
  blocks : block list;
}

type t = {
  classes : class_ list;
  functions : func list;
}

(* ---------------------------------------------------------------------- *)
(* Printing                                                                *)

let string_of_ty = function
  | TInt -> "int"
  | TBool -> "bool"
  | TPtr -> "ptr"
  | TVoid -> "void"

let string_of_dest = function
  | Temp_dest t -> t
  | Var_dest v -> v

let string_of_offset = function
  | Descriptor -> "descriptor"
  | Field (c, f) ->
      Printf.sprintf "field(%s.%s)" c f
  | Vtable ->
      "vtable"
  | Slot (c, m) ->
      Printf.sprintf "vtable_slot(%s.%s)" c m

let string_of_operand = function
  | Temp t -> t
  | Var v -> v
  | Global g -> "@" ^ g
  | Str s -> "@" ^ Liveoak_frontend.String_lit.to_source s
  | Int n -> Int32.to_string n
  | Bool b -> Bool.to_string b
  | Null -> "null"

let string_of_binop = function
  | Iadd
  | Sconcat ->
      "+"
  | Isub ->
      "-"
  | Imul
  | Srepeat ->
      "*"
  | Idiv ->
      "/"
  | Imod ->
      "%"
  | Ilt
  | Slt ->
      "<"
  | Igt
  | Sgt ->
      ">"
  | Ieq
  | Seq
  | Req ->
      "=="

let string_of_unop = function
  | Ineg -> "-"
  | Srev -> "~"
  | Not -> "!"

let commas operands =
  String.concat ", " (List.map string_of_operand operands)

let address base offset =
  Printf.sprintf "[%s + %s]"
    (string_of_operand base)
    (string_of_offset offset)

let assign dest rhs =
  match dest with
  | None -> rhs
  | Some d -> d ^ " = " ^ rhs

let string_of_instr = function
  | Binary { dest; op; lhs; rhs } ->
      Printf.sprintf "%s = %s %s %s"
        dest
        (string_of_operand lhs)
        (string_of_binop op)
        (string_of_operand rhs)

  | Unary { dest; op; operand } ->
      Printf.sprintf "%s = %s%s"
        dest
        (string_of_unop op)
        (string_of_operand operand)

  | Copy { dest; src } ->
      Printf.sprintf "%s = %s"
        (string_of_dest dest)
        (string_of_operand src)

  | Load { dest; base; offset } ->
      Printf.sprintf "%s = load %s"
        dest
        (address base offset)

  | Store { base; offset; value } ->
      Printf.sprintf "store %s, %s"
        (address base offset)
        (string_of_operand value)

  | Call { dest; callee; args } ->
      let rhs =
        if args = [] then
          "call " ^ callee
        else
          "call " ^ callee ^ ", " ^ commas args
      in
      assign dest rhs

  | Call_indirect { dest; callee; args } ->
      let operands = callee :: args in
      assign dest ("call_indirect " ^ commas operands)

  | Nullcheck { ptr; method_name } ->
      Printf.sprintf "nullcheck %s, %S"
        (string_of_operand ptr)
        method_name

  | Phi { dest; incoming } ->
      let incoming =
        incoming
        |> List.map (fun (value, label) ->
               Printf.sprintf "[%s, %s]"
                 (string_of_operand value)
                 label)
        |> String.concat ", "
      in
      Printf.sprintf "%s = phi %s" dest incoming

let string_of_terminator = function
  | Br label ->
      "br " ^ label

  | Cbr { cond; if_true; if_false } ->
      Printf.sprintf "cbr %s, %s, %s"
        (string_of_operand cond)
        if_true
        if_false

  | Ret None ->
      "ret"

  | Ret (Some value) ->
      "ret " ^ string_of_operand value

  | Unreachable ->
      "unreachable"

(* ---------------------------------------------------------------------- *)
(* Pretty printing                                                         *)

let pp_block ppf { label; hint; instrs; terminator } =
  (match hint with
  | None
  | Some "" ->
      Format.fprintf ppf "%s:@." label
  | Some hint ->
      Format.fprintf ppf "%s:     ; %s@." label hint);

  List.iter
    (fun instr ->
      Format.fprintf ppf "  %s@." (string_of_instr instr))
    instrs;

  Format.fprintf ppf "  %s@."
    (string_of_terminator terminator)

let typed (name, ty) =
  string_of_ty ty ^ " " ^ name

let pp_func ppf { name; params; locals; temps; ret; blocks } =
  Format.fprintf ppf "func %s(%s) -> %s {@."
    name
    (String.concat ", " (List.map typed params))
    (string_of_ty ret);

  if locals <> [] then
    Format.fprintf ppf "  locals %s@."
      (String.concat ", " (List.map typed locals));

  if temps <> [] then
    Format.fprintf ppf "  temps %s@."
      (String.concat ", " (List.map typed temps));

  List.iter (pp_block ppf) blocks;

  Format.fprintf ppf "}@."

let pp_field (name, ty) =
  typed (name, ty)

let pp_vtable_entry (method_name, symbol) =
  Printf.sprintf "%s -> %s" method_name symbol

let pp_class ppf { name; parent; fields; vtable } =
  Format.fprintf ppf "class %s%s {@."
    name
    (match parent with
    | None -> ""
    | Some p -> " extends " ^ p);

  if fields <> [] then
    Format.fprintf ppf "  fields %s@."
      (String.concat ", " (List.map pp_field fields));

  if vtable <> [] then
    Format.fprintf ppf "  vtable %s@."
      (String.concat ", " (List.map pp_vtable_entry vtable));

  Format.fprintf ppf "}@."

let pp ppf { classes; functions } =
  List.iteri
    (fun i class_ ->
      if i > 0 then Format.fprintf ppf "@.";
      pp_class ppf class_)
    classes;

  if classes <> [] && functions <> [] then
    Format.fprintf ppf "@.";

  List.iteri
    (fun i func ->
      if i > 0 then Format.fprintf ppf "@.";
      pp_func ppf func)
    functions

let to_string ir =
  Format.asprintf "%a" pp ir
