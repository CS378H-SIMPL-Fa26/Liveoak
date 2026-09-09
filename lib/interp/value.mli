type t = Int of int32 | Bool of bool | String of string

val default_int : t
val default_bool : t
val default_string : t
val expect_int : t -> (int32, string) result
val expect_bool : t -> (bool, string) result
val expect_string : t -> (string, string) result
