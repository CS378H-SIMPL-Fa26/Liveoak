open Liveoak_support
open Liveoak_frontend

module Var : sig
  (** A formal or hoisted local *)

  type t = {
    name : string;
    slot : int;  (** belonging to a single invocation frame *)
    ty : Ty.t;  (** validated non-void type *)
    loc : Loc.t;
  }
end

module Field : sig
  type t = {
    owner : string;  (** The declaring class. *)
    name : string;
    index : int;
        (** Logical index: declaration order, continuing from the fields the
            owner inherits, so objects are laid out parent-first. *)
    ty : Ty.t;  (** Validated non-void type. *)
    loc : Loc.t;
  }
end

module Binding : sig
  (** A resolved variable read or assignment target. [Local] includes formals;
      [Field] always accesses the current [this], never an external receiver. *)

  type t = Local of Var.t | Field of Field.t | Global of Global.t
end

module Target : sig
  (** An assignable location: a frame variable or a field of the current [this].
      The pre-bound names are readable but never assignable. *)

  type t = Local of Var.t | Field of Field.t
end

module Method_ref : sig
  (** Resolved direct-call target. Owner and name uniquely identify an LO-3
      method; parameter types are non-void, while the return type may be void.
  *)

  type t = { owner : string; name : string; params : Ty.t list; ret : Ty.t }
end

module Constructor_ref : sig
  (** Resolved constructor target. Owner and parameter count uniquely identify
      it; parameter types are validated, non-void types. *)

  type t = { owner : string; params : Ty.t list }
end

module Expr : sig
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
    | Req
        (** reference equality -> bool; the operands are related reference
            types, or either is null *)
    | And
    | Or  (** bool, bool -> bool; the right operand short-circuits *)

  type unop =
    | Ineg  (** int -> int *)
    | Srev  (** String -> String *)
    | Not  (** bool -> bool *)

  (** Expressions always produce a value. Class names have been resolved. An
      expression that can only be null has type [Ty.Null], which no variable,
      field, parameter or return type ever has. *)

  type t = {
    desc : kind;
    ty : Ty.t;  (** validated non-void type *)
    loc : Loc.t;
  }

  and kind =
    | Lit of Ast.Expr.lit
    | Var of Binding.t
    | This  (** [ty] is the enclosing class. *)
    | Null  (** [ty] is [Ty.Null]. *)
    | New of Constructor_ref.t * t list
        (** Evaluate actuals left-to-right, allocate, then run the constructor.
        *)
    | MethodCall of call  (** Target has a non-void return type. *)
    | Unary of unop * t
    | Binary of binop * t * t
    | Cond of t * t * t
    | Cast of cast * t
        (** [ty] is the target class. An [Upcast] is the identity; a [Downcast]
            checks the operand's runtime class and aborts on failure. Null
            passes either way. *)
    | InstanceOf of t * string
        (** [ty] is bool: whether the operand is non-null and its runtime class
            is the named class or a descendant. *)
    | Resume of t * t option
        (** [g.next()] ([None]) or [g.send(a)] ([Some a]): evaluate [g], then
            [a]; abort if [g] is null; run it to its next yield. [ty] is the
            generator's output type. *)
    | Is_done of t  (** [g.done()]: [ty] is bool; aborts if [g] is null. *)

  and cast = Upcast | Downcast

  and call = {
    receiver : t;
    target : Method_ref.t;
    actuals : t list;
    dispatch : dispatch;
  }
  (** The receiver's class is the target owner or one of its descendants.
      Actuals have been checked against the target signature. Evaluate receiver
      first, then actuals left-to-right; a virtual call still checks for a null
      receiver at runtime. *)

  (** [Virtual]: the receiver's runtime class selects the implementation, which
      may override the target. [Direct]: a [super.m(...)] call, whose receiver
      is [this] and whose implementation is exactly the target's, found by
      walking the static parent chain. *)
  and dispatch = Virtual | Direct

  val string_of_binop : binop -> string
  val string_of_unop : unop -> string
end

module Stmt : sig
  type t = { desc : kind; loc : Loc.t }

  and kind =
    | Assign of Target.t * Expr.t
    | CallStmt of Expr.call  (** Target returns void; no discarded values. *)
    | If of Expr.t * block * block
    | While of Expr.t * block
    | Break
    | Yield of Expr.t
    | Receive of Target.t * Expr.t
    | Return of Expr.t
    | Skip

  and block = t Nonempty.t
end

module Method : sig
  (** Implementations of the synthetic Input/Output methods. Output calls retain
      their receiver so the runtime can distinguish stdout from stderr. *)

  type intrinsic =
    | Read_int
    | Read_bool
    | Read_string
    | Eof
    | Print_int
    | Print_bool
    | Print_string
    | Println

  type body = Source of Stmt.block | Intrinsic of intrinsic

  type t = {
    target : Method_ref.t;
    formals : Var.t list;  (** slots [0 .. length formals - 1] *)
    locals : Var.t list;  (** the slots after the formals *)
    body : body;
        (** Ordinary non-void source methods return on every path. Generator
            methods yield and finish by falling through. Void source methods
            contain no return statements and finish by falling through. *)
    loc : Loc.t;
  }
end

module Constructor : sig
  type delegation = {
    target : Constructor_ref.t;
    actuals : Expr.t list;
    loc : Loc.t;
  }
  (** A checked this(...) or super(...) call: the target's owner is either the
      enclosing class (an acyclic sibling chain) or its parent. Runs on the
      current object without allocating a new one. *)

  (** If a user class declares no constructors, the typechecker synthesizes one
      before checking constructors. *)

  type t = {
    target : Constructor_ref.t;
    formals : Var.t list;  (** Frame slots starting at zero. *)
    locals : Var.t list;  (** Hoisted locals, in slots after the formals. *)
    delegate : delegation option;
        (** Runs before the remaining body on the same [this] instance. *)
    body : Stmt.t list;
        (** Contains no returns. May be empty for delegation- only constructors
            or a synthesized constructor for a class with no fields. *)
    loc : Loc.t;
    synthesized : bool;
        (** The typechecker made it; the source has no code of its own here. *)
  }
end

module Class : sig
  type t = {
    name : string;
    parent : string option;
    fields : Field.t list;
        (** The class's own fields in declaration order; their indices follow
            the parent's effective fields. *)
    constructors : Constructor.t list;
    methods : Method.t list;
    loc : Loc.t;
  }
end

type t = Program of Class.t list

val dump : Format.formatter -> t -> unit

(** {1 Printers for the pieces later trees share} *)

val sexp_of_var : Var.t -> Sexp.t
val sexp_of_field : Field.t -> Sexp.t
val binding_words : Binding.t -> string list
val target_words : Target.t -> string list
val sexp_of_method_ref : Method_ref.t -> Sexp.t
val sexp_of_constructor_ref : Constructor_ref.t -> Sexp.t
val string_of_intrinsic : Method.intrinsic -> string
