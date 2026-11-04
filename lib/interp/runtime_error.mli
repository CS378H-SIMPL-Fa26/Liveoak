type t = { message : string; exit_code : int }

val negative_string_repeat : int32 -> t
val out_of_memory : t
val null_receiver : string -> t
val cast_failure : runtime_class:string -> target_class:string -> t
val read_int_eof : t
val read_int_malformed : t
val read_bool_invalid : t
val generator_exhausted : t
val generator_running : t
val generator_fresh_send : t
