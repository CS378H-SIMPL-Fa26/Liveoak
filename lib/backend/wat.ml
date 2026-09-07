open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Sexplib

module Var_decl = struct
  type t =  {scope : Symtab.scope; name : string; slot : int; vty : Ast.ty;}

  let sexp_of_t t =
    Sexp.List [
      Sexp.Atom "local";
      Sexp.Atom ("$" ^ Int.to_string t.slot);
      Sexp.Atom "i32"
    ]
end

module Expr = struct
  type t = { desc : Typed_ast.expr_kind; ty : Ast.ty }

  let create ({desc : Typed_ast.expr_kind; ty: Ast.ty; eloc: Loc.t} : Typed_ast.expr) =
    {desc ; ty}

  let i32_const n =
    Sexp.Atom ("i32.const " ^ Int.to_string n)

  let unop_expr_sexp unop expr_sexp =
    match (unop : Typed_ast.unop) with
    | Ineg ->
        Sexp.List [Sexp.Atom "i32.sub"; i32_const 0; expr_sexp]
    | Not ->
        Sexp.List [Sexp.Atom "i32.eqz"; expr_sexp]
    | Srev ->
        failwith "String literals require memory allocation strategy"

  let binop_expr_sexp binop lhs_sexp rhs_sexp =
    ignore binop;
    ignore lhs_sexp;
    ignore rhs_sexp;
    Sexp.Atom "unimplemented"

  let rec sexp_of_t t =
    match t.desc with
    | Lit (LInt i) -> i32_const (Int32.to_int i)
    | Lit (LBool b) -> i32_const (if b then 1 else 0)
    | Lit (LString _str) ->
        failwith "String literals require memory allocation strategy"
    | Var {slot ; _} ->
        Sexp.List [Sexp.Atom "local.get"; Sexp.Atom ("$" ^ Int.to_string slot)]
    | Unary (unop, expr) ->
        unop_expr_sexp unop (sexp_of_t (create expr))
    | Binary (binop, rhs, lhs) ->
      binop_expr_sexp binop (sexp_of_t (create rhs)) (sexp_of_t (create lhs))
    | Cond (c, t_branch, e_branch) ->
        Sexp.List [
          Sexp.Atom "if";
          Sexp.List [Sexp.Atom "result"; Sexp.Atom "i32"];
          sexp_of_t (create c);
          Sexp.List [Sexp.Atom "then"; sexp_of_t (create t_branch)];
          Sexp.List [Sexp.Atom "else"; sexp_of_t (create e_branch)];
        ]
    | Call (a, b) -> failwith "haven't implement function calls yet"
end

module Stmt = struct
  type t

  let sexp_of t = ignore t;
end

module Method_decl = struct
  type t

  let sexp_of t = ignore t;
end

module Program = struct
  type t

  let sexp_of t = ignore t;
end

type t
