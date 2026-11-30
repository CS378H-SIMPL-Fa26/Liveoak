The generator pass replaces a generator body with a class whose objects hold
the state, a factory and a resume function. Only a variable that is live where
some resume lands gets a field: `range` reads neither the receiver nor its
receive var after a suspension, so neither is kept.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_1_range_sum.lo | sed -n '/^class lo.gen/,/^}/p'
  class lo.gen.Main.range {
    fields int lo.gen.Main.range.$state: int, int lo.gen.Main.range.$pc: int, addr lo.gen.Main.range.$resume: int, int lo.gen.Main.range.lo: int, int lo.gen.Main.range.hi: int, int lo.gen.Main.range.i: int
  }

A pointer that is live across a suspension keeps its field, and with it the
write barrier on each save and the null-release at completion.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_7_pointer_liveness.lo | sed -n '/^class lo.gen/,/^}/p'
  class lo.gen.Main.pieces {
    fields int lo.gen.Main.pieces.$state: int, int lo.gen.Main.pieces.$pc: int, addr lo.gen.Main.pieces.$resume: int, ptr lo.gen.Main.pieces.this: Main, ptr lo.gen.Main.pieces.part: String
  }

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_7_pointer_liveness.lo | grep -c 'lo_gc_write_barrier'
  6

A suspension nulls the pointer fields its landing does not need, so a list the
body dropped is not kept alive by a field written at an earlier yield.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_15_dead_pointer_release.lo | sed -n '/resume(ptr .gen/,/^}/p' | sed -n '/^\.L0:/,/^  ret/p'
  .L0:     ; yield resume
    nullcheck this, "length"
    t5 = load [this + descriptor]
    t6 = load [t5 + vtable]
    t7 = load [t6 + vtable_slot(2)]
    t4 = call_indirect t7, this, list
    n = t4
    list = null
    t8 = n / 1000
    call lo_gc_write_barrier, $gen, field(3), null
    call lo_gc_write_barrier, $gen, field(4), null
    store [$gen + field(1)], 2
    store [$gen + field(0)], 1
    ret t8

The original method keeps its symbol and vtable slot, so dispatch and
overriding are unchanged; it now allocates the generator and stores the
formals that survive a suspension. State and pc start at zero, which reads as Fresh at pc zero, and the
locals stay zeroed because the body's entry block assigns their defaults on the
first resume.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_1_range_sum.lo | sed -n '/^func lo.user.Main.range/,/^}/p'
  func lo.user.Main.range(ptr this, int lo, int hi) -> ptr {
    source range@19 -> generator (this: Main@19, lo: int@19, hi: int@19)
    temps ptr t0
  lo.user.Main.range:     ; entry
    t0 = call lo_alloc, @lo.class.lo.gen.Main.range
    store [t0 + field(2)], @lo.gen.Main.range.resume
    store [t0 + field(3)], lo
    store [t0 + field(4)], hi
    ret t0
  }

The resume function holds the original blocks. Its prologue rejects an
exhausted generator with 103 and a re-entered one with 104, claims the
generator, restores the fields every suspension's continuation needs, and
branches on the saved pc; a point that needs more loads it on the way, as pc
zero does with `lo`. Each suspension stores only what its own continuation
needs, writes its pc, and returns the yielded value, and falling off the end
becomes completion: Done, every pointer field nulled, and the yielded type's
default.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_1_range_sum.lo | sed -n '/resume(ptr .gen/,/^}/p'
  func lo.gen.Main.range.resume(ptr $gen, int $input) -> int {
    locals ptr this, int lo, int hi, int i
    temps bool t0, int t1, int t2, bool t3, int t4, bool t5, int t6, int t7, int t8, int t9
  lo.gen.Main.range.resume:     ; entry
    t2 = load [$gen + field(0)]
    t3 = t2 < 2
    cbr t3, .L.gen.claim, .L.gen.refuse
  .L.gen.refuse:     ; refuse it
    t4 = load [$gen + field(0)]
    t5 = t4 == 3
    cbr t5, .L.gen.abort_exhausted, .L.gen.abort_reentered
  .L.gen.abort_exhausted:     ; refuse: exhausted
    abort lo_abort_generator_exhausted
  .L.gen.abort_reentered:     ; refuse: re-entered
    abort lo_abort_generator_running
  .L.gen.claim:     ; claim it
    store [$gen + field(0)], 2
    br .L.gen.restore
  .L.gen.restore:     ; restore
    t6 = load [$gen + field(4)]
    hi = t6
    t7 = load [$gen + field(5)]
    i = t7
    br .L.gen.dispatch
  .L.gen.dispatch:     ; which point?
    t8 = load [$gen + field(1)]
    switch t8, [.L.gen.resume.0, .L3], .L3
  .L.gen.resume.0:     ; resume here
    t9 = load [$gen + field(3)]
    lo = t9
    br .L.gen.body
  .L.gen.body:     ; entry
    i = 0
    i = lo
    br .L0
  .L0:     ; while condition
    t0 = i < hi
    cbr t0, .L1, .L2
  .L1:     ; while body
    store [$gen + field(5)], i
    store [$gen + field(1)], 1
    store [$gen + field(0)], 1
    ret i
  .L3:     ; yield resume
    t1 = i + 1
    i = t1
    br .L0
  .L2:     ; while exit
    store [$gen + field(0)], 3
    ret 0
  }

A coroutine's resume takes the sent value in its second parameter, and the
block that resumes its suspension copies it into the receive variable.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_5_running_total.lo | sed -n '/resume(ptr .gen/,/^}/p'
  func lo.gen.Main.acc.resume(ptr $gen, int $input) -> int {
    locals ptr this, int total, int x, int $join0
    temps int t0, int t1, bool t2, int t3, bool t4, int t5, int t6
  lo.gen.Main.acc.resume:     ; entry
    t1 = load [$gen + field(0)]
    t2 = t1 < 2
    cbr t2, .L.gen.claim, .L.gen.refuse
  .L.gen.refuse:     ; refuse it
    t3 = load [$gen + field(0)]
    t4 = t3 == 3
    cbr t4, .L.gen.abort_exhausted, .L.gen.abort_reentered
  .L.gen.abort_exhausted:     ; refuse: exhausted
    abort lo_abort_generator_exhausted
  .L.gen.abort_reentered:     ; refuse: re-entered
    abort lo_abort_generator_running
  .L.gen.claim:     ; claim it
    store [$gen + field(0)], 2
    br .L.gen.restore
  .L.gen.restore:     ; restore
    t5 = load [$gen + field(3)]
    total = t5
    br .L.gen.dispatch
  .L.gen.dispatch:     ; which point?
    t6 = load [$gen + field(1)]
    switch t6, [.L.gen.body, .L.gen.resume.1], .L.gen.resume.1
  .L.gen.resume.1:     ; resume here
    $join0 = $input
    br .L3
  .L.gen.body:     ; entry
    total = 0
    x = 0
    br .L0
  .L0:     ; while condition
    br .L1
  .L1:     ; while body
    store [$gen + field(3)], total
    store [$gen + field(1)], 1
    store [$gen + field(0)], 1
    ret total
  .L3:     ; yield resume
    x = $join0
    t0 = total + x
    total = t0
    br .L0
  .L2:     ; while exit
    store [$gen + field(0)], 3
    ret 0
  }

The factory's debug information names the receiver and formals alone, as the
dump above shows: the body's locals belong to the resume function, so a debug
build has no location to give them in the factory.

  $ liveoakc native-asm -lo5 -g programs/LO-5/ValidPrograms/test_1_range_sum.lo > /dev/null

next delivers the input type's default; for a String that is the runtime's
empty string, not zero.

  $ liveoakc loir -lo5 programs/LO-5/ValidPrograms/test_8_next_default.lo | grep 'call_indirect t., g'
    t5 = call_indirect t4, g, @LO_EMPTY_STRING
    t7 = call_indirect t6, g, @LO_EMPTY_STRING

Like a method call, send checks its receiver only once the argument has been
evaluated: the dispatch of [f] comes first.

  $ liveoakc loir -lo5 programs/LO-5/RuntimeAbortPrograms/test_4_send_null_order.lo | grep nullcheck
    nullcheck this, "f"
    nullcheck g, "send"

The saved pc picks the resume point through one switch, which Wasm emits as a
single br_table over the generator's thirteen points.

  $ liveoakc asm -lo5 programs/LO-5/ValidPrograms/test_12_many_yields.lo | grep br_table
    br_table {12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 0}
