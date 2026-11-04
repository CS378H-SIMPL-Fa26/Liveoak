(** The desugared tree: the typed tree with its sugar spelled out, and what
    every later stage reads — the interpreter, the wasm emitter and LOIR
    lowering. Each construct it no longer has is one those stages would
    otherwise special-case:

    - string operators and comparisons, casts and [instanceof] are runtime
      primitives ([Prim]), so [binop] and [unop] are exactly the machine
      operators;
    - [&] and [|], which short-circuit, are conditionals ([Cond]);
    - an upcast, the identity on values, is gone;
    - a call on a pre-bound object ([in], [out], [err]) is [Direct], since the
      object's class is exact.

    Variables, fields and call targets are the typed tree's own. *)

open Liveoak_support
open Liveoak_frontend
module Var = Liveoak_sema.Typed_ast.Var
module Field = Liveoak_sema.Typed_ast.Field
module Binding = Liveoak_sema.Typed_ast.Binding
module Target = Liveoak_sema.Typed_ast.Target
module Method_ref = Liveoak_sema.Typed_ast.Method_ref
module Constructor_ref = Liveoak_sema.Typed_ast.Constructor_ref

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
    | Req
        (** reference equality -> bool; the operands are related classes, or
            either is null *)

  type unop = Ineg  (** int -> int *) | Not  (** bool -> bool *)

  (** Operations the runtime implements. *)
  type prim =
    | String_concat  (** String, String -> String *)
    | String_repeat  (** String, int -> String; aborts on a negative count *)
    | String_compare
        (** String, String -> int: negative, zero or positive as the first
            orders before, equal to or after the second *)
    | String_reverse  (** String -> String *)
    | Cast_check of string
        (** reference -> the named class: the operand, if it is null or its
            runtime class is the named class or a descendant; aborts otherwise
        *)
    | Instance_of of string
        (** reference -> bool: whether the operand is non-null and its runtime
            class is the named class or a descendant *)

  (** As in the typed tree, expressions always produce a value. *)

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
    | Prim of prim * t list  (** Operands evaluate left to right. *)
    | Resume of t * t option
        (** [g.next()] ([None]) or [g.send(a)] ([Some a]), as in the typed tree.
        *)
    | Is_done of t  (** [g.done()], as in the typed tree. *)

  and call = {
    receiver : t;
    target : Method_ref.t;
    actuals : t list;
    dispatch : dispatch;
  }
  (** Evaluate receiver first, then actuals left-to-right; a virtual call still
      checks for a null receiver at runtime. *)

  (** [Virtual]: the receiver's runtime class selects the implementation, which
      may override the target. [Direct]: the implementation is exactly the
      target's, on a receiver known not to be null — [this] for a [super.m(...)]
      call, or a pre-bound object. *)
  and dispatch = Liveoak_sema.Typed_ast.Expr.dispatch = Virtual | Direct

  val string_of_binop : binop -> string
  val string_of_unop : unop -> string
  val string_of_prim : prim -> string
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
  type intrinsic = Liveoak_sema.Typed_ast.Method.intrinsic =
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
        (** Non-void source methods return on every path. Void source methods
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
  (** A this(...) or super(...) call, run on the current object. *)

  type t = {
    target : Constructor_ref.t;
    formals : Var.t list;  (** Frame slots starting at zero. *)
    locals : Var.t list;  (** Hoisted locals, in slots after the formals. *)
    delegate : delegation option;
        (** Runs before the remaining body on the same [this] instance. *)
    body : Stmt.t list;  (** Contains no returns. *)
    loc : Loc.t;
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
val unsupported_generator : loc:Loc.t -> 'a

val require_no_generators : t -> unit
(** Reject generator declarations until compiled generator lowering is
    available. *)
