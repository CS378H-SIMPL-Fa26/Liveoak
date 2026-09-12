(** The instruction subset the back end emits, entirely [i32]. Structured
    control carries its body, so a function body is one nested list and a branch
    names how many enclosing blocks it leaves. *)

type result = Unit | I32  (** what a block or if leaves on the stack *)

type t =
  | Const of int32
  | Address of string  (** [i32.const] of a data symbol: its address *)
  | Add
  | Sub
  | Mul
  | Div_s
  | Rem_s
  | Div_u
  | Rem_u
  | And
  | Or
  | Eqz
  | Eq
  | Lt_s
  | Gt_s
  | Load of int  (** [i32.load] at an offset from the address on the stack *)
  | Store of int
  | Store8 of int
  | Local_get of int
  | Local_set of int
  | Local_tee of int
  | Global_get of string
  | Global_set of string
  | Call of string
  | Call_indirect of Signature.t
      (** through the module's function table, index on the stack *)
  | Block of result * t list
  | Loop of t list
  | If of result * t list * t list
  | Br of int
  | Br_if of int
  | Unreachable

val int : int -> t
(** [Const] of a small integer. *)

val to_lines : t list -> string list
(** LLVM assembly, one instruction per line, block structure by keyword. *)
