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
