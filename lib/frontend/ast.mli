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
  | Call of string * expr list
  | Unary of unop * expr
  | Binary of binop * expr * expr
  | Cond of expr * expr * expr

type var_decl = {
  vty : ty;
  names : (string * Loc.t) Nonempty.t; (* int a, b, c; *)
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

type formal = { fty : ty; fname : string; floc : Loc.t }

type method_decl = {
  ret : ty;
  mname : string;
  formals : formal list;
  body : block;
  mloc : Loc.t;
}

type t = Program of method_decl list
