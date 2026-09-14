LO-3 objects, field mutation, constructor delegation, chained calls, and output.

  $ liveoakc interpret examples/lo3/classes.lo
  Hello, LiveOakHi, LO-3

An implicit field constructor initializes object state.

  $ liveoakc interpret examples/lo3/implicit_constructor.lo
  [7]

Reference equality compares the underlying object identity rather than the
temporary value wrappers used by the interpreter.

  $ liveoakc interpret examples/lo3/reference_identity.lo

The larger corpus covers loops, reference equality, recursion, lists, trees,
and method chaining. The shell exposes only the low eight bits of the result.

  $ liveoakc interpret examples/lo3/test_35.lo
  [99]
  $ liveoakc interpret examples/lo3/test_45.lo
  [40]

Runtime errors preserve their specified diagnostics and exit statuses.

  $ liveoakc interpret examples/lo3/test_2_null_receiver.lo 2>&1
  lo_abort_null_receiver: cannot dispatch getValue
  [102]
  $ printf 'junk\n' | liveoakc interpret examples/lo3/test_3_read_int_malformed.lo 2>&1
  lo_read_int: malformed token
  [110]
  $ printf '0x123\n' | liveoakc interpret examples/lo3/test_3_read_int_malformed.lo 2>&1
  lo_read_int: malformed token
  [110]
  $ printf '1_000\n' | liveoakc interpret examples/lo3/test_3_read_int_malformed.lo 2>&1
  lo_read_int: malformed token
  [110]
  $ liveoakc interpret examples/lo3/test_4_read_int_eof.lo 2>&1
  lo_read_int: end of input
  [111]
  $ printf 'maybe\n' | liveoakc interpret examples/lo3/test_5_read_bool_invalid.lo 2>&1
  lo_read_bool: invalid token
  [112]
  $ liveoakc interpret examples/lo3/test_1_string_repeat_negative.lo 2>&1
  lo_string_repeat: negative count -3
  [120]

LO-4 inheritance executes superclass constructors, inherited field accesses,
direct super calls, and virtual overriding.

  $ liveoakc interpret examples/lo4/test_2_super_method_basic.lo
  [35]
  $ liveoakc interpret examples/lo4/test_4_super_method_walks_chain.lo
  [123]
  $ liveoakc interpret examples/lo4/test_8_vtable_dispatch_polymorphic.lo
  [5]

Casts preserve null, reject incompatible runtime classes, and instanceof walks
the runtime class hierarchy.

  $ liveoakc interpret examples/lo4/test_5_cast_null_passes.lo
  [1]
  $ liveoakc interpret examples/lo4/test_10_instanceof_unrelated_classes.lo
  [99]
  $ liveoakc interpret examples/lo4/downcast_instanceof.lo
  [7]
  $ liveoakc interpret examples/lo4/preamble_reference_identity.lo
  [1]
  $ liveoakc interpret examples/lo4/test_1_cast_failure.lo 2>&1
  lo_cast_check: cannot cast Dog to Cat
  [101]

The actuals of a call are evaluated before the null-receiver check, so a read
in argument position aborts first.

  $ liveoakc interpret examples/lo3/null_receiver_actuals.lo 2>&1
  lo_read_int: end of input
  [111]

Input is a byte stream: read_string returns whole lines and the empty string at
end of input, and eof() consumes nothing.

  $ printf 'hello world\nfoo\n' | liveoakc interpret examples/lo3/read_lines.lo
  [hello world][foo][]true
  $ printf '\nx' | liveoakc interpret examples/lo3/read_lines.lo
  [][x][]true
  $ printf '5\n' | liveoakc interpret examples/lo3/eof_after_token.lo
  false
  [5]
  $ printf '5' | liveoakc interpret examples/lo3/eof_after_token.lo
  true
  [5]
  $ printf 'a b\nc d\n' | liveoakc interpret examples/lo3/line_loop.lo
  <a b><c d>
  [2]
  $ liveoakc interpret examples/lo3/test_5_read_bool_invalid.lo 2>&1
  lo_read_bool: invalid token
  [112]

read_int accepts an optional sign; the rest of the token must be decimal
digits.

  $ printf '+5\n' | liveoakc interpret examples/lo3/eof_after_token.lo
  false
  [5]
  $ printf '+\n' | liveoakc interpret examples/lo3/eof_after_token.lo 2>&1
  lo_read_int: malformed token
  [110]
  $ printf '+-5\n' | liveoakc interpret examples/lo3/eof_after_token.lo 2>&1
  lo_read_int: malformed token
  [110]

Actuals are evaluated, and so read input, left to right.

  $ printf '1 2 3 4\n' | liveoakc interpret examples/lo3/actuals_order.lo
  [254]

Student-contributed LO-3 valid programs: Output values as fields and formals
(only bytes written through out reach stdout), runtime-entry-point names as
identifiers, eight formals, total division, hoisted block locals,
short-circuit operators, string escapes, and left-to-right actuals.

  $ liveoakc interpret examples/lo3/contributed-tests-1.lo 2>/dev/null
  to stdout
  flag=true
  $ liveoakc interpret examples/lo3/contributed-tests-19.lo
  [33]
  $ liveoakc interpret examples/lo3/contributed-tests-20.lo
  [255]
  $ liveoakc interpret examples/lo3/contributed-tests-21.lo
  [6]
  $ liveoakc interpret examples/lo3/contributed-tests-22.lo
  [6]
  $ liveoakc interpret examples/lo3/contributed-tests-23.lo
  [38]
  $ liveoakc interpret examples/lo3/contributed-tests-24.lo
  say "hi"\
  a	b
  ★😀
  one
  two
  $ printf '10 3 -4 2\n' | liveoakc interpret examples/lo3/contributed-tests-25.lo
  [13]
