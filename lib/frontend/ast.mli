open Liveoak_support

type ty =
  | TInt
  | TBool
  | TString
  | TClass of string
  | TNull
      (** The type of [null]: below every class type. Never written in source;
          only the typechecker produces it. *)
  | TVoid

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
  | This
  | Null
  | New of string * expr list
  | MethodCall of expr * string * expr list  (** receiver, method, actuals *)
  | SuperCall of string * expr list
      (** [super.m(...)]: [super] is a receiver form, never a value. *)
  | Unary of unop * expr
  | Binary of binop * expr * expr
  | Cond of expr * expr * expr
  | Cast of ty * expr  (** [((T) e)] *)
  | InstanceOf of expr * string  (** [(e instanceof C)] *)

type var_decl = {
  vty : ty;
  names : (string * Loc.t) Nonempty.t; (* int a, b, c; *)
  dloc : Loc.t;
}

type stmt = { desc : stmt_kind; sloc : Loc.t }

and stmt_kind =
  | Assign of string * expr
  | CallStmt of expr * string * expr list  (** receiver, method, actuals *)
  | SuperCallStmt of string * expr list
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

(** The optional leading delegation of a constructor body, with its actuals. *)
type delegation = This of expr list | Super of expr list

(* A constructor body is Delegation? VarDecl* Stmt*: unlike a Block it may be
   empty, and the delegation is a prefix rather than a statement. *)
type constructor_decl = {
  ctor_name : string;
  ctor_formals : formal list;
  ctor_delegate : delegation option;
  ctor_decls : var_decl list;
  ctor_stmts : stmt list;
  ctor_loc : Loc.t;
}

type class_decl = {
  class_name : string;
  parent : string option;  (** the [extends] clause *)
  fields : var_decl list;
  constructors : constructor_decl Nonempty.t option;
      (** [None] means the implicit field-derived constructor. *)
  methods : method_decl list;
  class_loc : Loc.t;
}

type t = ClassProgram of class_decl list
