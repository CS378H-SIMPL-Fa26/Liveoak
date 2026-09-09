The check pipeline: parse then well-formedness checks.

  $ liveoakc check -lo2 examples/lo0/kitchen_sink.lo

--dump-after prints the IR after the named pass:

  $ liveoakc check -lo2 -dump-after parse examples/lo0/minimal.lo
  === after parse ===
  (program
    (method int main (formals)
      (block
        (return (int 0)))))

  $ liveoakc check -lo2 -dump-after all -dump-after wellformed examples/lo0/minimal.lo
  === after parse ===
  (program
    (method int main (formals)
      (block
        (return (int 0)))))
  === after wellformed ===
  (program
    (method int main (formals)
      (block
        (return (int 0)))))
  === after resolve ===
  (symtab
    (functions
      (function main () int))
    (scopes
      (scope main)))
  === after typecheck ===
  (program
    (method int main (formals)
      (locals)
      (block
        (return (typed int (int 0))))))
  === after entrypoint ===
  (program
    (method int main (formals)
      (locals)
      (block
        (return (typed int (int 0))))))

Dumps are diagnostics and go to stderr; stdout stays reserved for the
compilation artifact:

  $ liveoakc check -lo2 -dump-after all examples/lo0/minimal.lo 2>/dev/null

  $ liveoakc check -lo2 examples/lo0-errors/duplicate_decl.lo
  examples/lo0-errors/duplicate_decl.lo:3: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 2)
  [1]

  $ liveoakc check -lo2 examples/lo0-errors/duplicate_in_one_decl.lo
  examples/lo0-errors/duplicate_in_one_decl.lo:2: error[E_DUPLICATE_LOCAL]: variable 'y' is already declared in this scope (line 2)
  [1]

  $ liveoakc check -lo2 -dump-on-error examples/lo0-errors/duplicate_decl.lo
  === input of failed pass wellformed ===
  (program
    (method int main (formals)
      (block
        (decl int x y)
        (decl bool x)
        (skip))))
  examples/lo0-errors/duplicate_decl.lo:3: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 2)
  [1]

  $ liveoakc check -lo2 -dump-on-error examples/lo0-errors/empty_block.lo
  pass parse failed; its input has no printer
  examples/lo0-errors/empty_block.lo:1: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ printf 'int main() {\nint x;\nbool x; ; }' | liveoakc check -lo2 -
  <stdin>:3: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 2)
  [1]

well-formedness. A break needs an enclosing while; an if alone is not
a loop, but a break in an if inside a while is fine.

  $ liveoakc check -lo2 examples/lo1/control_flow.lo

  $ liveoakc check -lo2 examples/lo1/nested_loops.lo

  $ liveoakc check -lo2 examples/lo1-errors/break_outside_loop.lo
  examples/lo1-errors/break_outside_loop.lo:4: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

  $ liveoakc check -lo2 examples/lo1-errors/break_in_if.lo
  examples/lo1-errors/break_in_if.lo:5: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

  $ liveoakc check -lo2 examples/lo1-errors/duplicate_in_each_arm.lo
  examples/lo1-errors/duplicate_in_each_arm.lo:10: error[E_DUPLICATE_LOCAL]: variable 't' is already declared in this scope (line 7)
  [1]

  $ liveoakc check -lo2 examples/lo1-errors/nested_duplicate_decl.lo
  examples/lo1-errors/nested_duplicate_decl.lo:5: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 3)
  [1]

A return in only one branch is insufficient. The program must be rejected
before the interpreter can reach the end of the method and violate its typed-AST
invariant.

  $ liveoakc interpret -lo2 examples/lo2-errors/missing_return.lo
  examples/lo2-errors/missing_return.lo:2: error[E_RETURN_MISSING]: method 'main' can reach the end of its body without returning
  [1]

--stop-after halts the pipeline, so a duplicate is not reached:

  $ liveoakc check -lo2 -stop-after parse examples/lo0-errors/duplicate_decl.lo

Plain parse does not run the checks (they are a separate pass):

  $ liveoakc parse -lo2 examples/lo0-errors/duplicate_decl.lo | head -2
  (program
    (method int main (formals)

The whole LO-2 valid corpus parses and passes well-formedness. We should automate this better.

  $ for f in examples/lo2/*.lo; do liveoakc check -lo2 "$f" || echo "FAIL: $f"; done

  $ liveoakc check -lo2 examples/lo2-errors/test_30_break_outside_loop.lo
  examples/lo2-errors/test_30_break_outside_loop.lo:11: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

Method names are distinct across the program, and a local
may not redeclare a formal, even from a nested block.

  $ liveoakc check -lo2 examples/lo2-errors/duplicate_method.lo
  examples/lo2-errors/duplicate_method.lo:7: error[E_DUPLICATE_METHOD]: method 'twice' is already declared (line 3)
  [1]

  $ liveoakc check -lo2 examples/lo2-errors/local_shadows_formal.lo
  examples/lo2-errors/local_shadows_formal.lo:5: error[E_LOCAL_SHADOWS_FORMAL]: variable 'hi' redeclares a formal parameter (line 3)
  [1]

Formals live in the callee's namespace only: two methods may reuse a name.

  $ printf 'int f(int a) { return a; }\nint g(int a) { return a; }\nint main() { return 0; }' | liveoakc check -lo2 -

Name resolution binds every use to a formal or local and every call to a
declared method.

  $ liveoakc check -lo2 -dump-after resolve examples/lo2/use_before_def.lo
  === after resolve ===
  (symtab
    (functions
      (function main () int)
      (function isEven (int) int)
      (function isOdd (int) int))
    (scopes
      (scope main)
      (scope isEven (formal 0 n int))
      (scope isOdd (formal 0 n int))))

A block-local hoists to the body: it is a slot of the body's scope and is
readable after its block closes.

  $ liveoakc check -lo2 -dump-after resolve examples/lo2/use_before_decl.lo
  === after resolve ===
  (symtab
    (functions
      (function main () int))
    (scopes
      (scope main (local 0 b bool) (local 1 t int))))

  $ liveoakc check -lo2 -dump-after resolve examples/lo2/block_local_after_block.lo
  === after resolve ===
  (symtab
    (functions
      (function main () int))
    (scopes
      (scope main (local 0 b bool) (local 1 t int))))

Formals and locals share one frame: locals are numbered after the formals.

  $ printf 'int f(int a) { int x; x = a; return x; }\nint main() { return f(1); }' | liveoakc check -lo2 -dump-after resolve -
  === after resolve ===
  (symtab
    (functions
      (function f (int) int)
      (function main () int))
    (scopes
      (scope f (formal 0 a int) (local 1 x int))
      (scope main)))

  $ liveoakc check -lo2 examples/lo2-errors/undeclared_read.lo
  examples/lo2-errors/undeclared_read.lo:6: error[E_UNKNOWN_VARIABLE]: variable 'b' is not declared
  [1]

  $ liveoakc check -lo2 examples/lo2-errors/undeclared_assign.lo
  examples/lo2-errors/undeclared_assign.lo:5: error[E_UNKNOWN_VARIABLE]: variable 'total' is not declared
  [1]

  $ liveoakc check -lo2 examples/lo2-errors/test_9.lo
  examples/lo2-errors/test_9.lo:9: error[E_UNKNOWN_METHOD]: method 'goo' is not declared
  [1]

  $ liveoakc check -lo2 examples/lo2-errors/test_23.lo
  examples/lo2-errors/test_23.lo:8: error[E_UNKNOWN_METHOD]: method 'foo' is not declared
  [1]

Methods and variables live in separate namespaces.

  $ liveoakc check -lo2 examples/lo2-errors/method_as_variable.lo
  examples/lo2-errors/method_as_variable.lo:8: error[E_UNKNOWN_VARIABLE]: variable 'seven' is not declared
  [1]

  $ liveoakc check -lo2 examples/lo2-errors/variable_as_method.lo
  examples/lo2-errors/variable_as_method.lo:6: error[E_UNKNOWN_METHOD]: method 'f' is not declared
  [1]

Resolution stops before the well-formedness pass has run, so --stop-after
never reaches it:

  $ liveoakc check -lo2 -stop-after wellformed examples/lo2-errors/undeclared_read.lo
