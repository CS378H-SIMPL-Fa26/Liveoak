type t =
  | E_PARSE_PHASE_OTHER (* parse-phase sentinel: any lex/parse failure below *)
  | E_INVALID_UNICODE_ESCAPE (* \u{...} not a Unicode scalar value *)
  | E_RESERVED_KEYWORD_AS_IDENTIFIER
  | E_MALFORMED_CLASS_DECL (* class sections missing, misordered, or empty [] *)
  | E_MALFORMED_CONSTRUCTOR (* constructor not named after its class *)
  | E_DELEGATION_NOT_FIRST_STATEMENT (* delegation not the constructor prefix *)
  | E_DELEGATION_BOTH_SUPER_AND_THIS
  | E_DUPLICATE_CLASS_NAME
  | E_DUPLICATE_FIELD
  | E_DUPLICATE_CONSTRUCTOR_ARITY
  | E_FIELD_TYPED_VOID
  | E_FORMAL_TYPED_VOID
  | E_RETURN_IN_VOID_METHOD
  | E_RETURN_IN_CONSTRUCTOR
  | E_BREAK_OUTSIDE_LOOP
  | E_DUPLICATE_METHOD
  | E_LOCAL_SHADOWS_FORMAL
  | E_DUPLICATE_LOCAL (* same local declared twice in one flat body scope *)
  | E_RETURN_MISSING (* some control path reaches the end of a body *)
  | E_GEN_OF_VOID
  | E_YIELD_OUTSIDE_GENERATOR
  | E_RECEIVE_WITHOUT_INPUT (* x = yield e; in a plain gen T *)
  | E_RETURN_IN_GENERATOR
  | E_WELL_FORMEDNESS_OTHER (* well-formedness sentinel *)
  | E_UNKNOWN_VARIABLE (* bare identifier bound to no formal or local *)
  | E_UNKNOWN_METHOD
  | E_UNKNOWN_CLASS
  | E_RESERVED_CLASS_NAME
  | E_RESERVED_VARIABLE_NAME
  | E_THIS_OUTSIDE_INSTANCE
  | E_DELEGATION_ARITY_MISMATCH
  | E_DELEGATION_CYCLE
  | E_NAME_RESOLUTION_OTHER (* name-resolution sentinel *)
  | E_TYPE_MISMATCH
  | E_ASSIGN_TYPE_MISMATCH
  | E_RETURN_TYPE_MISMATCH
  | E_ACTUAL_TYPE_MISMATCH
  | E_BINOP_TYPE_MISMATCH
  | E_UNOP_TYPE_MISMATCH
  | E_CONDITIONAL_TYPE_MISMATCH
  | E_ARITY_MISMATCH
  | E_RECEIVER_NOT_CLASS_TYPE
  | E_NULL_LITERAL_RECEIVER
  | E_NONVOID_CALL_AS_STATEMENT
  | E_VOID_CALL_IN_EXPRESSION
  | E_YIELD_TYPE_MISMATCH
  | E_TYPE_CHECK_OTHER (* type-checking sentinel *)
  | E_INHERITANCE_CYCLE
  | E_FIELD_SHADOWING (* a field name reused anywhere below its declaration *)
  | E_OVERRIDE_SIGNATURE_MISMATCH (* overrides are invariant *)
  | E_MISSING_CONSTRUCTOR_IN_INHERITING_CLASS
  | E_SUPER_IN_ROOT_CLASS (* super(...) delegation without a parent *)
  | E_SUPER_METHOD_IN_ROOT_CLASS (* super.m(...) without a parent *)
  | E_SUPER_METHOD_UNRESOLVED (* no ancestor declares the method *)
  | E_INHERITANCE_CHECK_OTHER (* inheritance-check sentinel *)
  | E_CAST_TARGET_NOT_CLASS
  | E_CAST_SOURCE_NOT_CLASS
  | E_CAST_UNRELATED_TYPES (* neither side is a subtype of the other *)
  | E_INSTANCEOF_SOURCE_NOT_CLASS
  | E_CAST_INSTANCEOF_OTHER (* cast-and-instanceof sentinel *)
  | E_NO_MAIN_CLASS
  | E_MAIN_CLASS_EXTENDS
  | E_MAIN_NO_ZERO_ARG_CONSTRUCTOR
  | E_NO_MAIN_METHOD
  | E_MAIN_METHOD_SIGNATURE
  | E_ENTRY_POINT_OTHER (* entry-point sentinel *)
  | E_INTERNAL (* INTERNAL: don't use as a user-facing program error *)
