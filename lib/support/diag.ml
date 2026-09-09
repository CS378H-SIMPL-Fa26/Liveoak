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
  | E_MALFORMED_CLASS_DECL -> "E_MALFORMED_CLASS_DECL"
  | E_MALFORMED_CONSTRUCTOR -> "E_MALFORMED_CONSTRUCTOR"
  | E_DELEGATION_NOT_FIRST_STATEMENT -> "E_DELEGATION_NOT_FIRST_STATEMENT"
  | E_BREAK_OUTSIDE_LOOP -> "E_BREAK_OUTSIDE_LOOP"
  | E_DUPLICATE_METHOD -> "E_DUPLICATE_METHOD"
  | E_LOCAL_SHADOWS_FORMAL -> "E_LOCAL_SHADOWS_FORMAL"
  | E_DUPLICATE_LOCAL -> "E_DUPLICATE_LOCAL"
  | E_RETURN_MISSING -> "E_RETURN_MISSING"
  | E_WELL_FORMEDNESS_OTHER -> "E_WELL_FORMEDNESS_OTHER"
  | E_UNKNOWN_VARIABLE -> "E_UNKNOWN_VARIABLE"
  | E_UNKNOWN_METHOD -> "E_UNKNOWN_METHOD"
  | E_NAME_RESOLUTION_OTHER -> "E_NAME_RESOLUTION_OTHER"
  | E_TYPE_MISMATCH -> "E_TYPE_MISMATCH"
  | E_ASSIGN_TYPE_MISMATCH -> "E_ASSIGN_TYPE_MISMATCH"
  | E_RETURN_TYPE_MISMATCH -> "E_RETURN_TYPE_MISMATCH"
  | E_ACTUAL_TYPE_MISMATCH -> "E_ACTUAL_TYPE_MISMATCH"
  | E_BINOP_TYPE_MISMATCH -> "E_BINOP_TYPE_MISMATCH"
  | E_UNOP_TYPE_MISMATCH -> "E_UNOP_TYPE_MISMATCH"
  | E_CONDITIONAL_TYPE_MISMATCH -> "E_CONDITIONAL_TYPE_MISMATCH"
  | E_ARITY_MISMATCH -> "E_ARITY_MISMATCH"
  | E_RECEIVER_NOT_CLASS_TYPE -> "E_RECEIVER_NOT_CLASS_TYPE"
  | E_NULL_LITERAL_RECEIVER -> "E_NULL_LITERAL_RECEIVER"
  | E_NONVOID_CALL_AS_STATEMENT -> "E_NONVOID_CALL_AS_STATEMENT"
  | E_VOID_CALL_IN_EXPRESSION -> "E_VOID_CALL_IN_EXPRESSION"
  | E_TYPE_CHECK_OTHER -> "E_TYPE_CHECK_OTHER"
  | E_NO_MAIN_METHOD -> "E_NO_MAIN_METHOD"
  | E_MAIN_METHOD_SIGNATURE -> "E_MAIN_METHOD_SIGNATURE"
  | E_ENTRY_POINT_OTHER -> "E_ENTRY_POINT_OTHER"

let pp ~(file : string) (ppf : Format.formatter) ({ code; loc; msg } : t) : unit
    =
  let code = code_name code in
  match loc with
  | Some l -> Format.fprintf ppf "%s:%a: error[%s]: %s" file Loc.pp l code msg
  | None -> Format.fprintf ppf "%s: error[%s]: %s" file code msg

let protect (f : unit -> 'a) : ('a, t) result =
  match f () with v -> Ok v | exception Error d -> Result.Error d
