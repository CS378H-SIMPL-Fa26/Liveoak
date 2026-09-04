type t = { code : Error_code.t; loc : Loc.t option; msg : string }

exception Error of t

let errorf :
    code:Error_code.t ->
    ?loc:Loc.t ->
    ('a, Format.formatter, unit, 'b) format4 ->
    'a =
 fun ~code ?loc fmt ->
  Format.kasprintf (fun msg -> raise (Error { code; loc; msg })) fmt

let code ({ code; _ } : t) : Error_code.t = code

let code_name : Error_code.t -> string = function
  | E_PARSE_PHASE_OTHER -> "E_PARSE_PHASE_OTHER"
  | E_INVALID_UNICODE_ESCAPE -> "E_INVALID_UNICODE_ESCAPE"
  | E_RESERVED_KEYWORD_AS_IDENTIFIER -> "E_RESERVED_KEYWORD_AS_IDENTIFIER"
  | E_BREAK_OUTSIDE_LOOP -> "E_BREAK_OUTSIDE_LOOP"
  | E_DUPLICATE_METHOD -> "E_DUPLICATE_METHOD"
  | E_LOCAL_SHADOWS_FORMAL -> "E_LOCAL_SHADOWS_FORMAL"
  | E_DUPLICATE_LOCAL -> "E_DUPLICATE_LOCAL"
  | E_WELL_FORMEDNESS_OTHER -> "E_WELL_FORMEDNESS_OTHER"
  | E_UNKNOWN_VARIABLE -> "E_UNKNOWN_VARIABLE"
  | E_UNKNOWN_METHOD -> "E_UNKNOWN_METHOD"
  | E_NAME_RESOLUTION_OTHER -> "E_NAME_RESOLUTION_OTHER"
  | E_TYPE_MISMATCH -> "E_TYPE_MISMATCH"
  | E_WRONG_ARGUMENT_COUNT -> "E_WRONG_ARGUMENT_COUNT"
  | E_TYPE_CHECKING_OTHER -> "E_TYPE_CHECKING_OTHER"

let pp ~(file : string) (ppf : Format.formatter) ({ code; loc; msg } : t) : unit
    =
  let code = code_name code in
  match loc with
  | Some l -> Format.fprintf ppf "%s:%a: error[%s]: %s" file Loc.pp l code msg
  | None -> Format.fprintf ppf "%s: error[%s]: %s" file code msg

let protect (f : unit -> 'a) : ('a, t) result =
  match f () with v -> Ok v | exception Error d -> Result.Error d
