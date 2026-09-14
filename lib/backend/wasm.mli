(** The parts a relocatable WebAssembly object is assembled from — declarations,
    functions, data — printed in the syntax LLVM's wasm32 assembler reads, which
    [clang --target=wasm32-unknown-unknown -c] encodes as the object [wasm-ld]
    links. A function's body is the assembly text itself, one instruction per
    line; only the brackets of structured control have combinators, so they
    cannot be left unbalanced. *)

module Signature : sig
  (** A function type. Every LO value is an [i32], so a signature is two counts:
      the parameters and the results (0 or 1). *)

  type t = { params : int; results : int }

  val to_string : t -> string
  (** ["(i32, i32) -> (i32)"] *)
end

module Body : sig
  (** Instructions, one per line, as the assembler reads them. *)

  type t = string list

  val lines : string -> t
  (** A body written as one multi-line string; blank lines are dropped. *)

  val block : ?result:bool -> t -> t
  (** [block … end_block], yielding an [i32] if [result]. A [br] to it from
      depth [d] leaves it. *)

  val loop : t -> t
  (** [loop … end_loop]. A [br] to it repeats it. *)

  val if_ : ?result:bool -> t -> t -> t
  (** [if … else … end_if] on the [i32] on the stack; the [else] is omitted when
      its arm is empty. *)
end

module Func : sig
  (** A defined function: its symbol, type, extra [i32] locals, and body. *)

  type t = {
    symbol : string;
    signature : Signature.t;
    locals : int;  (** wasm locals after the parameters *)
    body : Body.t;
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
  (** One relocatable object. *)

  type t = {
    declarations : Decl.t list;
    functions : Func.t list;
    data : Data.t list;
  }

  val to_string : t -> string
  (** Declarations, then functions, then data, in the order given. *)
end
