type object_ = { class_name : string; fields : t array }
and output = Stdout | Stderr

and t =
  | Int of int32
  | Bool of bool
  | String of string
  | Object of object_
  | Null
  | Input
  | Output of output

val default_int : t
val default_bool : t
val default_string : t
val expect_object : t -> (object_, string) result
val expect_int : t -> (int32, string) result
val expect_bool : t -> (bool, string) result
val expect_string : t -> (string, string) result
