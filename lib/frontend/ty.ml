type t = Int | Bool | String | Class of string | Null | Void

let equal (a : t) (b : t) = a = b

let to_string = function
  | Int -> "int"
  | Bool -> "bool"
  | String -> "String"
  | Class name -> name
  | Null -> "null"
  | Void -> "void"
