The LO-5 interpreter suspends and resumes generators with OCaml effects.

  $ liveoakc interpret -lo5 examples/lo5/range_sum.lo
  [10]

  $ liveoakc interpret -lo5 examples/lo5/running_total.lo
  [8]

  $ liveoakc interpret -lo5 examples/lo5/lazy_effects.lo; echo
  ax1b

  $ liveoakc interpret -lo5 examples/lo5/fibonacci.lo; echo
  made start 0 1 1 2 3 5 8 13 21 34

  $ { liveoakc interpret -lo5 examples/lo5/nested.lo; echo; } | sed 's/ $//'
  3 4 0 1 5 6 3 2 1

Compiled generators still require a state-machine lowering pass.

  $ liveoakc compile -lo5 examples/lo5/range_sum.lo -o range.o 2>&1 | sed 's/^.*error\[/error[/'
  error[E_TYPE_CHECK_OTHER]: generator code generation is not implemented; use interpret -lo5

  $ liveoakc native-asm -lo5 examples/lo5/range_sum.lo 2>&1 | sed 's/^.*error\[/error[/'
  error[E_TYPE_CHECK_OTHER]: generator code generation is not implemented; use interpret -lo5

Generators can transfer control by yielding another task to a dispatcher.

  $ { liveoakc interpret -lo5 examples/lo5/ping_pong.lo; echo; } | sed 's/ $//'
  ping pong ping pong
