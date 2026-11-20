A constructor registers a shadow-stack frame holding `this`, assigns its
formal through `this`, and releases the frame. LOIR initializes String fields
at the allocation site before calling the constructor. Assembly for the class's
descriptor follows: name, pointer offsets, vtable, then the descriptor itself
(name, name length, parent, instance size, pointer offsets and count, vtable
size and address).

  $ cat > counter.lo <<'LO'
  > class Counter(int n; String tag;) [
  >   Counter(int start) { n = start; }
  > ] {
  >   int next() { n = (n + 1); return n; }
  > }
  > class Main() {
  >   int main() { Counter c; c = new Counter(41); return c.next(); }
  > }
  > LO
  $ liveoakc asm counter.lo > counter.s
  $ sed -n '/^lo.ctor.Counter.1:/,/end_function/p' counter.s
  lo.ctor.Counter.1:
    .functype lo.ctor.Counter.1 (i32, i32) -> ()
    .local i32, i32
    global.get __stack_pointer
    i32.const 16
    i32.sub
    local.tee 2
    global.set __stack_pointer
    local.get 2
    i32.const 1
    i32.store 4
    local.get 2
    local.get 0
    i32.store 8
    local.get 2
    call lo_push_frame
    block
    local.get 2
    i32.load 8
    local.get 1
    i32.store 12
    local.get 2
    i32.const 0
    i32.store 8
    br 0
    unreachable
    end_block
    call lo_pop_frame
    local.get 2
    i32.const 16
    i32.add
    global.set __stack_pointer
    end_function
  $ sed -n '/^\.section .rodata.lo.name.Counter/,/^\.size lo.class.Counter/p' counter.s
  .section .rodata.lo.name.Counter,"",@
  .p2align 2
  .type lo.name.Counter,@object
  lo.name.Counter:
    .ascii "Counter"
    .int8 0
  .size lo.name.Counter, 8
  
  .section .rodata.lo.ptrs.Counter,"",@
  .p2align 2
  .type lo.ptrs.Counter,@object
  lo.ptrs.Counter:
    .int32 16
  .size lo.ptrs.Counter, 4
  
  .section .rodata.lo.vtable.Counter,"",@
  .p2align 2
  .type lo.vtable.Counter,@object
  lo.vtable.Counter:
    .int32 lo.user.Counter.next
  .size lo.vtable.Counter, 4
  
  .section .rodata.lo.class.Counter,"",@
  .p2align 2
  .type lo.class.Counter,@object
  lo.class.Counter:
    .int32 lo.name.Counter
    .int32 7
    .int32 0
    .int32 20
    .int32 lo.ptrs.Counter
    .int32 1
    .int32 1
    .int32 lo.vtable.Counter
  .size lo.class.Counter, 32

`new` evaluates the actuals, allocates, initializes String fields, runs the
constructor, and yields the object. The call that follows parks its receiver in a root, checks it for null once the
actuals are in, and dispatches through the descriptor's vtable. The return
leaves its value in a local and branches out of the body block; the value is
pushed after the frame is released.

  $ sed -n '/^lo.user.Main.main:/,/end_function/p' counter.s | sed -n '/lo.class.Counter/,$p'
    i32.const lo.class.Counter
    call lo_alloc
    i32.store 16
    local.get 5
    i32.load 16
    i32.const LO_EMPTY_STRING
    i32.store 16
    local.get 5
    i32.const 0
    i32.store 8
    local.get 5
    i32.const 0
    i32.store 12
    local.get 5
    i32.load 16
    i32.const 41
    call lo.ctor.Counter.1
    local.get 5
    local.get 5
    i32.load 16
    i32.store 12
    local.get 5
    i32.const 0
    i32.store 8
    local.get 5
    i32.const 0
    i32.store 16
    local.get 5
    i32.load 12
    i32.eqz
    if
    i32.const .L.str.6e657874
    i32.const 4
    call lo_abort_null_receiver
    unreachable
    end_if
    local.get 5
    i32.load 12
    i32.load 0
    local.set 2
    local.get 2
    i32.load 28
    local.set 3
    local.get 3
    i32.load 0
    local.set 4
    local.get 5
    i32.const 0
    i32.store 8
    local.get 5
    i32.const 0
    i32.store 16
    local.get 5
    i32.load 12
    local.get 4
    call_indirect (i32) -> (i32)
    local.set 1
    local.get 5
    i32.const 0
    i32.store 8
    local.get 5
    i32.const 0
    i32.store 12
    local.get 5
    i32.const 0
    i32.store 16
    local.get 1
    local.set 6
    br 0
    unreachable
    end_block
    call lo_pop_frame
    local.get 5
    i32.const 32
    i32.add
    global.set __stack_pointer
    local.get 6
    end_function

The entry point initializes the runtime, registers the preamble and pooled
literal objects with the GC verifier, then hands over to `lo.start`, a framed function that constructs `Main` and returns what
`main` returns.

  $ sed -n '/^lo_entry:/,/end_function/p' counter.s
  lo_entry:
    .functype lo_entry () -> (i32)
    call lo_runtime_init
    i32.const lo.preamble.in
    call lo_gc_register_static
    i32.const lo.preamble.out
    call lo_gc_register_static
    i32.const lo.preamble.err
    call lo_gc_register_static
    i32.const .L.str.6e657874.object
    call lo_gc_register_static
    call lo.start
    end_function

A compile error stops before any assembly is written.

  $ echo 'class Main() { int main() { return x; } }' | liveoakc asm
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'x' is not declared
  [1]

LO-4 slots come from the layout pass (layout.t shows them); the back end
names each slot's implementation, and a descriptor points at its superclass
and its vtable.

  $ liveoakc asm examples/lo4/test_8_vtable_dispatch_polymorphic.lo | sed -n '/^lo.vtable.Dog:/,/^.size lo.vtable.Dog/p'
  lo.vtable.Dog:
    .int32 lo.user.Dog.speak
  .size lo.vtable.Dog, 4
  $ liveoakc asm examples/lo4/test_8_vtable_dispatch_polymorphic.lo | sed -n '/^lo.class.Dog:/,/^.size lo.class.Dog/p' | grep -E '\.int32 lo\.(class|vtable)\.'
    .int32 lo.class.Animal
    .int32 lo.vtable.Dog

`super` calls are statically dispatched to the method resolved by the typed
AST, rather than making an indirect vtable call.

  $ liveoakc asm examples/lo4/test_2_super_method_basic.lo | sed -n '/^lo.user.Dog.compute_age:/,/end_function/p' | grep 'call'
    call lo_push_frame
    call lo.user.Animal.compute_age
    call lo_pop_frame

Downcasts and `instanceof` call their respective runtime helpers.

  $ liveoakc asm examples/lo4/test_1_cast_failure.lo | grep -E '^\.functype lo_(cast_check|instanceof)|^  call lo_cast_check$'
  .functype lo_cast_check (i32, i32) -> (i32)
  .functype lo_instanceof (i32, i32) -> (i32)
    call lo_cast_check
  $ liveoakc asm examples/lo4/test_10_instanceof_unrelated_classes.lo | grep '^  call lo_instanceof$'
    call lo_instanceof

Wasm uses the shared lowering pass and honors its pipeline controls.

  $ liveoakc asm -dump-after lower counter.lo > /dev/null 2> lower.dump
  $ head -n 1 lower.dump
  === after lower ===
  $ liveoakc asm -stop-after lower counter.lo > stopped.s
  $ test ! -s stopped.s
