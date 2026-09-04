(** AST produced by type checking. Every expression carries its static type.
    This is a separate tree; the frontend AST remains unchanged. *)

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

val dump : Format.formatter -> t -> unit

