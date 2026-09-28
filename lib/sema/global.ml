open Liveoak_frontend

type t = In | Out | Err

let name = function In -> "in" | Out -> "out" | Err -> "err"
let ty = function In -> Ty.Class "Input" | Out | Err -> Ty.Class "Output"

let find = function
  | "in" -> Some In
  | "out" -> Some Out
  | "err" -> Some Err
  | _ -> None
