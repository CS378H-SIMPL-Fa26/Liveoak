(** LOIR: the three-address code of the course's IR appendix (L07), over basic
    blocks. A block ends in exactly one terminator, so the control-flow graph is
    explicit. Variables — formals, locals, [this] — are operands assigned by
    [x = a]; temporaries are fresh and assigned once, except a join temporary,
    assigned on each path into a join ([Phi] is the SSA form of that, which the
    graded lowering does not produce).

    A module is self-contained: its classes state their parent, effective fields
    and vtable, and every offset in a [load] or [store] is symbolic over them,
    so nothing in the IR is a byte count. The back end lays out objects,
    descriptors and vtables from the classes with its own ABI. *)

(** LO's three value types and [void] for a call without a result; every
    reference is [TPtr]. *)
type ty = TInt | TBool | TPtr | TVoid

(** {1 Names} *)

type temp = string  (** [t0], [t1], ...: fresh, assigned once *)
type var = string  (** a formal, a local, or [this] *)
type label = string  (** a block, local to its function: [.L3] *)
type symbol = string  (** a function or a symbolic constant, global: [Cat.purr] *)
type class_name = string
type field_name = string
type method_name = string

(** {1 Operands} *)

type operand =
  | Temp of temp
  | Var of var
  | Global of symbol  (** [@sym]: a symbolic constant the back end defines *)
  | Str of string  (** [@"..."]: a pooled string literal *)
  | Int of int32
  | Bool of bool
  | Null
  | Offset of offset  (** a compile-time constant the back end resolves *)

(** The displacement of a [load] or [store]: from an object, its descriptor (at
    0) or a field; from a descriptor, its vtable; from a vtable, a slot. *)
and offset =
  | Descriptor
  | Field of class_name * field_name  (** [field(C.f)] *)
  | Vtable  (** [vtable] *)
  | Slot of class_name * method_name  (** [vtable_slot(C.m)], at [C]'s static type *)

(** {1 Instructions} *)

(** The typed tree's operators, each naming its operand types; only [&] and [|]
    are missing, being control flow. [Idiv] and [Imod] are LO's total operators:
    [x / 0 = -1], [x % 0 = x], [INT_MIN / -1 = INT_MIN], [INT_MIN % -1 = 0]; the
    selector guards them. The string operators are the back end's to implement,
    by runtime calls. *)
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
  | Req  (** ptr, ptr -> bool *)

type unop =
  | Ineg  (** int -> int *)
  | Srev  (** String -> String *)
  | Not  (** bool -> bool *)

type instr =
  | Binary of { dest : temp; op : binop; lhs : operand; rhs : operand }
      (** [t = a + b] *)
  | Unary of { dest : temp; op : unop; operand : operand }  (** [t = -a] *)
  | Copy of { dest : var; src : operand }  (** [x = a] *)
  | Load of { dest : temp; base : operand; offset : offset }
      (** [t = load [a + k]] *)
  | Store of { base : operand; offset : offset; value : operand }
      (** [store [a + k], v]: a scalar, or a store the collector need not see. A
          pointer store into an object is [call lo_gc_write_barrier] *)
  | Call of { dest : temp option; callee : symbol; args : operand list }
      (** [t = call f, a1, ...]; a void callee takes no destination. A callee
          the module does not define is a runtime entry point *)
  | Call_indirect of { dest : temp option; callee : operand; args : operand list }  (** [t = call_indirect a, a1, ...]: [a] from a vtable slot *)
  | Nullcheck of { ptr : operand; method_name : method_name }
      (** [nullcheck a, "m"]: continues if [a] is not null, else aborts *)
  | Phi of { dest : temp; incoming : (operand * label) list }

type terminator =
  | Br of label  (** [br .L] *)
  | Cbr of { cond : operand; if_true : label; if_false : label }
      (** [cbr t, .L1, .L2] *)
  | Ret of operand option  (** [ret a] *)
  | Unreachable  (** no path reaches here *)

type block = {
  label : label;
  hint : string;
  instrs : instr list;
  terminator : terminator;
}
(** [hint] is the label's comment: [.L3:   ; then] *)

(** {1 The module} *)

type class_ = {
  name : class_name;
  parent : class_name option;
  fields : (field_name * ty) list;  (** effective: the parent's, then its own *)
}
(** The type of an object. Its methods are the module's functions named
    [name.m]. *)

type func = {
  name : symbol;
      (** [C.m] for method [m] of class [C], [C.ctor.n] for its constructor of
          arity [n]; the entry point is [lo.start] *)
  params : (var * ty) list;
  locals : (var * ty) list;
  ret : ty;
  blocks : block list;  (** the first is the entry *)
}

type t = { classes : class_ list; functions : func list }

(** {1 Printing} *)

val string_of_operand : operand -> string
val string_of_instr : instr -> string
val string_of_terminator : terminator -> string
val pp_func : Format.formatter -> func -> unit
val pp : Format.formatter -> t -> unit
val to_string : t -> string
