A generator method lowers to an ordinary function whose body suspends. The
entry block is labelled for the generator pass to branch to, and the function
returns the yielded type rather than the generator.

  $ liveoakc loir -lo5 -dump-after lower programs/LO-5/ValidPrograms/test_5_running_total.lo 2>&1 >/dev/null | sed -n '/^func lo.user.Main.acc/,/^}/p'
  func lo.user.Main.acc(ptr this) -> int {
    source acc@17 -> generator (this: Main@17, total: int@18, x: int@18)
    locals int total, int x, int $join0
    temps int t0
  .L.gen.body:     ; entry
    total = 0
    x = 0
    br .L0
  .L0:     ; while condition
    br .L1
  .L1:     ; while body
    suspend total, .L3, -> $join0
  .L3:     ; yield resume
    x = $join0
    t0 = total + x
    total = t0
    br .L0
  .L2:     ; while exit
    ret
  }

A receiving yield names a local for the sent value, which the resume block
copies into the assignment's target; running off the end is completion, so a
generator body may fall through even though its type is not void.

Resuming loads the address the generator carries and calls through it, so no
vtable is involved. A send first refuses a generator that has not started,
since it is suspended at no yield and the value has nowhere to go.

  $ liveoakc loir -lo5 -dump-after lower programs/LO-5/ValidPrograms/test_5_running_total.lo 2>&1 >/dev/null | sed -n '/nullcheck g, "send"/,/^  .L1:/p' | head -8
    nullcheck g, "send"
    t6 = load [g + field(0)]
    t7 = t6 == 0
    cbr t7, .L0, .L1
  .L0:     ; refuse: unstarted
    abort lo_abort_generator_unstarted
  .L1:     ; started
    t8 = load [g + field(2)]

  $ liveoakc loir -lo5 -dump-after lower programs/LO-5/ValidPrograms/test_1_range_sum.lo 2>&1 >/dev/null | grep -c 'suspend'
  1
