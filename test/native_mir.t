Instruction selection regrows each LOIR block into trees, folding every
temporary read once into its reader, and tiles them by maximal munch. A move's
value is computed straight into its destination, so an update of a variable is
one two-address instruction; a compare feeding a branch leaves flags, and one
feeding a value is materialized with setcc.

  $ cat > loop.lo <<'LO'
  > class Main() {
  >   int main() {
  >     int i;
  >     int n;
  >     i = 0;
  >     n = 0;
  >     while ((i < 10)) { n = (n + i); i = (i + 1); }
  >     return n;
  >   }
  > }
  > LO
  $ liveoakc native-mir loop.lo | sed -n '/func lo.user.Main.main/,/^}/p'
  func lo.user.Main.main(%this.0) -> int {
  lo.user.Main.main:
    mov %i.1, 0
    mov %n.2, 0
    mov %i.1, 0
    mov %n.2, 0
    jmp .L0
  .L0:
    cmp %i.1, 10
    jl .L1 else .L2
  .L1:
    add %n.2, %n.2, %i.1
    add %i.1, %i.1, 1
    jmp .L0
  .L2:
    ret %n.2
  }

A field update is a load, an add with an immediate, and a store, the field's
address folded into both memory operands.

  $ cat > field.lo <<'LO'
  > class Counter(int count;) [ Counter() { count = 0; } ] {
  >   void bump() { count = (count + 1); }
  > }
  > class Main() { int main() { (new Counter()).bump(); return 0; } }
  > LO
  $ liveoakc native-mir field.lo | sed -n '/func lo.user.Counter.bump/,/^}/p'
  func lo.user.Counter.bump(%this.0) -> void {
  lo.user.Counter.bump:
    mov %t.1, [%this.0+16]
    add %t.2, %t.1, 1
    mov int [%this.0+16], %t.2
    ret
  }

A compare's consumer decides its translation: a branch reads the flags, a
value takes setcc. A constant divisor is put in a register for the guarded
division, and a compare against a load uses the memory operand.

  $ cat > compare.lo <<'LO'
  > class Box(int limit;) [ Box() { limit = 3; } ] {
  >   bool over(int n) { return (n > limit); }
  >   int half(int n) {
  >     if (((n % 2) = 0)) { return (n / 2); } else { return ((! (n < 0)) ? 1 : 0); }
  >   }
  > }
  > class Main() { int main() { return 0; } }
  > LO
  $ liveoakc native-mir compare.lo | sed -n '/func lo.user.Box.over/,/^}/p;/func lo.user.Box.half/,/^}/p'
  func lo.user.Box.over(%this.0, %n.1) -> bool {
  lo.user.Box.over:
    cmp %n.1, [%this.0+16]
    setg %t.2
    ret %t.2
  }
  func lo.user.Box.half(%this.0, %n.1) -> int {
  lo.user.Box.half:
    mov %t.2, 2
    rem %t.3, %n.1, %t.2
    cmp %t.3, 0
    je .L0 else .L1
  .L0:
    mov %t.4, 2
    div %t.5, %n.1, %t.4
    ret %t.5
  .L1:
    cmp %n.1, 0
    jl .L4 else .L3
  .L3:
    mov %$join0.6, 1
    jmp .L5
  .L4:
    mov %$join0.6, 0
    jmp .L5
  .L5:
    ret %$join0.6
  }

Selection and emission are the pipeline's select and x86 passes. The x86 dump
is the assembly native-asm writes, and -stop-after select writes none:

  $ liveoakc native-asm -dump-after x86 examples/lo0/minimal.lo 2>&1 >/dev/null | sed -n '1p;/^lo.user.Main.main:/,/^.size lo.user.Main.main/p'
  === after x86 ===
  lo.user.Main.main:
    push rbp
    mov rbp, rsp
    sub rsp, 32
    lea rax, [rbp-32]
    mov QWORD PTR [rax], 0
    mov DWORD PTR [rax+8], 1
    mov QWORD PTR [rbp-16], 0
    mov QWORD PTR [rbp-16], rdi
    lea rdi, [rbp-32]
    call lo_push_frame
  .Lf0_lo_user_Main_main_lo_user_Main_main:
    mov DWORD PTR [rbp-8], 0
  .Lf0_lo_user_Main_main_epilogue:
    call lo_pop_frame
    mov eax, DWORD PTR [rbp-8]
    leave
    ret
  .size lo.user.Main.main, .-lo.user.Main.main

  $ liveoakc native-asm -stop-after select examples/lo0/minimal.lo
