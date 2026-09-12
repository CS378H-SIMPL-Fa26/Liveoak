(* What the generated code assumes of its surroundings: the runtime entry
   points wasm-ld resolves against the archive, the host's stderr import,
   the linker's stack pointer, and the helpers that make LO's total integer
   division out of wasm's partial one. *)

open Asm

let declarations =
  [
    functype "lo_runtime_init" ~params:0 ~results:0;
    functype "lo_runtime_shutdown" ~params:0 ~results:0;
    functype "lo_alloc" ~params:1 ~results:1;
    functype "lo_push_frame" ~params:1 ~results:0;
    functype "lo_pop_frame" ~params:0 ~results:0;
    functype "lo_gc_write_barrier" ~params:3 ~results:0;
    functype "lo_abort_null_receiver" ~params:2 ~results:0;
    functype "lo_string_new" ~params:2 ~results:1;
    functype "lo_string_concat" ~params:2 ~results:1;
    functype "lo_string_repeat" ~params:2 ~results:1;
    functype "lo_string_compare" ~params:2 ~results:1;
    functype "lo_string_reverse" ~params:1 ~results:1;
    functype "lo_print_int" ~params:1 ~results:0;
    functype "lo_print_bool" ~params:1 ~results:0;
    functype "lo_print_string" ~params:1 ~results:0;
    functype "lo_println" ~params:0 ~results:0;
    functype "lo_read_int" ~params:0 ~results:1;
    functype "lo_read_bool" ~params:0 ~results:1;
    functype "lo_read_string" ~params:0 ~results:1;
    functype "lo_eof" ~params:0 ~results:1;
    functype "host_write_stderr" ~params:2 ~results:0;
    ".import_module host_write_stderr, host";
    ".import_name host_write_stderr, host_write_stderr";
    ".globaltype __stack_pointer, i32";
    functype "lo.idiv" ~params:2 ~results:1;
    functype "lo.imod" ~params:2 ~results:1;
  ]

(* LiveOak division returns -1 for a zero divisor and wraps INT_MIN / -1.
   Remainder needs only the zero-divisor override: x % 0 returns x. *)
let integer_helpers =
  {|
.section .text.lo.idiv,"",@
.type lo.idiv,@function
lo.idiv:
  .functype lo.idiv (i32, i32) -> (i32)
  local.get 1
  i32.eqz
  if i32
  i32.const -1
  else
  local.get 0
  i32.const -2147483648
  i32.eq
  local.get 1
  i32.const -1
  i32.eq
  i32.and
  if i32
  local.get 0
  else
  local.get 0
  local.get 1
  i32.div_s
  end_if
  end_if
  end_function

.section .text.lo.imod,"",@
.type lo.imod,@function
lo.imod:
  .functype lo.imod (i32, i32) -> (i32)
  local.get 1
  i32.eqz
  if i32
  local.get 0
  else
  local.get 0
  local.get 1
  i32.rem_s
  end_if
  end_function
|}
