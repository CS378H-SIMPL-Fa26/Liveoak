Lexical errors:

  $ liveoakc parse examples/lo0-errors/bad_char.lo
  examples/lo0-errors/bad_char.lo:1: error[E_PARSE_PHASE_OTHER]: unexpected character '@'
  [1]

  $ liveoakc parse examples/lo0-errors/underscore_ident.lo
  examples/lo0-errors/underscore_ident.lo:1: error[E_PARSE_PHASE_OTHER]: unexpected character '_'
  [1]

  $ liveoakc parse examples/lo0-errors/leading_zero.lo
  examples/lo0-errors/leading_zero.lo:1: error[E_PARSE_PHASE_OTHER]: integer literal '007' has a leading zero
  [1]

  $ liveoakc parse examples/lo0-errors/int_overflow.lo
  examples/lo0-errors/int_overflow.lo:1: error[E_PARSE_PHASE_OTHER]: integer literal '2147483648' exceeds the maximum 2147483647
  [1]

  $ liveoakc parse examples/lo0-errors/unterminated_string.lo
  examples/lo0-errors/unterminated_string.lo:1: error[E_PARSE_PHASE_OTHER]: unterminated string literal
  [1]

  $ liveoakc parse examples/lo0-errors/string_newline.lo
  examples/lo0-errors/string_newline.lo:1: error[E_PARSE_PHASE_OTHER]: string literal may not span source lines
  [1]

  $ liveoakc parse examples/lo0-errors/bad_escape.lo
  examples/lo0-errors/bad_escape.lo:1: error[E_PARSE_PHASE_OTHER]: invalid escape sequence '\q' in string literal
  [1]

  $ liveoakc parse examples/lo0-errors/empty_unicode_escape.lo
  examples/lo0-errors/empty_unicode_escape.lo:1: error[E_PARSE_PHASE_OTHER]: malformed \u escape: expected at least one hex digit
  [1]

  $ liveoakc parse examples/lo0-errors/surrogate_escape.lo
  examples/lo0-errors/surrogate_escape.lo:1: error[E_INVALID_UNICODE_ESCAPE]: \u{D800} is not a Unicode scalar value
  [1]

  $ liveoakc parse examples/lo0-errors/codepoint_too_big.lo
  examples/lo0-errors/codepoint_too_big.lo:1: error[E_INVALID_UNICODE_ESCAPE]: \u{110000} is not a Unicode scalar value
  [1]

Syntax errors:

  $ liveoakc parse examples/lo0-errors/empty_block.lo
  examples/lo0-errors/empty_block.lo:1: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ liveoakc parse examples/lo0-errors/missing_semi.lo
  examples/lo0-errors/missing_semi.lo:1: error[E_PARSE_PHASE_OTHER]: expected ';' but found '}'
  [1]

  $ liveoakc parse examples/lo0-errors/keyword_as_ident.lo
  examples/lo0-errors/keyword_as_ident.lo:1: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'while' cannot be used as an identifier
  [1]

  $ liveoakc parse examples/lo0-errors/unparenthesized_chain.lo
  examples/lo0-errors/unparenthesized_chain.lo:1: error[E_PARSE_PHASE_OTHER]: expected ')' but found '+'
  [1]

  $ liveoakc parse examples/lo0-errors/trailing_garbage.lo
  examples/lo0-errors/trailing_garbage.lo:2: error[E_PARSE_PHASE_OTHER]: expected end of input but found identifier 'extra'
  [1]

  $ liveoakc parse examples/lo0-errors/empty_input.lo
  examples/lo0-errors/empty_input.lo:1: error[E_PARSE_PHASE_OTHER]: expected '{' but found end of input
  [1]

LO-1 syntax errors: else is mandatory, and if/while arms must be blocks.

  $ liveoakc parse examples/lo1-errors/missing_else.lo
  examples/lo1-errors/missing_else.lo:6: error[E_PARSE_PHASE_OTHER]: expected keyword 'else' but found '}'
  [1]

  $ liveoakc parse examples/lo1-errors/if_no_block.lo
  examples/lo1-errors/if_no_block.lo:4: error[E_PARSE_PHASE_OTHER]: expected '{' but found identifier 'x'
  [1]

Usage errors exit 2:

  $ liveoakc frobnicate 2>/dev/null
  [2]
