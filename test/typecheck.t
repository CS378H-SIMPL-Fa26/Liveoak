The existing LO-2 corpus exercises valid primitive, Boolean, string, call,
and conditional expressions.

  $ liveoakc check examples/lo2/test_33.lo
  $ liveoakc check examples/lo2/test_34.lo
  $ liveoakc check examples/lo2/test_35.lo

The type-check pass constructs a new tree and annotates every expression,
including nested calls and their arguments.

  $ liveoakc check -dump-after typecheck examples/lo2/test_35.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int foo (formals)
          (locals)
          (block
            (return (typed int (int 10)))))
        (method int bar (formals (0 a int))
          (locals)
          (block
            (return
              (typed int
                (binary i+ (typed int (var 0 a)) (typed int (int 20)))))))
        (method int main (formals)
          (locals)
          (block
            (return
              (typed int
                (invoke
                  (typed Main (this))
                  (method-ref Main bar int (params int))
                  (typed int
                    (invoke
                      (typed Main (this))
                      (method-ref Main foo int (params))))))))))))

Variables carry their frame slot; declarations hoist into the method's
locals, so a nested block holds statements only.

  $ liveoakc check -dump-after typecheck examples/lo2/use_before_decl.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int main (formals)
          (locals (0 b bool) (1 t int))
          (block
            (assign 0 b (typed bool (bool true)))
            (assign 1 t (typed int (int 2)))
            (if
              (typed bool (var 0 b))
              (block
                (assign 1 t (typed int (int 1))))
              (block
                (skip)))
            (return (typed int (var 1 t))))))))

Overloaded operators resolve to monomorphic ones.

  $ liveoakc check -dump-after typecheck examples/lo2/string_ops.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int main (formals)
          (locals (0 s String) (1 t String) (2 b bool))
          (block
            (assign 0 s
              (typed String
                (binary s* (typed String (string "ab")) (typed int (int 3)))))
            (assign 1 t (typed String (unary s~ (typed String (var 0 s)))))
            (assign 2 b
              (typed bool
                (binary &
                  (typed bool
                    (binary s<
                      (typed String (var 0 s))
                      (typed String (var 1 t))))
                  (typed bool
                    (binary s=
                      (typed String (var 0 s))
                      (typed String (string "ababab")))))))
            (return
              (typed int
                (cond
                  (typed bool (var 2 b))
                  (typed int (int 1))
                  (typed int (int 0))))))))))

Assignments require the value to have the variable's declared type.

  $ printf 'class Main () {\nint main() { int x; x = true; return 0; }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_ASSIGN_TYPE_MISMATCH]: assignment value has type bool; expected int
  [1]

An if, while, or ternary condition must be Boolean. These contextual failures
use the general type-mismatch code because no more specific code applies.

  $ printf 'class Main () {\nint main() { if (1) { return 0; } else { return 1; } }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: if condition has type int; expected bool
  [1]

  $ printf 'class Main () {\nint main() { while ("yes") { break; } return 0; }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: while condition has type String; expected bool
  [1]

  $ printf 'class Main () {\nint main() { return (1 ? 2 : 3); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_TYPE_MISMATCH]: conditional condition has type int; expected bool
  [1]

Return expressions must agree with their methods' declared return types.

  $ liveoakc check examples/lo2-errors/test_11.lo
  examples/lo2-errors/test_11.lo:5: error[E_RETURN_TYPE_MISMATCH]: return expression has type bool; expected int
  [1]

Binary operators reject unsupported operand combinations. Calls to methods
declared later still have their resolved return types.

  $ liveoakc check examples/lo2-errors/test_3.lo
  examples/lo2-errors/test_3.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '+' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_5.lo
  examples/lo2-errors/test_5.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '*' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_7.lo
  examples/lo2-errors/test_7.lo:8: error[E_BINOP_TYPE_MISMATCH]: operator '|' cannot be applied to int and int
  [1]

  $ liveoakc check examples/lo2-errors/test_8.lo
  examples/lo2-errors/test_8.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '>' cannot be applied to bool and String
  [1]

  $ liveoakc check examples/lo2-errors/test_24.lo
  examples/lo2-errors/test_24.lo:5: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to String and bool
  [1]

Unary operators enforce their operand types.

  $ printf 'class Main () {\nbool main() { return (!1); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNOP_TYPE_MISMATCH]: operand of '!' has type int; expected bool
  [1]

  $ printf 'class Main () {\nint main() { return (~true); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_UNOP_TYPE_MISMATCH]: operator '~' cannot be applied to bool
  [1]

Calls require the declared number of actual arguments.

  $ liveoakc check examples/lo2-errors/test_2.lo
  examples/lo2-errors/test_2.lo:6: error[E_ARITY_MISMATCH]: method 'Main.xyz' expects 4 arguments but received 3
  [1]

  $ liveoakc check examples/lo2-errors/test_4.lo
  examples/lo2-errors/test_4.lo:6: error[E_ARITY_MISMATCH]: method 'Main.xyz' expects 2 arguments but received 3
  [1]

  $ liveoakc check examples/lo2-errors/test_6.lo
  examples/lo2-errors/test_6.lo:9: error[E_ARITY_MISMATCH]: method 'Main.foo' expects 1 arguments but received 2
  [1]

Actual arguments must agree with their corresponding formal parameter types.

  $ liveoakc check examples/lo2-errors/test_22.lo
  examples/lo2-errors/test_22.lo:6: error[E_ACTUAL_TYPE_MISMATCH]: argument 2 of method 'Main.xyz' has type int; expected String
  [1]

Both branches of a conditional expression must have the same type in LO-2.

  $ printf 'class Main () {\nint main() { return (true ? 1 : false); }\n\n}\n' | liveoakc check -
  <stdin>:2: error[E_CONDITIONAL_TYPE_MISMATCH]: conditional branches have incompatible types: int and bool
  [1]
