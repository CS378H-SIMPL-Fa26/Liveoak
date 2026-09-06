open Liveoak_support
open Liveoak_frontend

type var = { name : string; slot : int; vty : Ast.ty; vloc : Loc.t }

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
  | Beq
  | And
  | Or

type unop = Ineg | Srev | Not

type expr = { desc : expr_kind; ty : Ast.ty; eloc : Loc.t }

and expr_kind =
  | Lit of Ast.lit
  | Var of var
  | Call of string * expr list
  | Unary of unop * expr
  | Binary of binop * expr * expr
  | Cond of expr * expr * expr

type stmt = { desc : stmt_kind; sloc : Loc.t }

and stmt_kind =
  | Assign of var * expr
  | If of expr * block * block
  | While of expr * block
  | Break
  | Return of expr
  | Skip

and block = stmt Nonempty.t

type method_decl = {
  ret : Ast.ty;
  mname : string;
  formals : var list;
  locals : var list;
  body : block;
  mloc : Loc.t;
}

type t = Program of method_decl list

let string_of_binop : binop -> string = function
  | Iadd -> "i+"
  | Isub -> "i-"
  | Imul -> "i*"
  | Idiv -> "i/"
  | Imod -> "i%"
  | Ilt -> "i<"
  | Igt -> "i>"
  | Ieq -> "i="
  | Sconcat -> "s+"
  | Srepeat -> "s*"
  | Slt -> "s<"
  | Sgt -> "s>"
  | Seq -> "s="
  | Beq -> "b="
  | And -> "&"
  | Or -> "|"

let string_of_unop : unop -> string = function
  | Ineg -> "i~"
  | Srev -> "s~"
  | Not -> "!"

let string_of_ty = Ast_printer.string_of_ty

let sexp_of_var (v : var) : Sexp.t =
  Sexp.list ~box:H [ string_of_int v.slot; v.name; string_of_ty v.vty ] []

let rec sexp_of_expr (e : expr) : Sexp.t =
  let desc =
    match e.desc with
    | Lit l -> Ast_printer.sexp_of_lit l
    | Var v -> Sexp.list [ "var"; string_of_int v.slot; v.name ] []
    | Call (f, args) -> Sexp.list [ "call"; f ] (List.map sexp_of_expr args)
    | Unary (op, e) ->
        Sexp.list [ "unary"; string_of_unop op ] [ sexp_of_expr e ]
    | Binary (op, l, r) ->
        Sexp.list
          [ "binary"; string_of_binop op ]
          [ sexp_of_expr l; sexp_of_expr r ]
    | Cond (c, a, b) ->
        Sexp.list [ "cond" ] [ sexp_of_expr c; sexp_of_expr a; sexp_of_expr b ]
  in
  Sexp.list [ "typed"; string_of_ty e.ty ] [ desc ]

let rec sexp_of_stmt (s : stmt) : Sexp.t =
  match s.desc with
  | Assign (v, e) ->
      Sexp.list [ "assign"; string_of_int v.slot; v.name ] [ sexp_of_expr e ]
  | If (c, then_, else_) ->
      Sexp.list ~box:V [ "if" ]
        [ sexp_of_expr c; sexp_of_block then_; sexp_of_block else_ ]
  | While (c, body) ->
      Sexp.list ~box:V [ "while" ] [ sexp_of_expr c; sexp_of_block body ]
  | Break -> Sexp.list [ "break" ] []
  | Return e -> Sexp.list [ "return" ] [ sexp_of_expr e ]
  | Skip -> Sexp.list [ "skip" ] []

and sexp_of_block (b : block) : Sexp.t =
  Sexp.list ~box:V [ "block" ] (List.map sexp_of_stmt (Nonempty.to_list b))

let sexp_of_method (m : method_decl) : Sexp.t =
  let header =
    Sexp.Seq
      ( H,
        [
          Atom "method";
          Atom (string_of_ty m.ret);
          Atom m.mname;
          Sexp.list ~box:H [ "formals" ] (List.map sexp_of_var m.formals);
        ] )
  in
  Sexp.List
    ( V,
      [
        header;
        Sexp.list [ "locals" ] (List.map sexp_of_var m.locals);
        sexp_of_block m.body;
      ] )

let dump (ppf : Format.formatter) (Program methods : t) : unit =
  Sexp.pp ppf (Sexp.list ~box:V [ "program" ] (List.map sexp_of_method methods))
