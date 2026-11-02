type t =
  | Int
  | Bool
  | String
  | Class of string
  | Null
  | Void
  | Gen of { input : t option; output : t }

let equal (a : t) (b : t) = a = b

let rec to_string = function
  | Int -> "int"
  | Bool -> "bool"
  | String -> "String"
  | Class name -> name
  | Null -> "null"
  | Void -> "void"
  | Gen { input = None; output } -> "gen " ^ to_string output
  | Gen { input = Some input; output } ->
      Printf.sprintf "gen (%s) %s" (to_string input) (to_string output)
