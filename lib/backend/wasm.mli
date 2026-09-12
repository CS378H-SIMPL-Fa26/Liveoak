(** The model of what the back end emits, knowing nothing of LO: a typed tree
    that prints itself in LLVM's wasm32 assembly syntax, which
    [clang --target=wasm32-unknown-unknown -c] encodes as a relocatable object.
*)

module Signature : sig
  (** A function type. Every LO value is an [i32], so a signature is two counts:
      the parameters and the results (0 or 1). *)

  type t = { params : int; results : int }

  val to_string : t -> string
  (** ["(i32, i32) -> (i32)"] *)
end

module Instr : sig
  (** The instruction subset the back end emits, entirely [i32]. Structured
      control carries its body, so a function body is one nested list and a
      branch names how many enclosing blocks it leaves. *)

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
end

module Func : sig
  (** A defined function: its symbol, type, extra [i32] locals, and body. *)

  type t = {
    symbol : string;
    signature : Signature.t;
    locals : int;  (** wasm locals after the parameters *)
    body : Instr.t list;
  }

  val to_string : t -> string
  (** The function's own text section, ending in [end_function]. *)
end

module Data : sig
  (** A sized, 4-byte-aligned data object in linear memory. *)

  type section = Rodata | Data

  type datum =
    | Int32 of int
    | Address of string
        (** a data symbol's address, or a function's table index *)
    | Byte of int
    | Bytes of string  (** raw bytes, one [.int8] each *)
    | Ascii of string  (** printable text, as [.ascii] *)

  type t = { symbol : string; section : section; contents : datum list }

  val size : t -> int
  val to_string : t -> string
end

module Decl : sig
  (** What an object declares without defining: the types of the functions it
      calls, its imports from the host, and the linker's globals. *)

  type t =
    | Functype of string * Signature.t
    | Import of {
        symbol : string;
        module_ : string;
        name : string;
        signature : Signature.t;
      }
    | Global of string  (** a mutable [i32] the linker provides *)

  val to_lines : t -> string list
end

module Assembly : sig
  (** One relocatable object, as LLVM's wasm32 assembler reads it. *)

  type t = {
    declarations : Decl.t list;
    functions : Func.t list;
    data : Data.t list;
  }

  val to_string : t -> string
  (** Declarations, then functions, then data, in the order given. *)
end
