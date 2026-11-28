The LO-5 interpreter suspends and resumes generators with OCaml effects.

  $ liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_1_range_sum.lo
  [10]

  $ liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_5_running_total.lo
  [8]

  $ liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_2_lazy_effects.lo; echo
  ax1b

  $ liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_3_fibonacci.lo; echo
  made start 0 1 1 2 3 5 8 13 21 34

  $ { liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_6_nested.lo; echo; } | sed 's/ $//'
  3 4 0 1 5 6 3 2 1

The generator pass runs between lowering and both backends, so a generator now
reaches assembly on each target: the generator's descriptor, the factory under
the method's own symbol, and the resume function whose address each generator
carries.

  $ liveoakc native-asm -lo5 programs/LO-5/ValidPrograms/test_1_range_sum.lo | grep -c 'lo.gen.Main.range.resume'
  25

  $ liveoakc asm -lo5 programs/LO-5/ValidPrograms/test_1_range_sum.lo | grep -c 'lo.gen.Main.range.resume'
  7

A value that is still needed after a suspension survives it, pointers included.

  $ liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_7_pointer_liveness.lo; echo
  aabc

The three illegal resumptions abort with their documented status.

  $ liveoakc interpret -lo5 programs/LO-5/RuntimeAbortPrograms/test_1_abort_exhausted.lo
  generator is exhausted
  [103]

  $ liveoakc interpret -lo5 programs/LO-5/RuntimeAbortPrograms/test_2_abort_reentered.lo
  generator is already running
  [104]

  $ liveoakc interpret -lo5 programs/LO-5/RuntimeAbortPrograms/test_3_abort_unstarted.lo
  cannot send to an unstarted generator
  [105]

next sends the input type's default, so a String receive target gets the empty
string.

  $ liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_8_next_default.lo
  [|]
  [7]

send evaluates its argument before it checks the receiver, as a method call
does.

  $ liveoakc interpret -lo5 programs/LO-5/RuntimeAbortPrograms/test_4_send_null_order.lo
  flo_abort_null_receiver: cannot dispatch send
  [102]

Generators can transfer control by yielding another task to a dispatcher.

  $ { liveoakc interpret -lo5 programs/LO-5/ValidPrograms/test_4_ping_pong.lo; echo; } | sed 's/ $//'
  ping pong ping pong
