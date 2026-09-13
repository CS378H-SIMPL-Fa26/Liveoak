open Core

type t =
  | Pass
  | Fail of string
  | Error of string
  | Timeout of string
  | Skipped of string
[@@deriving sexp]

let reason = function
  | Pass -> ""
  | Fail m | Error m | Timeout m | Skipped m -> m

let is_pass = function Pass -> true | _ -> false
let is_fail = function Fail _ | Timeout _ -> true | _ -> false
let is_error = function Error _ -> true | _ -> false
let is_bad = function Pass | Skipped _ -> false | _ -> true

let glyph = function
  | Pass -> "✔"
  | Fail _ -> "✘"
  | Error _ -> "!"
  | Timeout _ -> "⏱"
  | Skipped _ -> "–"
