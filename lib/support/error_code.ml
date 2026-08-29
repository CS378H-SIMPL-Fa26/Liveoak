type t =
  | E_PARSE_PHASE_OTHER (* parse-phase sentinel: any lex/parse failure below *)
  | E_INVALID_UNICODE_ESCAPE (* \u{...} not a Unicode scalar value *)
  | E_RESERVED_KEYWORD_AS_IDENTIFIER
  | E_WELL_FORMEDNESS_OTHER (* well-formedness sentinel *)

let to_string : t -> string = function
  | E_PARSE_PHASE_OTHER -> "E_PARSE_PHASE_OTHER"
  | E_INVALID_UNICODE_ESCAPE -> "E_INVALID_UNICODE_ESCAPE"
  | E_RESERVED_KEYWORD_AS_IDENTIFIER -> "E_RESERVED_KEYWORD_AS_IDENTIFIER"
  | E_WELL_FORMEDNESS_OTHER -> "E_WELL_FORMEDNESS_OTHER"
