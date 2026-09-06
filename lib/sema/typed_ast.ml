open Liveoak_support
open Liveoak_frontend

type expr = { desc : expr_kind; ty : Ast.ty; eloc : Loc.t }

and expr_kind =
  | Lit of Ast.lit
  | Var of string
  | Call of string * expr list
  | Unary of Ast.unop * expr
  | Binary of Ast.binop * expr * expr
  | Cond of expr * expr * expr

type var_decl = {
  vty : Ast.ty;
  names : (string * Loc.t) Nonempty.t;
  dloc : Loc.t;
}

type stmt = { desc : stmt_kind; sloc : Loc.t }

and stmt_kind =
  | Assign of string * expr
  | If of expr * block * block
  | While of expr * block
  | Break
  | Return of expr
  | Skip

and block = { bdecls : var_decl list; stmts : stmt Nonempty.t }

type formal = { fty : Ast.ty; fname : string; floc : Loc.t }

type method_decl = {
  ret : Ast.ty;
  mname : string;
  formals : formal list;
  body : block;
  mloc : Loc.t;
}

type t = Program of method_decl list

let rec dump_expr_desc ppf = function
  | Lit (Ast.LInt n) -> Format.fprintf ppf "(int %ld)" n
  | Lit (Ast.LBool b) -> Format.fprintf ppf "(bool %b)" b
  | Lit (Ast.LString s) ->
      Format.fprintf ppf "(string %s)" (String_lit.to_source s)
  | Var name -> Format.fprintf ppf "(var %s)" name
  | Call (name, args) ->
      Format.fprintf ppf "@[<hv 2>(call %s" name;
      List.iter (fun arg -> Format.fprintf ppf "@ %a" dump_expr arg) args;
      Format.fprintf ppf ")@]"
  | Unary (op, operand) ->
      Format.fprintf ppf "@[<hv 2>(unary %s@ %a)@]"
        (Ast_printer.string_of_unop op) dump_expr operand
  | Binary (op, left, right) ->
      Format.fprintf ppf "@[<hv 2>(binary %s@ %a@ %a)@]"
        (Ast_printer.string_of_binop op) dump_expr left dump_expr right
  | Cond (condition, yes, no) ->
      Format.fprintf ppf "@[<hv 2>(cond@ %a@ %a@ %a)@]" dump_expr condition
        dump_expr yes dump_expr no

and dump_expr ppf (e : expr) =
  Format.fprintf ppf "@[<hv 2>(typed %s@ %a)@]"
    (Ast_printer.string_of_ty e.ty) dump_expr_desc e.desc

let dump_var_decl ppf (d : var_decl) =
  Format.fprintf ppf "@[<h>(decl %s" (Ast_printer.string_of_ty d.vty);
  Nonempty.iter (fun (name, _) -> Format.fprintf ppf " %s" name) d.names;
  Format.fprintf ppf ")@]"

let rec dump_stmt ppf (s : stmt) =
  match s.desc with
  | Assign (name, value) ->
      Format.fprintf ppf "@[<hv 2>(assign %s@ %a)@]" name dump_expr value
  | If (condition, yes, no) ->
      Format.fprintf ppf "@[<v 2>(if@ %a@ %a@ %a)@]" dump_expr condition
        dump_block yes dump_block no
  | While (condition, body) ->
      Format.fprintf ppf "@[<v 2>(while@ %a@ %a)@]" dump_expr condition
        dump_block body
  | Break -> Format.pp_print_string ppf "(break)"
  | Return value -> Format.fprintf ppf "@[<hv 2>(return@ %a)@]" dump_expr value
  | Skip -> Format.pp_print_string ppf "(skip)"

and dump_block ppf (b : block) =
  Format.fprintf ppf "@[<v 2>(block";
  List.iter (fun decl -> Format.fprintf ppf "@ %a" dump_var_decl decl) b.bdecls;
  Nonempty.iter (fun stmt -> Format.fprintf ppf "@ %a" dump_stmt stmt) b.stmts;
  Format.fprintf ppf ")@]"

let dump_method ppf (m : method_decl) =
  Format.fprintf ppf "@[<v 2>@[<h>(method %s %s (formals"
    (Ast_printer.string_of_ty m.ret) m.mname;
  List.iter
    (fun (formal : formal) ->
      Format.fprintf ppf " (%s %s)" (Ast_printer.string_of_ty formal.fty)
        formal.fname)
    m.formals;
  Format.fprintf ppf ")@]@ %a)@]" dump_block m.body

let dump ppf (Program methods) =
  Format.fprintf ppf "@[<v 2>(program";
  List.iter (fun method_ -> Format.fprintf ppf "@ %a" dump_method method_) methods;
  Format.fprintf ppf ")@]"
