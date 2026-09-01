The check pipeline: parse then well-formedness checks.

  $ liveoakc check examples/lo0/kitchen_sink.lo

--dump-after prints the IR after the named pass:

  $ liveoakc check --dump-after=parse examples/lo0/minimal.lo
  === after parse ===
  (program
    (method int main (formals)
      (block
        (return (int 0)))))

  $ liveoakc check --dump-after=all --dump-after=wellformed examples/lo0/minimal.lo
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

Dumps are diagnostics and go to stderr; stdout stays reserved for the
compilation artifact:

  $ liveoakc check --dump-after=all examples/lo0/minimal.lo 2>/dev/null

  $ liveoakc check examples/lo0-errors/duplicate_decl.lo
  examples/lo0-errors/duplicate_decl.lo:3: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 2)
  [1]

  $ liveoakc check examples/lo0-errors/duplicate_in_one_decl.lo
  examples/lo0-errors/duplicate_in_one_decl.lo:2: error[E_WELL_FORMEDNESS_OTHER]: variable 'y' is already declared in this scope (line 2)
  [1]

  $ liveoakc check --dump-on-error examples/lo0-errors/duplicate_decl.lo
  === input of failed pass wellformed ===
  (program
    (method int main (formals)
      (block
        (decl int x y)
        (decl bool x)
        (skip))))
  examples/lo0-errors/duplicate_decl.lo:3: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 2)
  [1]

  $ liveoakc check --dump-on-error examples/lo0-errors/empty_block.lo
  pass parse failed; its input has no printer
  examples/lo0-errors/empty_block.lo:1: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ printf 'int main() {\nint x;\nbool x; ; }' | liveoakc check -
  <stdin>:3: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 2)
  [1]

well-formedness. A break needs an enclosing while; an if alone is not
a loop, but a break in an if inside a while is fine.

  $ liveoakc check examples/lo1/control_flow.lo

  $ liveoakc check examples/lo1/nested_loops.lo

  $ liveoakc check examples/lo1-errors/break_outside_loop.lo
  examples/lo1-errors/break_outside_loop.lo:4: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

  $ liveoakc check examples/lo1-errors/break_in_if.lo
  examples/lo1-errors/break_in_if.lo:5: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

  $ liveoakc check examples/lo1-errors/nested_duplicate_decl.lo
  examples/lo1-errors/nested_duplicate_decl.lo:5: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 3)
  [1]

--stop-after halts the pipeline, so a duplicate is not reached:

  $ liveoakc check --stop-after=parse examples/lo0-errors/duplicate_decl.lo

Plain parse does not run the checks (they are a separate pass):

  $ liveoakc parse examples/lo0-errors/duplicate_decl.lo | head -2
  (program
    (method int main (formals)

The whole LO-2 valid corpus parses and passes well-formedness. We should automate this better.

  $ for f in examples/lo2/*.lo; do liveoakc check "$f" || echo "FAIL: $f"; done

  $ liveoakc check examples/lo2-errors/test_30_break_outside_loop.lo
  examples/lo2-errors/test_30_break_outside_loop.lo:11: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

Method names are distinct across the program, and a local
may not redeclare a formal, even from a nested block.

  $ liveoakc check examples/lo2-errors/duplicate_method.lo
  examples/lo2-errors/duplicate_method.lo:7: error[E_DUPLICATE_METHOD]: method 'twice' is already declared (line 3)
  [1]

  $ liveoakc check examples/lo2-errors/local_shadows_formal.lo
  examples/lo2-errors/local_shadows_formal.lo:5: error[E_LOCAL_SHADOWS_FORMAL]: variable 'hi' redeclares a formal parameter (line 3)
  [1]

Formals live in the callee's namespace only: two methods may reuse a name.

  $ printf 'int f(int a) { return a; }\nint g(int a) { return a; }' | liveoakc check -
