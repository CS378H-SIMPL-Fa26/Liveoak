type t = { message : string; exit_code : int }

val negative_string_repeat : int32 -> t
val out_of_memory : t
val null_receiver : string -> t
val read_int_eof : t
val read_int_malformed : t
val read_bool_eof : t
val read_bool_invalid : t
val read_string_eof : t
