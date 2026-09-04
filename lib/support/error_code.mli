type t =
  | E_PARSE_PHASE_OTHER (* parse-phase sentinel: any lex/parse failure below *)
  | E_INVALID_UNICODE_ESCAPE (* \u{...} not a Unicode scalar value *)
  | E_RESERVED_KEYWORD_AS_IDENTIFIER
  | E_BREAK_OUTSIDE_LOOP
  | E_DUPLICATE_METHOD
  | E_LOCAL_SHADOWS_FORMAL
  | E_DUPLICATE_LOCAL (* same local declared twice in one flat body scope *)
  | E_WELL_FORMEDNESS_OTHER (* well-formedness sentinel *)
  | E_UNKNOWN_VARIABLE (* bare identifier bound to no formal or local *)
  | E_UNKNOWN_METHOD
  | E_NAME_RESOLUTION_OTHER (* name-resolution sentinel *)
  | E_TYPE_MISMATCH
  | E_WRONG_ARGUMENT_COUNT
  | E_TYPE_CHECKING_OTHER (* type-checking sentinel *)
