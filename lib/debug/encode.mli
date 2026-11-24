(** Writes a unit's entries as assembler directives, in ELF sections. The
    assembler resolves the labels and builds the line table from the code's
    [.loc] directives. *)

type address_size = Addr32 | Addr64

val address_bytes : address_size -> int

type abbreviation = {
  code : int;
  tag : Dw.Tag.t;
  children : bool;
  attributes : (Dw.At.t * Dw.Form.t) list;
}

val abbreviations : Die.t -> abbreviation list
(** One per distinct shape of entry, numbered from 1 in the order the tree first
    shows each. *)

val line_table : string
(** A label at the start of the unit's line table. *)

val line_table_start : Buffer.t -> unit
val unit : Buffer.t -> address_size:address_size -> Die.t -> unit
