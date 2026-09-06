open Liveoak_support
open Liveoak_frontend

type var = { name : string; slot : int; vty : Ast.ty; vloc : Loc.t }

type binop =
  | Iadd
  | Isub
  | Imul
  | Idiv
  | Imod  (** int, int -> int *)
  | Ilt
  | Igt
  | Ieq  (** int, int -> bool *)
  | Sconcat  (** String, String -> String *)
  | Srepeat  (** String, int -> String *)
  | Slt
  | Sgt
  | Seq  (** String, String -> bool *)
  | Beq  (** bool, bool -> bool *)
  | And
  | Or  (** bool, bool -> bool *)

type unop =
  | Ineg  (** int -> int *)
  | Srev  (** String -> String *)
  | Not  (** bool -> bool *)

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
  formals : var list;  (** slots [0 .. length formals - 1] *)
  locals : var list;  (** the slots after the formals *)
  body : block;
  mloc : Loc.t;
}

type t = Program of method_decl list

val string_of_binop : binop -> string
val string_of_unop : unop -> string
val dump : Format.formatter -> t -> unit
