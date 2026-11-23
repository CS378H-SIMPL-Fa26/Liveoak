(** DWARF 5 debug entries in GNU assembler syntax. The target supplies the
    native address width and object layout, while unit offsets use DWARF32. *)

type address_size = Addr32 | Addr64

type target = {
  address_size : address_size;
  instance_size : int -> int;
  field_offset : int -> int;
}

type location =
  | Frame_offset of int  (** Offset relative to the canonical frame address. *)

type function_layout = {
  linkage : Liveoak_ir.Loir.symbol;
  until : string;
  live_ranges : Die.address_range list;
  locate : Liveoak_ir.Loir.var -> location option;
}
(** Native fixups for one emitted LOIR procedure. *)

val body_label : int -> string
val frame_end_label : int -> string
val stubs_label : int -> string
val end_label : int -> string
val begin_line_table : Buffer.t -> unit
val source_file : Buffer.t -> directory:string -> string -> unit

type line_kind = Declaration | Statement | Prologue_end

val source_line : Buffer.t -> line_kind -> int -> unit

type template

val prepare :
  file:string -> directory:string -> Liveoak_ir.Loir.Debug.t -> template
(** Build the source DIEs and symbolic fixups before native emission. *)

val resolve : target:target -> function_layout list -> template -> Die.t
(** Fill target and layout fixups. Omit functions and variables without a
    matching native layout. Address and type references stay symbolic. *)

val emit_unit : Buffer.t -> address_size -> Die.t -> unit
(** Derive the abbreviation table from DIE shapes and emit both sections. *)
