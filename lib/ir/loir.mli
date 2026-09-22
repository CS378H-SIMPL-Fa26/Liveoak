(** Non-SSA three-address IR with explicit basic blocks and terminators.

    Classes record inherited fields and vtable entries. Load and store offsets
    are symbolic; the backend determines their byte offsets. *)

(** Integers, booleans, references, and calls without a result. *)
type ty = TInt | TBool | TPtr | TVoid

(** {1 Names} *)

type temp = string
(** A generated temporary, such as [t0]. A temporary may be assigned in
    different predecessor blocks before control flow joins. *)

type var = string
(** a formal, a local, or [this] *)

type label = string
(** a block, local to its function: [.L3] *)

type symbol = string
(** The symbolic name of a lowered function, runtime entry point, or global
    constant. The backend determines its final target spelling. *)

type class_name = string
type field_name = string
type method_name = string

(** {1 Operands} *)

(** Symbolic offsets for object, descriptor, and vtable access. *)
type offset =
  | Descriptor
  | Field of class_name * field_name  (** [field(C.f)] *)
  | Vtable  (** [vtable] *)
  | Slot of class_name * method_name
      (** [vtable_slot(C.m)], at [C]'s static type *)

type operand =
  | Temp of temp
  | Var of var
  | Global of symbol  (** [@sym]: a symbolic constant the back end defines *)
  | Str of string  (** [@"..."]: a pooled string literal *)
  | Offset of offset  (** A compile-time constant resolved by the backend. *)
  | Int of int32
  | Bool of bool
  | Null

(** A copy can assign either a temporary or a source variable. *)
type dest = Temp_dest of temp | Var_dest of var

(** {1 Instructions} *)

(** Primitive operators implemented directly by the backend. Short-circuit
    boolean operations use control flow, while string operations lower to
    runtime calls. Integer division and remainder follow LO semantics, including
    division by zero and signed overflow. *)
type binop =
  | Iadd
  | Isub
  | Imul
  | Idiv
  | Imod  (** int, int -> int *)
  | Ilt
  | Igt
  | Ieq  (** int, int -> bool *)
  | Req  (** ptr, ptr -> bool *)

type unop = Ineg  (** int -> int *) | Not  (** bool -> bool *)

type instr =
  | Binary of { dest : temp; op : binop; lhs : operand; rhs : operand }
      (** [t = a + b] *)
  | Unary of { dest : temp; op : unop; operand : operand }  (** [t = -a] *)
  | Copy of { dest : dest; src : operand }  (** [x = a] *)
  | Load of { dest : temp; base : operand; offset : offset }
      (** [t = load [a + k]] *)
  | Store of { base : operand; offset : offset; value : operand }
      (** [store [a + k], v] *)
  | Call of { dest : temp option; callee : symbol; args : operand list }
      (** [t = call f, a1, ...]; a void callee takes no destination. A callee
          the module does not define is a runtime entry point *)
  | Call_indirect of {
      dest : temp option;
      callee : operand;
      args : operand list;
    }  (** [t = call_indirect a, a1, ...]: [a] from a vtable slot *)
  | Nullcheck of { ptr : operand; method_name : method_name }
      (** [nullcheck a, "m"]: continues if [a] is not null, else aborts *)

type terminator =
  | Br of label  (** [br .L] *)
  | Cbr of { cond : operand; if_true : label; if_false : label }
      (** [cbr t, .L1, .L2] *)
  | Ret of operand option  (** [ret a] *)
  | Abort of { callee : symbol; args : operand list }
      (** [abort f, a1, ...]: call a non-returning runtime function. *)

type block = {
  label : label;
  hint : string option;
  instrs : instr list;
  terminator : terminator;
}
(** A nonempty [hint] is printed as a comment after the block label. *)

(** {1 The module} *)

module Method_ref : sig
  type t = { owner : class_name; name : method_name }
  (** A method implementation before the backend chooses its symbol spelling. *)
end

module Field : sig
  type t = { owner : class_name; name : field_name; ty : ty }
  (** A field and the class that originally declared it. *)
end

type class_ = {
  name : class_name;
  parent : class_name option;
  fields : Field.t list;  (** Inherited fields, then own fields. *)
  vtable : Method_ref.t list;  (** Implementations in slot order. *)
}
(** Object metadata, including inherited fields and effective dispatch targets.
*)

type func = {
  name : symbol;
      (** [C.m] for method [m] of class [C], [C.ctor.n] for its constructor of
          arity [n]; the entry point is [lo.start] *)
  params : (var * ty) list;
  locals : (var * ty) list;
  temps : (temp * ty) list;
      (** Temporary types, including which values are GC-visible pointers. *)
  ret : ty;
  blocks : block list;  (** the first is the entry *)
}

type t = {
  classes : class_ list;
  literals : string list;
      (** Deduplicated raw UTF-8 bytes needed by [Str] operands and runtime
          diagnostics. The backend emits them as target-specific constants. *)
  functions : func list;
}

val lower : Liveoak_sema.Typed_ast.t -> Layout.t -> t
(** Create LOIR class metadata and the literal pool from a checked program and
    its layout. Function lowering is not implemented yet, so [functions] is
    empty. *)
