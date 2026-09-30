(** Textual rendering of LOIR for diagnostics and tests. *)

val string_of_operand : Loir.Operand.t -> string
val string_of_instr : Loir.Instr.t -> string
val string_of_terminator : Loir.Terminator.t -> string
val pp_func : Format.formatter -> Loir.Func.t -> unit
val pp : Format.formatter -> Loir.t -> unit
val to_string : Loir.t -> string
