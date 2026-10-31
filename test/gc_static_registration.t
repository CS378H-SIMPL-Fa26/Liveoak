Register immortal objects after init and before user allocations. Native literals
are StringObjects; WASM literal bytes are copied into managed strings instead.

  $ echo 'class Main() { int main() { out.print_string("sentinel"); return 0; } }' > statics.lo
  $ liveoakc native-asm statics.lo > statics.s
  $ sed -n '/^main:/,/call lo.start/p' statics.s | grep -E 'call lo_runtime_init|lea rdi|call lo_gc_register_static|call lo.start'
    call lo_runtime_init
    lea rdi, [rip+lo.preamble.in]
    call lo_gc_register_static
    lea rdi, [rip+lo.preamble.out]
    call lo_gc_register_static
    lea rdi, [rip+lo.preamble.err]
    call lo_gc_register_static
    lea rdi, [rip+.Llo_string_0]
    call lo_gc_register_static
    lea rdi, [rip+.Llo_string_1]
    call lo_gc_register_static
    call lo.start
