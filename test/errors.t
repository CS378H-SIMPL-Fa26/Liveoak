Lexical errors:

  $ liveoakc parse examples/lo0-errors/bad_char.lo
  examples/lo0-errors/bad_char.lo:2: error[E_PARSE_PHASE_OTHER]: unexpected character '@'
  [1]

  $ liveoakc parse examples/lo0-errors/underscore_ident.lo
  examples/lo0-errors/underscore_ident.lo:2: error[E_PARSE_PHASE_OTHER]: unexpected character '_'
  [1]

  $ liveoakc parse examples/lo0-errors/leading_zero.lo
  examples/lo0-errors/leading_zero.lo:2: error[E_PARSE_PHASE_OTHER]: integer literal '007' has a leading zero
  [1]

  $ liveoakc parse examples/lo0-errors/int_overflow.lo
  examples/lo0-errors/int_overflow.lo:2: error[E_PARSE_PHASE_OTHER]: integer literal '2147483648' exceeds the maximum 2147483647
  [1]

  $ liveoakc parse examples/lo0-errors/unterminated_string.lo
  examples/lo0-errors/unterminated_string.lo:2: error[E_PARSE_PHASE_OTHER]: string literal may not span source lines
  [1]

  $ liveoakc parse examples/lo0-errors/string_newline.lo
  examples/lo0-errors/string_newline.lo:2: error[E_PARSE_PHASE_OTHER]: string literal may not span source lines
  [1]

  $ liveoakc parse examples/lo0-errors/bad_escape.lo
  examples/lo0-errors/bad_escape.lo:2: error[E_PARSE_PHASE_OTHER]: invalid escape sequence '\q' in string literal
  [1]

  $ liveoakc parse examples/lo0-errors/empty_unicode_escape.lo
  examples/lo0-errors/empty_unicode_escape.lo:2: error[E_PARSE_PHASE_OTHER]: malformed \u escape: expected at least one hex digit
  [1]

  $ liveoakc parse examples/lo0-errors/surrogate_escape.lo
  examples/lo0-errors/surrogate_escape.lo:2: error[E_INVALID_UNICODE_ESCAPE]: \u{D800} is not a Unicode scalar value
  [1]

  $ liveoakc parse examples/lo0-errors/codepoint_too_big.lo
  examples/lo0-errors/codepoint_too_big.lo:2: error[E_INVALID_UNICODE_ESCAPE]: \u{110000} is not a Unicode scalar value
  [1]

Syntax errors:

  $ liveoakc parse examples/lo0-errors/empty_block.lo
  examples/lo0-errors/empty_block.lo:2: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ liveoakc parse examples/lo0-errors/missing_semi.lo
  examples/lo0-errors/missing_semi.lo:2: error[E_PARSE_PHASE_OTHER]: expected ';' but found '}'
  [1]

  $ liveoakc parse examples/lo0-errors/keyword_as_ident.lo
  examples/lo0-errors/keyword_as_ident.lo:3: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'while' cannot be used as an identifier
  [1]

  $ liveoakc parse examples/lo0-errors/unparenthesized_chain.lo
  examples/lo0-errors/unparenthesized_chain.lo:2: error[E_PARSE_PHASE_OTHER]: expected ')' but found '+'
  [1]

  $ liveoakc parse examples/lo0-errors/trailing_garbage.lo
  examples/lo0-errors/trailing_garbage.lo:5: error[E_PARSE_PHASE_OTHER]: expected an identifier but found '}'
  [1]

Else is mandatory, and if/while arms must be blocks.

  $ liveoakc parse examples/lo1-errors/missing_else.lo
  examples/lo1-errors/missing_else.lo:7: error[E_PARSE_PHASE_OTHER]: expected keyword 'else' but found '}'
  [1]

  $ liveoakc parse examples/lo1-errors/if_no_block.lo
  examples/lo1-errors/if_no_block.lo:5: error[E_PARSE_PHASE_OTHER]: expected '{' but found identifier 'x'
  [1]

An identifier cannot start a method declaration: a return type is required.

  $ liveoakc parse examples/lo2-errors/test_19.lo
  examples/lo2-errors/test_19.lo:4: error[E_PARSE_PHASE_OTHER]: expected a method declaration but found keyword 'this'
  [1]
  $ liveoakc parse examples/lo2-errors/test_26.lo
  examples/lo2-errors/test_26.lo:4: error[E_PARSE_PHASE_OTHER]: expected a method declaration but found keyword 'this'
  [1]

A method name must be an identifier, not a number.

  $ liveoakc parse examples/lo2-errors/test_1.lo
  examples/lo2-errors/test_1.lo:5: error[E_PARSE_PHASE_OTHER]: expected an identifier but found an integer literal
  [1]

Formals must each carry a type, and the formal list has no parens of its own.

  $ liveoakc parse examples/lo2-errors/test_17.lo
  examples/lo2-errors/test_17.lo:4: error[E_PARSE_PHASE_OTHER]: expected a type but found '('
  [1]
  $ liveoakc parse examples/lo2-errors/test_29.lo
  examples/lo2-errors/test_29.lo:10: error[E_PARSE_PHASE_OTHER]: expected an identifier but found ','
  [1]

A method body must contain at least one statement.

  $ liveoakc parse examples/lo2-errors/test_25.lo
  examples/lo2-errors/test_25.lo:6: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

Nothing but method declarations at the top level.

  $ liveoakc parse examples/lo2-errors/test_27.lo
  examples/lo2-errors/test_27.lo:12: error[E_PARSE_PHASE_OTHER]: expected a method declaration but found '{'
  [1]

Malformed expressions.

  $ liveoakc parse examples/lo2-errors/test_10.lo
  examples/lo2-errors/test_10.lo:8: error[E_PARSE_PHASE_OTHER]: expected an expression but found ':'
  [1]
  $ liveoakc parse examples/lo2-errors/test_12.lo
  examples/lo2-errors/test_12.lo:8: error[E_PARSE_PHASE_OTHER]: expected an expression but found ')'
  [1]
  $ liveoakc parse examples/lo2-errors/test_21.lo
  examples/lo2-errors/test_21.lo:8: error[E_PARSE_PHASE_OTHER]: expected an expression but found '?'
  [1]
  $ liveoakc parse examples/lo2-errors/test_13.lo
  examples/lo2-errors/test_13.lo:8: error[E_PARSE_PHASE_OTHER]: expected ';' but found '+'
  [1]
  $ liveoakc parse examples/lo2-errors/test_28.lo
  examples/lo2-errors/test_28.lo:13: error[E_PARSE_PHASE_OTHER]: expected an expression but found '~'
  [1]
  $ liveoakc parse examples/lo2-errors/test_16.lo
  examples/lo2-errors/test_16.lo:8: error[E_PARSE_PHASE_OTHER]: expected an expression but found '-'
  [1]
  $ liveoakc parse examples/lo2-errors/test_15.lo
  examples/lo2-errors/test_15.lo:8: error[E_PARSE_PHASE_OTHER]: expected '?', 'instanceof', a binary operator, or ')' but found '~'
  [1]
  $ liveoakc parse examples/lo2-errors/test_14.lo
  examples/lo2-errors/test_14.lo:14: error[E_PARSE_PHASE_OTHER]: expected an expression but found ')'
  [1]
  $ liveoakc parse examples/lo2-errors/test_20.lo
  examples/lo2-errors/test_20.lo:15: error[E_PARSE_PHASE_OTHER]: expected ';' but found ')'
  [1]

A call needs a receiver; a bare name followed by '(' is neither a
statement nor an expression.

  $ liveoakc parse examples/lo2-errors/call_as_statement.lo
  examples/lo2-errors/call_as_statement.lo:8: error[E_PARSE_PHASE_OTHER]: expected '=' or '.' but found '('
  [1]

Usage errors exit 1:

  $ liveoakc frobnicate 2>/dev/null
  [1]

LO-3 conformance corpus, parse-phase failures. A formal-style field list
is plain bad syntax; a keyword in type position is a reserved-keyword error.

  $ liveoakc parse examples/lo3-errors/test_0.lo
  examples/lo3-errors/test_0.lo:14: error[E_PARSE_PHASE_OTHER]: expected an identifier but found keyword 'int'
  [1]
  $ liveoakc parse examples/lo3-errors/test_13.lo
  examples/lo3-errors/test_13.lo:9: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'while' cannot be used as a type name
  [1]

The remaining LO-3 invalid programs that fail before semantic analysis:
keywords as identifiers, unparenthesized call chains, a missing ';', a
call without 'new', a method outside any class, and a bad escape. (test_5,
null as a receiver, parses and is left to the type checker.)

  $ liveoakc parse examples/lo3-errors/test_1.lo
  examples/lo3-errors/test_1.lo:8: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'this' cannot be used as an identifier
  [1]
  $ liveoakc parse examples/lo3-errors/test_12.lo
  examples/lo3-errors/test_12.lo:13: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'while' cannot be used as an identifier
  [1]
  $ liveoakc parse examples/lo3-errors/test_2.lo
  examples/lo3-errors/test_2.lo:8: error[E_PARSE_PHASE_OTHER]: expected ';' but found '.'
  [1]
  $ liveoakc parse examples/lo3-errors/test_3.lo
  examples/lo3-errors/test_3.lo:11: error[E_PARSE_PHASE_OTHER]: expected ';' but found keyword 'return'
  [1]
  $ liveoakc parse examples/lo3-errors/test_4.lo
  examples/lo3-errors/test_4.lo:9: error[E_PARSE_PHASE_OTHER]: LO-3 method calls require an object receiver
  [1]
  $ liveoakc parse examples/lo3-errors/test_6.lo
  examples/lo3-errors/test_6.lo:6: error[E_PARSE_PHASE_OTHER]: expected a class declaration but found keyword 'int'
  [1]
  $ liveoakc parse examples/lo3-errors/test_19_invalid_unicode_escape.lo
  examples/lo3-errors/test_19_invalid_unicode_escape.lo:10: error[E_INVALID_UNICODE_ESCAPE]: \u{D800} is not a Unicode scalar value
  [1]

LO-3 conformance corpus, semantic failures, in pipeline order. Well-formedness
catches duplicate classes and a stray break.

  $ liveoakc check examples/lo3-errors/test_8.lo
  examples/lo3-errors/test_8.lo:19: error[E_DUPLICATE_CLASS_NAME]: class 'A' is already declared (line 6)
  [1]
  $ liveoakc check examples/lo3-errors/test_9.lo
  examples/lo3-errors/test_9.lo:12: error[E_DUPLICATE_CLASS_NAME]: class 'Main' is already declared (line 6)
  [1]
  $ liveoakc check examples/lo3-errors/test_20_break_outside_loop.lo
  examples/lo3-errors/test_20_break_outside_loop.lo:12: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

Name resolution catches undeclared variables, a class name used as a
receiver, and a delegation with no target.

  $ liveoakc check examples/lo3-errors/test_10.lo
  examples/lo3-errors/test_10.lo:8: error[E_UNKNOWN_VARIABLE]: variable 'result' is not declared
  [1]
  $ liveoakc check examples/lo3-errors/test_14.lo
  examples/lo3-errors/test_14.lo:25: error[E_UNKNOWN_VARIABLE]: variable 'Main' is not declared
  [1]
  $ liveoakc check examples/lo3-errors/test_16_this_delegation_no_target.lo
  examples/lo3-errors/test_16_this_delegation_no_target.lo:9: error[E_DELEGATION_ARITY_MISMATCH]: class 'Trio' has no delegation target of arity 2
  [1]

Type checking catches a null receiver and misplaced void and non-void calls.

  $ liveoakc check examples/lo3-errors/test_5.lo
  examples/lo3-errors/test_5.lo:10: error[E_NULL_LITERAL_RECEIVER]: a null literal cannot be a method receiver
  [1]
  $ liveoakc check examples/lo3-errors/test_17_nonvoid_call_as_statement.lo
  examples/lo3-errors/test_17_nonvoid_call_as_statement.lo:22: error[E_NONVOID_CALL_AS_STATEMENT]: non-void method 'Counter.bump' cannot be used as a statement
  [1]
  $ liveoakc check examples/lo3-errors/test_18_void_call_in_expression.lo
  examples/lo3-errors/test_18_void_call_in_expression.lo:22: error[E_VOID_CALL_IN_EXPRESSION]: void method 'Logger.note' cannot be used as a value
  [1]

The entry-point check runs last.

  $ liveoakc check examples/lo3-errors/test_11.lo
  examples/lo3-errors/test_11.lo: error[E_NO_MAIN_CLASS]: program declares no class 'Main'
  [1]
  $ liveoakc check examples/lo3-errors/test_15.lo
  examples/lo3-errors/test_15.lo:21: error[E_MAIN_NO_ZERO_ARG_CONSTRUCTOR]: class 'Main' requires a zero-argument constructor
  [1]

Student-contributed LO-3 invalid programs: an empty constructor section, and
two constructors of the same arity that differ only in parameter type.

  $ liveoakc parse examples/lo3-errors/contributed-tests-15.lo
  examples/lo3-errors/contributed-tests-15.lo:6: error[E_MALFORMED_CLASS_DECL]: the constructor section of class 'Point' must declare at least one constructor
  [1]
  $ liveoakc check examples/lo3-errors/contributed-tests-17.lo
  examples/lo3-errors/contributed-tests-17.lo:11: error[E_DUPLICATE_CONSTRUCTOR_ARITY]: constructor 'Token' of arity 1 is already declared (line 8)
  [1]

The LO-4 corpus: inheritance checks.

  $ liveoakc check examples/lo4-errors/test_1_field_shadowing.lo
  examples/lo4-errors/test_1_field_shadowing.lo:9: error[E_FIELD_SHADOWING]: field 'x' of class 'Child' shadows the field declared by class 'Parent'
  [1]

  $ liveoakc check examples/lo4-errors/test_5_cast_target_not_class_type.lo
  examples/lo4-errors/test_5_cast_target_not_class_type.lo:10: error[E_CAST_TARGET_NOT_CLASS]: cast target int is not a class type
  [1]

  $ liveoakc check examples/lo4-errors/test_4_reserved_variable_name.lo
  examples/lo4-errors/test_4_reserved_variable_name.lo:7: error[E_RESERVED_VARIABLE_NAME]: variable name 'out' is reserved by the preamble
  [1]

Hand-written LO-4 error programs, one per remaining LO-4 code.

  $ for f in examples/lo4-errors/test_[6-9]_*.lo examples/lo4-errors/test_1[0-9]_*.lo; do liveoakc check "$f"; done
  examples/lo4-errors/test_6_inheritance_cycle.lo:5: error[E_INHERITANCE_CYCLE]: inheritance cycle: Ping -> Pong -> Ping
  examples/lo4-errors/test_7_override_signature_mismatch.lo:12: error[E_OVERRIDE_SIGNATURE_MISMATCH]: method 'Square.area' overrides 'Shape.area' with a different signature
  examples/lo4-errors/test_8_missing_constructor_in_inheriting_class.lo:7: error[E_MISSING_CONSTRUCTOR_IN_INHERITING_CLASS]: class 'Dog' extends 'Animal' but declares no constructor section
  examples/lo4-errors/test_9_super_in_root_class.lo:6: error[E_SUPER_IN_ROOT_CLASS]: constructor 'Root' delegates to super(...) but class 'Root' has no parent
  examples/lo4-errors/test_10_super_method_in_root_class.lo:6: error[E_SUPER_METHOD_IN_ROOT_CLASS]: super.describe(...) in class 'Root', which has no parent
  examples/lo4-errors/test_11_super_method_unresolved.lo:10: error[E_SUPER_METHOD_UNRESOLVED]: super.paws(...) in class 'Dog': no ancestor declares method 'paws'
  examples/lo4-errors/test_12_main_class_extends.lo:7: error[E_MAIN_CLASS_EXTENDS]: the entry-point class 'Main' cannot extend 'App'
  examples/lo4-errors/test_13_super_delegation_arity_mismatch.lo:7: error[E_DELEGATION_ARITY_MISMATCH]: parent class 'Animal' of 'Dog' has no constructor of arity 0
  examples/lo4-errors/test_14_super_delegation_not_first.lo:8: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a super(...) delegation may only be the first statement of a constructor
  examples/lo4-errors/test_15_cast_unrelated_types.lo:14: error[E_CAST_UNRELATED_TYPES]: cannot cast Dog to Cat: neither class extends the other
  examples/lo4-errors/test_16_cast_source_not_class.lo:8: error[E_CAST_SOURCE_NOT_CLASS]: cast operand has type int; expected a class type
  examples/lo4-errors/test_17_instanceof_source_not_class.lo:7: error[E_INSTANCEOF_SOURCE_NOT_CLASS]: instanceof operand has type String; expected a class type
  examples/lo4-errors/test_18_downcast_without_cast.lo:13: error[E_ASSIGN_TYPE_MISMATCH]: assignment value has type Animal; expected Dog
  [1]
