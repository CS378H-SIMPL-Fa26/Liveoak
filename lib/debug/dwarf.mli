(** DWARF 5 debug entries in GNU assembler syntax. The target supplies the
    native address width and object layout, while unit offsets use DWARF32. *)

type address_size = Addr32 | Addr64

type target = {
  address_size : address_size;
  instance_size : int -> int;
  field_offset : int -> int;
}

type function_info = {
  procedure : Liveoak_ir.Loir.Debug.procedure;
  ordinal : int;
  locations : (Liveoak_ir.Loir.Debug.variable * int) list;
      (** Offsets relative to the canonical frame address. *)
}

val end_label : int -> string
val begin_line_table : Buffer.t -> unit
val source_file : Buffer.t -> directory:string -> string -> unit

type line_kind = Declaration | Statement | Prologue_end

val source_line : Buffer.t -> line_kind -> int -> unit

val emit :
  Buffer.t ->
  target:target ->
  file:string ->
  directory:string ->
  Liveoak_ir.Loir.Debug.t ->
  function_info list ->
  unit
