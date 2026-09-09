type t = Int of int32 | Bool of bool | String of string

let default_int = Int 0l
let default_bool = Bool false
let default_string = String ""

let expect_int = function
  | Int n -> Ok n
  | Bool _ | String _ -> Error "expected an int value"

let expect_bool = function
  | Bool b -> Ok b
  | Int _ | String _ -> Error "expected a bool value"

let expect_string = function
  | String s -> Ok s
  | Int _ | Bool _ -> Error "expected a String value"
