open Liveoak_support

type ty = TInt | TBool | TString
type binop = Add | Sub | Mul | Div | Mod | And | Or | Lt | Gt | Eq

type unop =
  | Neg
  (* ~ *)
  | Not

type lit = LInt of int32 | LBool of bool | LString of string

type expr = { desc : expr_kind; eloc : Loc.t }

and expr_kind =
  | Lit of lit
  | Var of string
  | Unary of unop * expr
  | Binary of binop * expr * expr
  | Cond of expr * expr * expr

type var_decl = {
  vty : ty;
  names : (string * Loc.t) Nonempty.t; (* int a, b, c; *)
  dloc : Loc.t;
}

type stmt = { desc : stmt_kind; sloc : Loc.t }
and stmt_kind = Assign of string * expr | Skip

type block = { bdecls : var_decl list; stmts : stmt Nonempty.t }
type body = { decls : var_decl list; block : block }
type t = Program of body

let mk_expr ~(loc : Loc.t) (desc : expr_kind) : expr = { desc; eloc = loc }
let mk_stmt ~(loc : Loc.t) (desc : stmt_kind) : stmt = { desc; sloc = loc }

let mk_var_decl ~(ty : ty) ~(names : (string * Loc.t) Nonempty.t) ~(loc : Loc.t)
    : var_decl =
  { vty = ty; names; dloc = loc }

(* The erase_locs family spells records literally on purpose: a new field must
   fail to compile here until someone decides whether it carries locations. *)
let rec erase_locs_expr (e : expr) : expr =
  let desc =
    match e.desc with
    | (Lit _ | Var _) as k -> k
    | Unary (op, e) -> Unary (op, erase_locs_expr e)
    | Binary (op, l, r) -> Binary (op, erase_locs_expr l, erase_locs_expr r)
    | Cond (c, a, b) ->
        Cond (erase_locs_expr c, erase_locs_expr a, erase_locs_expr b)
  in
  { desc; eloc = Loc.dummy }

let erase_locs_var_decl (d : var_decl) : var_decl =
  {
    vty = d.vty;
    names = Nonempty.map (fun (n, _) -> (n, Loc.dummy)) d.names;
    dloc = Loc.dummy;
  }

let erase_locs_stmt (s : stmt) : stmt =
  let desc =
    match s.desc with
    | Assign (x, e) -> Assign (x, erase_locs_expr e)
    | Skip -> Skip
  in
  { desc; sloc = Loc.dummy }

let erase_locs_block (b : block) : block =
  {
    bdecls = List.map erase_locs_var_decl b.bdecls;
    stmts = Nonempty.map erase_locs_stmt b.stmts;
  }

let erase_locs (Program { decls; block } : t) : t =
  Program
    {
      decls = List.map erase_locs_var_decl decls;
      block = erase_locs_block block;
    }

let string_of_ty : ty -> string = function
  | TInt -> "int"
  | TBool -> "bool"
  | TString -> "String"

let string_of_binop : binop -> string = function
  | Add -> "+"
  | Sub -> "-"
  | Mul -> "*"
  | Div -> "/"
  | Mod -> "%"
  | And -> "&"
  | Or -> "|"
  | Lt -> "<"
  | Gt -> ">"
  | Eq -> "="

let string_of_unop : unop -> string = function Neg -> "~" | Not -> "!"

let rec dump_expr (ppf : Format.formatter) (e : expr) : unit =
  match e.desc with
  | Lit (LInt n) -> Format.fprintf ppf "(int %ld)" n
  | Lit (LBool b) -> Format.fprintf ppf "(bool %b)" b
  | Lit (LString s) -> Format.fprintf ppf "(string %s)" (Token.escaped_string s)
  | Var x -> Format.fprintf ppf "(var %s)" x
  | Unary (op, e) ->
      Format.fprintf ppf "@[<hv 2>(unary %s@ %a)@]" (string_of_unop op)
        dump_expr e
  | Binary (op, l, r) ->
      Format.fprintf ppf "@[<hv 2>(binary %s@ %a@ %a)@]" (string_of_binop op)
        dump_expr l dump_expr r
  | Cond (c, a, b) ->
      Format.fprintf ppf "@[<hv 2>(cond@ %a@ %a@ %a)@]" dump_expr c dump_expr a
        dump_expr b

let dump_var_decl (ppf : Format.formatter) (d : var_decl) : unit =
  Format.fprintf ppf "@[<h>(decl %s" (string_of_ty d.vty);
  Nonempty.iter (fun (n, _) -> Format.fprintf ppf " %s" n) d.names;
  Format.fprintf ppf ")@]"

let dump_stmt (ppf : Format.formatter) (s : stmt) : unit =
  match s.desc with
  | Assign (x, e) ->
      Format.fprintf ppf "@[<hv 2>(assign %s@ %a)@]" x dump_expr e
  | Skip -> Format.fprintf ppf "(skip)"

let dump_block (ppf : Format.formatter) (b : block) : unit =
  Format.fprintf ppf "@[<v 2>(block";
  List.iter (fun d -> Format.fprintf ppf "@ %a" dump_var_decl d) b.bdecls;
  Nonempty.iter (fun s -> Format.fprintf ppf "@ %a" dump_stmt s) b.stmts;
  Format.fprintf ppf ")@]"

let dump (ppf : Format.formatter) (Program { decls; block } : t) : unit =
  Format.fprintf ppf "@[<v 2>(program";
  List.iter (fun d -> Format.fprintf ppf "@ %a" dump_var_decl d) decls;
  Format.fprintf ppf "@ %a)@]" dump_block block
