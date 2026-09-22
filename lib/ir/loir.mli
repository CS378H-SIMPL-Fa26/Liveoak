(** Three-address IR with explicit basic blocks and terminators.

    Classes record inherited fields and vtable entries. Load and store offsets
    are symbolic; the backend determines their byte offsets. *)

(** Integers, booleans, references, and calls without a result. *)
type ty = TInt | TBool | TPtr | TVoid

(** {1 Names} *)

type temp = string
(** A generated temporary, such as [t0]. *)

type var = string
(** a formal, a local, or [this] *)

type label = string
(** a block, local to its function: [.L3] *)

type symbol = string
(** a function or a symbolic constant, global: [Cat.purr] *)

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

(** A copy can assign either a temporary or a source variable. *)
type dest = Temp_dest of temp | Var_dest of var

(** Symbolic offsets for object, descriptor, and vtable access. *)
type offset =
  | Descriptor
  | Field of class_name * field_name  (** [field(C.f)] *)
  | Vtable  (** [vtable] *)
  | Slot of class_name * method_name
      (** [vtable_slot(C.m)], at [C]'s static type *)

(** {1 Instructions} *)

(** Type-specific operators. Short-circuit boolean operations use control flow.
    Integer division and remainder follow LO semantics, including division by
    zero and signed overflow. *)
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
  | Phi of { dest : temp; incoming : (operand * label) list }

type terminator =
  | Br of label  (** [br .L] *)
  | Cbr of { cond : operand; if_true : label; if_false : label }
      (** [cbr t, .L1, .L2] *)
  | Ret of operand option  (** [ret a] *)
  | Unreachable  (** Execution must not reach this terminator. *)

type block = {
  label : label;
  hint : string option;
  instrs : instr list;
  terminator : terminator;
}
(** A nonempty [hint] is printed as a comment after the block label. *)

(** {1 The module} *)

type class_ = {
  name : class_name;
  parent : class_name option;
  fields : (field_name * ty) list;  (** Inherited fields, then own fields. *)
  vtable : (method_name * symbol) list;
      (** Method names and implementing function symbols, in slot order. *)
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

type t = { classes : class_ list; functions : func list }

(** {1 Printing} *)

val string_of_operand : operand -> string
val string_of_instr : instr -> string
val string_of_terminator : terminator -> string
val pp_func : Format.formatter -> func -> unit
val pp : Format.formatter -> t -> unit
val to_string : t -> string
