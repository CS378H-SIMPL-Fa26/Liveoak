Lexical errors:

  $ liveoakc parse -lo2 examples/lo0-errors/bad_char.lo
  examples/lo0-errors/bad_char.lo:1: error[E_PARSE_PHASE_OTHER]: unexpected character '@'
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/underscore_ident.lo
  examples/lo0-errors/underscore_ident.lo:1: error[E_PARSE_PHASE_OTHER]: unexpected character '_'
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/leading_zero.lo
  examples/lo0-errors/leading_zero.lo:1: error[E_PARSE_PHASE_OTHER]: integer literal '007' has a leading zero
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/int_overflow.lo
  examples/lo0-errors/int_overflow.lo:1: error[E_PARSE_PHASE_OTHER]: integer literal '2147483648' exceeds the maximum 2147483647
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/unterminated_string.lo
  examples/lo0-errors/unterminated_string.lo:1: error[E_PARSE_PHASE_OTHER]: unterminated string literal
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/string_newline.lo
  examples/lo0-errors/string_newline.lo:1: error[E_PARSE_PHASE_OTHER]: string literal may not span source lines
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/bad_escape.lo
  examples/lo0-errors/bad_escape.lo:1: error[E_PARSE_PHASE_OTHER]: invalid escape sequence '\q' in string literal
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/empty_unicode_escape.lo
  examples/lo0-errors/empty_unicode_escape.lo:1: error[E_PARSE_PHASE_OTHER]: malformed \u escape: expected at least one hex digit
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/surrogate_escape.lo
  examples/lo0-errors/surrogate_escape.lo:1: error[E_INVALID_UNICODE_ESCAPE]: \u{D800} is not a Unicode scalar value
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/codepoint_too_big.lo
  examples/lo0-errors/codepoint_too_big.lo:1: error[E_INVALID_UNICODE_ESCAPE]: \u{110000} is not a Unicode scalar value
  [1]

Syntax errors:

  $ liveoakc parse -lo2 examples/lo0-errors/empty_block.lo
  examples/lo0-errors/empty_block.lo:1: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/missing_semi.lo
  examples/lo0-errors/missing_semi.lo:1: error[E_PARSE_PHASE_OTHER]: expected ';' but found '}'
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/keyword_as_ident.lo
  examples/lo0-errors/keyword_as_ident.lo:2: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'while' cannot be used as an identifier
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/unparenthesized_chain.lo
  examples/lo0-errors/unparenthesized_chain.lo:1: error[E_PARSE_PHASE_OTHER]: expected ')' but found '+'
  [1]

  $ liveoakc parse -lo2 examples/lo0-errors/trailing_garbage.lo
  examples/lo0-errors/trailing_garbage.lo:3: error[E_PARSE_PHASE_OTHER]: expected an identifier but found end of input
  [1]

Else is mandatory, and if/while arms must be blocks.

  $ liveoakc parse -lo2 examples/lo1-errors/missing_else.lo
  examples/lo1-errors/missing_else.lo:6: error[E_PARSE_PHASE_OTHER]: expected keyword 'else' but found '}'
  [1]

  $ liveoakc parse -lo2 examples/lo1-errors/if_no_block.lo
  examples/lo1-errors/if_no_block.lo:4: error[E_PARSE_PHASE_OTHER]: expected '{' but found identifier 'x'
  [1]

An identifier cannot start a method declaration: a return type is required.

  $ liveoakc parse -lo2 examples/lo2-errors/test_19.lo
  examples/lo2-errors/test_19.lo:3: error[E_PARSE_PHASE_OTHER]: expected an identifier but found '('
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_26.lo
  examples/lo2-errors/test_26.lo:3: error[E_PARSE_PHASE_OTHER]: expected an identifier but found '('
  [1]

A method name must be an identifier, not a number.

  $ liveoakc parse -lo2 examples/lo2-errors/test_1.lo
  examples/lo2-errors/test_1.lo:4: error[E_PARSE_PHASE_OTHER]: expected an identifier but found an integer literal
  [1]

Formals must each carry a type, and the formal list has no parens of its own.

  $ liveoakc parse -lo2 examples/lo2-errors/test_17.lo
  examples/lo2-errors/test_17.lo:3: error[E_PARSE_PHASE_OTHER]: expected a type but found '('
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_29.lo
  examples/lo2-errors/test_29.lo:9: error[E_PARSE_PHASE_OTHER]: expected an identifier but found ','
  [1]

A method body must contain at least one statement.

  $ liveoakc parse -lo2 examples/lo2-errors/test_25.lo
  examples/lo2-errors/test_25.lo:5: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

Nothing but method declarations at the top level.

  $ liveoakc parse -lo2 examples/lo2-errors/test_27.lo
  examples/lo2-errors/test_27.lo:11: error[E_PARSE_PHASE_OTHER]: expected a method declaration but found '{'
  [1]

Malformed expressions.

  $ liveoakc parse -lo2 examples/lo2-errors/test_10.lo
  examples/lo2-errors/test_10.lo:7: error[E_PARSE_PHASE_OTHER]: expected an expression but found ':'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_12.lo
  examples/lo2-errors/test_12.lo:7: error[E_PARSE_PHASE_OTHER]: expected an expression but found ')'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_21.lo
  examples/lo2-errors/test_21.lo:7: error[E_PARSE_PHASE_OTHER]: expected an expression but found '?'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_13.lo
  examples/lo2-errors/test_13.lo:7: error[E_PARSE_PHASE_OTHER]: expected ';' but found '+'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_28.lo
  examples/lo2-errors/test_28.lo:12: error[E_PARSE_PHASE_OTHER]: expected an expression but found '~'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_16.lo
  examples/lo2-errors/test_16.lo:7: error[E_PARSE_PHASE_OTHER]: expected an expression but found '-'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_15.lo
  examples/lo2-errors/test_15.lo:7: error[E_PARSE_PHASE_OTHER]: expected '?', a binary operator, or ')' but found '~'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_14.lo
  examples/lo2-errors/test_14.lo:13: error[E_PARSE_PHASE_OTHER]: expected an expression but found ')'
  [1]
  $ liveoakc parse -lo2 examples/lo2-errors/test_20.lo
  examples/lo2-errors/test_20.lo:14: error[E_PARSE_PHASE_OTHER]: expected ';' but found ')'
  [1]

LO-2 has a call expression but no call statement.

  $ liveoakc parse -lo2 examples/lo2-errors/call_as_statement.lo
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
  examples/lo3-errors/test_4.lo:19: error[E_PARSE_PHASE_OTHER]: expected '(' but found '{'
  [1]
  $ liveoakc parse examples/lo3-errors/test_6.lo
  examples/lo3-errors/test_6.lo:6: error[E_PARSE_PHASE_OTHER]: expected a class declaration but found keyword 'int'
  [1]
  $ liveoakc parse examples/lo3-errors/test_19_invalid_unicode_escape.lo
  examples/lo3-errors/test_19_invalid_unicode_escape.lo:10: error[E_INVALID_UNICODE_ESCAPE]: \u{D800} is not a Unicode scalar value
  [1]
