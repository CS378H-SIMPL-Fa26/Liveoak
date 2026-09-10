An integer return and the runtime entry sequence. Omit the shared helper
definitions so the expected output focuses on the generated program.

  $ echo 'int main() { return 42; }' | liveoakc asm > integer.s
  $ sed -n '/^lo.user.main:/,$p' integer.s
  lo.user.main:
    .functype lo.user.main () -> (i32)
    i32.const 42
    return
    unreachable
    end_function
  
  .section .text.lo_entry,"",@
  .globl lo_entry
  .type lo_entry,@function
  lo_entry:
    .functype lo_entry () -> (i32)
    .local i32
    call lo_runtime_init
    call lo.user.main
    local.set 0
    call lo_runtime_shutdown
    local.get 0
    end_function

A string literal passes its data address and byte length to the runtime,
then stores the returned object pointer in a local.

  $ echo 'int main() { String s; s = "hi"; return 0; }' | liveoakc asm > string.s
  $ sed -n '/^lo.user.main:/,$p' string.s
  lo.user.main:
    .functype lo.user.main () -> (i32)
    .local i32
    i32.const .L.data.0
    i32.const 2
    call lo_string_new
    local.set 0
    i32.const 0
    return
    unreachable
    end_function
  
  .section .text.lo_entry,"",@
  .globl lo_entry
  .type lo_entry,@function
  lo_entry:
    .functype lo_entry () -> (i32)
    .local i32
    call lo_runtime_init
    call lo.user.main
    local.set 0
    call lo_runtime_shutdown
    local.get 0
    end_function
  
  .section .rodata..L.data.0,"",@
  .type .L.data.0,@object
  .L.data.0:
    .int8 104
    .int8 105
  .size .L.data.0, 2
