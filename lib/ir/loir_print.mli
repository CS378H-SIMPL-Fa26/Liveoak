(** Textual rendering of LOIR for diagnostics and tests. *)

val string_of_operand : Loir.operand -> string
val string_of_instr : Loir.instr -> string
val string_of_terminator : Loir.terminator -> string
val pp_func : Format.formatter -> Loir.func -> unit
val pp : Format.formatter -> Loir.t -> unit
val to_string : Loir.t -> string
