open Liveoak_support

module Expr : sig
  type binop = Add | Sub | Mul | Div | Mod | And | Or | Lt | Gt | Eq

  type unop =
    | Neg
    (* ~ *)
    | Not

  type lit = LInt of int32 | LBool of bool | LString of string

  type t = { desc : kind; loc : Loc.t }

  and kind =
    | Lit of lit
    | Var of string
    | This
    | Null
    | New of string * t list
    | MethodCall of t * string * t list  (** receiver, method, actuals *)
    | SuperCall of string * t list
        (** [super.m(...)]: [super] is a receiver form, never a value. *)
    | Unary of unop * t
    | Binary of binop * t * t
    | Cond of t * t * t
    | Cast of Ty.t * t  (** [((T) e)] *)
    | InstanceOf of t * string  (** [(e instanceof C)] *)
end

module Var_decl : sig
  type t = {
    ty : Ty.t;
    names : (string * Loc.t) Nonempty.t; (* int a, b, c; *)
    loc : Loc.t;
  }
end

module Stmt : sig
  type t = { desc : kind; loc : Loc.t }

  and kind =
    | Assign of string * Expr.t
    | CallStmt of Expr.t * string * Expr.t list
        (** receiver, method, actuals *)
    | SuperCallStmt of string * Expr.t list
    | If of Expr.t * block * block
    | While of Expr.t * block
    | Break
    | Return of Expr.t
    | Yield of Expr.t  (** [yield e;] *)
    | Receive of string * Expr.t
        (** [x = yield e;]: suspend with [e], then assign the sent value. *)
    | Skip

  and block = { decls : Var_decl.t list; stmts : t Nonempty.t }
end

module Formal : sig
  type t = { ty : Ty.t; name : string; loc : Loc.t }
end

module Method : sig
  type t = {
    ret : Ty.t;
    name : string;
    formals : Formal.t list;
    body : Stmt.block;
    loc : Loc.t;
  }
end

module Constructor : sig
  (** The optional leading delegation of a constructor body, with its actuals.
  *)
  type delegation = This of Expr.t list | Super of Expr.t list

  (* A constructor body is Delegation? VarDecl* Stmt*: unlike a Block it may be
     empty, and the delegation is a prefix rather than a statement. *)
  type t = {
    name : string;
    formals : Formal.t list;
    delegate : delegation option;
    decls : Var_decl.t list;
    stmts : Stmt.t list;
    loc : Loc.t;
  }
end

module Class : sig
  type t = {
    name : string;
    parent : string option;  (** the [extends] clause *)
    fields : Var_decl.t list;
    constructors : Constructor.t Nonempty.t option;
        (** [None] means the implicit field-derived constructor. *)
    methods : Method.t list;
    loc : Loc.t;
  }
end

type t = ClassProgram of Class.t list
