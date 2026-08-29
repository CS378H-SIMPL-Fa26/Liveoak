The check pipeline: parse then well-formedness checks.

  $ liveoakc check examples/lo0/kitchen_sink.lo

--dump-after prints the IR after the named pass:

  $ liveoakc check --dump-after=parse examples/lo0/minimal.lo
  === after parse ===
  (program
    (block
      (skip)))

  $ liveoakc check --dump-after=all --dump-after=wellformed examples/lo0/minimal.lo
  === after parse ===
  (program
    (block
      (skip)))
  === after wellformed ===
  (program
    (block
      (skip)))

Dumps are diagnostics and go to stderr; stdout stays reserved for the
compilation artifact:

  $ liveoakc check --dump-after=all examples/lo0/minimal.lo 2>/dev/null

  $ liveoakc check examples/lo0-errors/duplicate_decl.lo
  examples/lo0-errors/duplicate_decl.lo:2: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 1)
  [1]

  $ liveoakc check examples/lo0-errors/duplicate_in_one_decl.lo
  examples/lo0-errors/duplicate_in_one_decl.lo:1: error[E_WELL_FORMEDNESS_OTHER]: variable 'y' is already declared in this scope (line 1)
  [1]

  $ liveoakc check --dump-on-error examples/lo0-errors/duplicate_decl.lo
  === input of failed pass wellformed ===
  (program
    (decl int x y)
    (decl bool x)
    (block
      (skip)))
  examples/lo0-errors/duplicate_decl.lo:2: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 1)
  [1]

  $ liveoakc check --dump-on-error examples/lo0-errors/empty_block.lo
  pass parse failed; its input has no printer
  examples/lo0-errors/empty_block.lo:1: error[E_PARSE_PHASE_OTHER]: a block must contain at least one statement
  [1]

  $ printf 'int x;\n{ bool x; ; }' | liveoakc check -
  <stdin>:2: error[E_WELL_FORMEDNESS_OTHER]: variable 'x' is already declared in this scope (line 1)
  [1]

--stop-after halts the pipeline, so a duplicate is not reached:

  $ liveoakc check --stop-after=parse examples/lo0-errors/duplicate_decl.lo

Plain parse does not run the checks (they are a separate pass):

  $ liveoakc parse examples/lo0-errors/duplicate_decl.lo | head -2
  (program
    (decl int x y)
