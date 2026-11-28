open Loir
open Offset
open Operand
open Instr
open Terminator

let string_of_ty = function
  | TInt -> "int"
  | TBool -> "bool"
  | TPtr -> "ptr"
  | TAddr -> "addr"
  | TVoid -> "void"

let string_of_offset = function
  | Descriptor -> "descriptor"
  | Vtable -> "vtable"
  | Field index -> Printf.sprintf "field(%d)" index
  | Slot index -> Printf.sprintf "vtable_slot(%d)" index

let string_of_operand = function
  | Temp t -> t
  | Var v -> v
  | Global g -> "@" ^ g
  | Str s -> "@" ^ Liveoak_frontend.String_lit.to_source s
  | Int n -> Int32.to_string n
  | Bool b -> Bool.to_string b
  | Null -> "null"

let string_of_binop = function
  | Iadd -> "+"
  | Isub -> "-"
  | Imul -> "*"
  | Idiv -> "/"
  | Imod -> "%"
  | Ilt -> "<"
  | Igt -> ">"
  | Ieq | Req -> "=="

let string_of_unop = function Ineg -> "-" | Not -> "!"
let commas operands = String.concat ", " (List.map string_of_operand operands)

let address base offset =
  Printf.sprintf "[%s + %s]" (string_of_operand base) (string_of_offset offset)

let assign dest rhs = match dest with None -> rhs | Some d -> d ^ " = " ^ rhs

let string_of_instr = function
  | Binary { dest; op; lhs; rhs } ->
      Printf.sprintf "%s = %s %s %s" dest (string_of_operand lhs)
        (string_of_binop op) (string_of_operand rhs)
  | Unary { dest; op; operand } ->
      Printf.sprintf "%s = %s%s" dest (string_of_unop op)
        (string_of_operand operand)
  | Copy { dest; src } -> Printf.sprintf "%s = %s" dest (string_of_operand src)
  | Load { dest; base; offset } ->
      Printf.sprintf "%s = load %s" dest (address base offset)
  | Store { base; offset; value } ->
      Printf.sprintf "store %s, %s" (address base offset)
        (string_of_operand value)
  | Gc_write_barrier { base; offset; value } ->
      Printf.sprintf "call lo_gc_write_barrier, %s, %s, %s"
        (string_of_operand base) (string_of_offset offset)
        (string_of_operand value)
  | Call { dest; callee; args } ->
      let rhs =
        if args = [] then "call " ^ callee
        else "call " ^ callee ^ ", " ^ commas args
      in
      assign dest rhs
  | Call_indirect { dest; callee; args; dispatch = _ } ->
      assign dest ("call_indirect " ^ commas (callee :: args))
  | Nullcheck { ptr; method_name } ->
      Printf.sprintf "nullcheck %s, %S" (string_of_operand ptr) method_name
  | Source_line line -> Printf.sprintf "source_line %d" line
  | Keep_alive vars -> "keep_alive " ^ String.concat ", " vars

let string_of_terminator = function
  | Br label -> "br " ^ label
  | Cbr { cond; if_true; if_false } ->
      Printf.sprintf "cbr %s, %s, %s" (string_of_operand cond) if_true if_false
  | Ret None -> "ret"
  | Ret (Some value) -> "ret " ^ string_of_operand value
  | Abort { callee; args } ->
      if args = [] then "abort " ^ callee
      else "abort " ^ callee ^ ", " ^ commas args
  | Suspend { value; resume; receive } ->
      Printf.sprintf "suspend %s, %s%s" (string_of_operand value) resume
        (match receive with None -> "" | Some var -> ", -> " ^ var)
  | Switch { value; cases; default } ->
      Printf.sprintf "switch %s, [%s], %s" (string_of_operand value)
        (String.concat ", " cases) default

let pp_block ppf ({ label; hint; instrs; terminator } : Block.t) =
  (match hint with
  | None | Some "" -> Format.fprintf ppf "%s:@." label
  | Some hint -> Format.fprintf ppf "%s:     ; %s@." label hint);
  List.iter
    (fun instr -> Format.fprintf ppf "  %s@." (string_of_instr instr))
    instrs;
  Format.fprintf ppf "  %s@." (string_of_terminator terminator)

let typed (name, ty) = string_of_ty ty ^ " " ^ name

let string_of_source_ty : Source.ty -> string = function
  | Int -> "int"
  | Bool -> "bool"
  | Ref name -> name
  | Generator -> "generator"

let pp_source ppf ({ name; line; ret; vars } : Source.func) =
  let var ({ name; ty; line } : Source.var) =
    Printf.sprintf "%s: %s@%d" name (string_of_source_ty ty)
      (Liveoak_support.Loc.line line)
  in
  Format.fprintf ppf "  source %s@%d -> %s (%s)@." name
    (Liveoak_support.Loc.line line)
    (Option.fold ~none:"void" ~some:string_of_source_ty ret)
    (String.concat ", " (List.map var vars))

let pp_func ppf ({ name; params; locals; temps; ret; blocks; source } : Func.t)
    =
  Format.fprintf ppf "func %s(%s) -> %s {@." name
    (String.concat ", " (List.map typed params))
    (string_of_ty ret);
  Option.iter (pp_source ppf) source;
  if locals <> [] then
    Format.fprintf ppf "  locals %s@."
      (String.concat ", " (List.map typed locals));
  if temps <> [] then
    Format.fprintf ppf "  temps %s@."
      (String.concat ", " (List.map typed temps));
  List.iter (pp_block ppf) blocks;
  Format.fprintf ppf "}@."

let pp_field ({ owner; name; ty; source } : Field.t) =
  Printf.sprintf "%s %s.%s: %s" (string_of_ty ty) owner name
    (string_of_source_ty source)

let pp_method_ref ({ owner; name } : Method_ref.t) =
  Printf.sprintf "%s -> %s.%s" name owner name

let pp_class ppf ({ name; parent; fields; vtable } : Class.t) =
  Format.fprintf ppf "class %s%s {@." name
    (match parent with None -> "" | Some p -> " extends " ^ p);
  if fields <> [] then
    Format.fprintf ppf "  fields %s@."
      (String.concat ", " (List.map pp_field fields));
  if vtable <> [] then
    Format.fprintf ppf "  vtable %s@."
      (String.concat ", " (List.map pp_method_ref vtable));
  Format.fprintf ppf "}@."

let pp ppf ({ classes; literals; functions } : Loir.t) =
  List.iteri
    (fun i class_ ->
      if i > 0 then Format.fprintf ppf "@.";
      pp_class ppf class_)
    classes;
  if classes <> [] && literals <> [] then Format.fprintf ppf "@.";
  List.iter
    (fun literal ->
      Format.fprintf ppf "literal %s@."
        (Liveoak_frontend.String_lit.to_source literal))
    literals;
  if (classes <> [] || literals <> []) && functions <> [] then
    Format.fprintf ppf "@.";
  List.iteri
    (fun i func ->
      if i > 0 then Format.fprintf ppf "@.";
      pp_func ppf func)
    functions

let to_string ir = Format.asprintf "%a" pp ir
