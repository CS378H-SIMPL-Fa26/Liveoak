The check pipeline: parse then well-formedness checks.

  $ liveoakc check examples/lo0/kitchen_sink.lo

--dump-after prints the IR after the named pass:

  $ liveoakc check -dump-after parse examples/lo0/minimal.lo
  === after parse ===
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (int 0)))))))

  $ liveoakc check -dump-after all -dump-after wellformed examples/lo0/minimal.lo
  === after parse ===
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (int 0)))))))
  === after wellformed ===
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (int 0)))))))
  === after inherit ===
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (int 0)))))))
  === after resolve ===
  (symtab
    (classes
      (class Input
        (fields)
        (constructors)
        (methods
          (method Input read_int int
            (formals)
            (scope))
          (method Input read_bool bool
            (formals)
            (scope))
          (method Input read_string String
            (formals)
            (scope))
          (method Input eof bool
            (formals)
            (scope))))
      (class Output
        (fields)
        (constructors)
        (methods
          (method Output print_int void
            (formals int)
            (scope))
          (method Output print_bool void
            (formals bool)
            (scope))
          (method Output print_string void
            (formals String)
            (scope))
          (method Output println void
            (formals)
            (scope))))
      (class Main
        (fields)
        (constructors
          (constructor Main 0
            (formals)
            (scope)))
        (methods
          (method Main main int
            (formals)
            (scope)))))
    (globals (in Input) (out Output) (err Output)))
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
          (locals)
          (block
            (return (typed int (int 0))))))))
  === after entrypoint ===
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
          (locals)
          (block
            (return (typed int (int 0))))))))
  === after desugar ===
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
          (locals)
          (block
            (return (typed int (int 0))))))))
  === after layout ===
  (layout
    (class Input
      (ancestors)
      (fields)
      (vtable
        (slot 0 Input read_int)
        (slot 1 Input read_bool)
        (slot 2 Input read_string)
        (slot 3 Input eof))
      (constructors))
    (class Output
      (ancestors)
      (fields)
      (vtable
        (slot 0 Output print_int)
        (slot 1 Output print_bool)
        (slot 2 Output print_string)
        (slot 3 Output println))
      (constructors))
    (class Main
      (ancestors)
      (fields)
      (vtable
        (slot 0 Main main))
      (constructors
        (constructor)))
    (literals))

Dumps are diagnostics and go to stderr; stdout stays reserved for the
compilation artifact:

  $ liveoakc check -dump-after all examples/lo0/minimal.lo 2>/dev/null

  $ liveoakc check examples/lo0-errors/duplicate_decl.lo
  examples/lo0-errors/duplicate_decl.lo:4: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 3)
  [1]

  $ liveoakc check examples/lo0-errors/duplicate_in_one_decl.lo
  examples/lo0-errors/duplicate_in_one_decl.lo:3: error[E_DUPLICATE_LOCAL]: variable 'y' is already declared in this scope (line 3)
  [1]

  $ liveoakc check -dump-on-error examples/lo0-errors/duplicate_decl.lo
  === input of failed pass wellformed ===
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int x y)
            (decl bool x)
            (skip))))))
  examples/lo0-errors/duplicate_decl.lo:4: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 3)
  [1]

  $ liveoakc check -dump-on-error examples/lo0-errors/empty_block.lo
  pass parse failed; its input has no printer
  examples/lo0-errors/empty_block.lo:2: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ printf 'class Main () {\nint main() {\nint x;\nbool x; ; }\n}\n' | liveoakc check -
  <stdin>:4: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 3)
  [1]

well-formedness. A break needs an enclosing while; an if alone is not
a loop, but a break in an if inside a while is fine.

  $ liveoakc check examples/lo1/control_flow.lo

  $ liveoakc check examples/lo1/nested_loops.lo

  $ liveoakc check examples/lo1-errors/break_outside_loop.lo
  examples/lo1-errors/break_outside_loop.lo:5: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

  $ liveoakc check examples/lo1-errors/break_in_if.lo
  examples/lo1-errors/break_in_if.lo:6: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

  $ liveoakc check examples/lo1-errors/duplicate_in_each_arm.lo
  examples/lo1-errors/duplicate_in_each_arm.lo:11: error[E_DUPLICATE_LOCAL]: variable 't' is already declared in this scope (line 8)
  [1]

  $ liveoakc check examples/lo1-errors/nested_duplicate_decl.lo
  examples/lo1-errors/nested_duplicate_decl.lo:6: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 4)
  [1]

A return in only one branch is insufficient. The program must be rejected
before the interpreter can reach the end of the method and violate its typed-AST
invariant.

  $ liveoakc check examples/lo2-errors/missing_return.lo
  examples/lo2-errors/missing_return.lo:3: error[E_RETURN_MISSING]: method 'main' can reach the end of its body without returning
  [1]

--stop-after halts the pipeline, so a duplicate is not reached:

  $ liveoakc check -stop-after parse examples/lo0-errors/duplicate_decl.lo

Plain parse does not run the checks (they are a separate pass):

  $ liveoakc parse examples/lo0-errors/duplicate_decl.lo | head -2
  (program
    (class Main

Every program ported from the LO-2 valid corpus checks.

  $ for f in examples/lo2/*.lo; do liveoakc check "$f" || echo "FAIL: $f"; done

  $ liveoakc check examples/lo2-errors/test_30_break_outside_loop.lo
  examples/lo2-errors/test_30_break_outside_loop.lo:12: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

Method names are distinct across the program, and a local
may not redeclare a formal, even from a nested block.

  $ liveoakc check examples/lo2-errors/duplicate_method.lo
  examples/lo2-errors/duplicate_method.lo:8: error[E_DUPLICATE_METHOD]: method 'twice' is already declared (line 4)
  [1]

  $ liveoakc check examples/lo2-errors/local_shadows_formal.lo
  examples/lo2-errors/local_shadows_formal.lo:6: error[E_LOCAL_SHADOWS_FORMAL]: variable 'hi' redeclares a formal parameter (line 4)
  [1]

Formals live in the callee's namespace only: two methods may reuse a name.

  $ printf 'class Main () {\nint f(int a) { return a; }\nint g(int a) { return a; }\nint main() { return 0; }\n}\n' | liveoakc check -

Name resolution binds every use to a formal or local and every call to a
declared method.

  $ liveoakc check -dump-after resolve examples/lo2/use_before_def.lo
  === after resolve ===
  (symtab
    (classes
      (class Input
        (fields)
        (constructors)
        (methods
          (method Input read_int int
            (formals)
            (scope))
          (method Input read_bool bool
            (formals)
            (scope))
          (method Input read_string String
            (formals)
            (scope))
          (method Input eof bool
            (formals)
            (scope))))
      (class Output
        (fields)
        (constructors)
        (methods
          (method Output print_int void
            (formals int)
            (scope))
          (method Output print_bool void
            (formals bool)
            (scope))
          (method Output print_string void
            (formals String)
            (scope))
          (method Output println void
            (formals)
            (scope))))
      (class Main
        (fields)
        (constructors
          (constructor Main 0
            (formals)
            (scope)))
        (methods
          (method Main main int
            (formals)
            (scope))
          (method Main isEven int
            (formals int)
            (scope (formal 0 n int)))
          (method Main isOdd int
            (formals int)
            (scope (formal 0 n int))))))
    (globals (in Input) (out Output) (err Output)))

A block-local hoists to the body: it is a slot of the body's scope and is
readable after its block closes.

  $ liveoakc check -dump-after resolve examples/lo2/use_before_decl.lo
  === after resolve ===
  (symtab
    (classes
      (class Input
        (fields)
        (constructors)
        (methods
          (method Input read_int int
            (formals)
            (scope))
          (method Input read_bool bool
            (formals)
            (scope))
          (method Input read_string String
            (formals)
            (scope))
          (method Input eof bool
            (formals)
            (scope))))
      (class Output
        (fields)
        (constructors)
        (methods
          (method Output print_int void
            (formals int)
            (scope))
          (method Output print_bool void
            (formals bool)
            (scope))
          (method Output print_string void
            (formals String)
            (scope))
          (method Output println void
            (formals)
            (scope))))
      (class Main
        (fields)
        (constructors
          (constructor Main 0
            (formals)
            (scope)))
        (methods
          (method Main main int
            (formals)
            (scope (local 0 b bool) (local 1 t int))))))
    (globals (in Input) (out Output) (err Output)))

  $ liveoakc check -dump-after resolve examples/lo2/block_local_after_block.lo
  === after resolve ===
  (symtab
    (classes
      (class Input
        (fields)
        (constructors)
        (methods
          (method Input read_int int
            (formals)
            (scope))
          (method Input read_bool bool
            (formals)
            (scope))
          (method Input read_string String
            (formals)
            (scope))
          (method Input eof bool
            (formals)
            (scope))))
      (class Output
        (fields)
        (constructors)
        (methods
          (method Output print_int void
            (formals int)
            (scope))
          (method Output print_bool void
            (formals bool)
            (scope))
          (method Output print_string void
            (formals String)
            (scope))
          (method Output println void
            (formals)
            (scope))))
      (class Main
        (fields)
        (constructors
          (constructor Main 0
            (formals)
            (scope)))
        (methods
          (method Main main int
            (formals)
            (scope (local 0 b bool) (local 1 t int))))))
    (globals (in Input) (out Output) (err Output)))

Formals and locals share one frame: locals are numbered after the formals.

  $ printf 'class Main () {\nint f(int a) { int x; x = a; return x; }\nint main() { return this.f(1); }\n}\n' | liveoakc check -dump-after resolve -
  === after resolve ===
  (symtab
    (classes
      (class Input
        (fields)
        (constructors)
        (methods
          (method Input read_int int
            (formals)
            (scope))
          (method Input read_bool bool
            (formals)
            (scope))
          (method Input read_string String
            (formals)
            (scope))
          (method Input eof bool
            (formals)
            (scope))))
      (class Output
        (fields)
        (constructors)
        (methods
          (method Output print_int void
            (formals int)
            (scope))
          (method Output print_bool void
            (formals bool)
            (scope))
          (method Output print_string void
            (formals String)
            (scope))
          (method Output println void
            (formals)
            (scope))))
      (class Main
        (fields)
        (constructors
          (constructor Main 0
            (formals)
            (scope)))
        (methods
          (method Main f int
            (formals int)
            (scope (formal 0 a int) (local 1 x int)))
          (method Main main int
            (formals)
            (scope)))))
    (globals (in Input) (out Output) (err Output)))

  $ liveoakc check examples/lo2-errors/undeclared_read.lo
  examples/lo2-errors/undeclared_read.lo:7: error[E_UNKNOWN_VARIABLE]: variable 'b' is not declared
  [1]

  $ liveoakc check examples/lo2-errors/undeclared_assign.lo
  examples/lo2-errors/undeclared_assign.lo:6: error[E_UNKNOWN_VARIABLE]: variable 'total' is not declared
  [1]

  $ liveoakc check examples/lo2-errors/test_9.lo
  examples/lo2-errors/test_9.lo:10: error[E_UNKNOWN_METHOD]: class 'Main' has no method 'goo'
  [1]

  $ liveoakc check examples/lo2-errors/test_23.lo
  examples/lo2-errors/test_23.lo:9: error[E_UNKNOWN_METHOD]: class 'Main' has no method 'foo'
  [1]

Methods and variables live in separate namespaces.

  $ liveoakc check examples/lo2-errors/method_as_variable.lo
  examples/lo2-errors/method_as_variable.lo:9: error[E_UNKNOWN_VARIABLE]: variable 'seven' is not declared
  [1]

  $ liveoakc check examples/lo2-errors/variable_as_method.lo
  examples/lo2-errors/variable_as_method.lo:7: error[E_UNKNOWN_METHOD]: class 'Main' has no method 'f'
  [1]

Resolution stops before the well-formedness pass has run, so --stop-after
never reaches it:

  $ liveoakc check -stop-after wellformed examples/lo2-errors/undeclared_read.lo

Every LO-4 corpus program checks. Silent success; adding a corpus file
automatically extends this test.

  $ for f in examples/lo4/*.lo; do liveoakc check "$f" || echo "FAIL: $f"; done
