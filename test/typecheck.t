The existing LO-2 corpus exercises valid primitive, Boolean, string, call,
and conditional expressions.

  $ liveoakc check examples/lo2/test_33.lo
  $ liveoakc check examples/lo2/test_34.lo
  $ liveoakc check examples/lo2/test_35.lo

The type-check pass constructs a new tree and annotates every expression,
including nested calls and their arguments.

  $ liveoakc check --dump-after=typecheck examples/lo2/test_35.lo
  === after typecheck ===
  (program
    (method int foo (formals)
      (block
        (return (typed int (int 10)))))
    (method int bar (formals (int a))
      (block
        (return
          (typed int (binary + (typed int (var a)) (typed int (int 20)))))))
    (method int main (formals)
      (block
        (return (typed int (call bar (typed int (call foo))))))))

Assignments require the value to have the variable's declared type.

  $ printf 'int main() { int x; x = true; return 0; }\n' | liveoakc check -
  <stdin>:1: error[E_ASSIGN_TYPE_MISMATCH]: assignment to 'x' has type bool; expected int
  [1]

An if, while, or ternary condition must be Boolean. These contextual failures
use the general type-mismatch code because no more specific code applies.

  $ printf 'int main() { if (1) { return 0; } else { return 1; } }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: if condition has type int; expected bool
  [1]

  $ printf 'int main() { while ("yes") { break; } return 0; }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: while condition has type String; expected bool
  [1]

  $ printf 'int main() { return (1 ? 2 : 3); }\n' | liveoakc check -
  <stdin>:1: error[E_TYPE_MISMATCH]: conditional condition has type int; expected bool
  [1]

Return expressions must agree with their methods' declared return types.

  $ liveoakc check examples/lo2-errors/test_11.lo
  examples/lo2-errors/test_11.lo:4: error[E_RETURN_TYPE_MISMATCH]: return expression has type bool; expected int
  [1]

Binary operators reject unsupported operand combinations. Calls to methods
declared later still have their resolved return types.

  $ liveoakc check examples/lo2-errors/test_3.lo
  examples/lo2-errors/test_3.lo:4: error[E_BINOP_TYPE_MISMATCH]: operator '+' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_5.lo
  examples/lo2-errors/test_5.lo:4: error[E_BINOP_TYPE_MISMATCH]: operator '*' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_7.lo
  examples/lo2-errors/test_7.lo:7: error[E_BINOP_TYPE_MISMATCH]: operator '|' cannot be applied to int and int
  [1]

  $ liveoakc check examples/lo2-errors/test_8.lo
  examples/lo2-errors/test_8.lo:4: error[E_BINOP_TYPE_MISMATCH]: operator '>' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_24.lo
  examples/lo2-errors/test_24.lo:4: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to String and bool
  [1]

Unary operators enforce their operand types.

  $ printf 'bool main() { return (!1); }\n' | liveoakc check -
  <stdin>:1: error[E_UNOP_TYPE_MISMATCH]: operand of '!' has type int; expected bool
  [1]

  $ printf 'int main() { return (~true); }\n' | liveoakc check -
  <stdin>:1: error[E_UNOP_TYPE_MISMATCH]: operator '~' cannot be applied to bool
  [1]

Calls require the declared number of actual arguments.

  $ liveoakc check examples/lo2-errors/test_2.lo
  examples/lo2-errors/test_2.lo:5: error[E_ARITY_MISMATCH]: method 'xyz' expects 4 arguments but received 3
  [1]

  $ liveoakc check examples/lo2-errors/test_4.lo
  examples/lo2-errors/test_4.lo:5: error[E_ARITY_MISMATCH]: method 'xyz' expects 2 arguments but received 3
  [1]

  $ liveoakc check examples/lo2-errors/test_6.lo
  examples/lo2-errors/test_6.lo:8: error[E_ARITY_MISMATCH]: method 'foo' expects 1 argument but received 2
  [1]

Actual arguments must agree with their corresponding formal parameter types.

  $ liveoakc check examples/lo2-errors/test_22.lo
  examples/lo2-errors/test_22.lo:5: error[E_ACTUAL_TYPE_MISMATCH]: argument 2 of method 'xyz' has type int; expected String
  [1]

Both branches of a conditional expression must have the same type in LO-2.

  $ printf 'int main() { return (true ? 1 : false); }\n' | liveoakc check -
  <stdin>:1: error[E_CONDITIONAL_TYPE_MISMATCH]: conditional branches have different types: int and bool
  [1]
