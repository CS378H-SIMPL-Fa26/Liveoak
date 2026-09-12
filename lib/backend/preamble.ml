(* The pre-bound names: `in`, `out` and `err` are static objects outside the
   collected heap, instances of the preamble classes. `err` reaches stderr
   through the host import, which takes bytes, so it brings its own integer
   formatter. *)

open Asm

let data =
  data_block ~section:"data" (Abi.global_symbol In) ~size:Abi.header_size
    (int32s [ Abi.class_symbol "Input"; "0"; "0" ])
  ^ data_block ~section:"data" (Abi.global_symbol Out)
      ~size:(Abi.header_size + 4)
      (int32s [ Abi.class_symbol "Output"; "0"; "0"; "0" ])
  ^ data_block ~section:"data" (Abi.global_symbol Err)
      ~size:(Abi.header_size + 4)
      (int32s [ Abi.class_symbol "Output"; "0"; "0"; "1" ])
  ^ data_block ~section:"data" "lo.scratch" ~size:12
      (List.init 12 (fun _ -> ".int8 0"))

let declarations = [ functype "lo.stderr.int" ~params:1 ~results:0 ]

(* Digits are written backwards into the scratch buffer (at most ten, plus
   a sign) and handed to the host. The magnitude is unsigned so INT_MIN
   needs no special case. *)
let stderr_helpers =
  {|
.section .text.lo.stderr.int,"",@
.type lo.stderr.int,@function
lo.stderr.int:
  .functype lo.stderr.int (i32) -> ()
  .local i32, i32
  i32.const lo.scratch
  i32.const 12
  i32.add
  local.set 1
  local.get 0
  local.set 2
  local.get 0
  i32.const 0
  i32.lt_s
  if
  i32.const 0
  local.get 0
  i32.sub
  local.set 2
  end_if
  loop
  local.get 1
  i32.const 1
  i32.sub
  local.tee 1
  local.get 2
  i32.const 10
  i32.rem_u
  i32.const 48
  i32.add
  i32.store8 0
  local.get 2
  i32.const 10
  i32.div_u
  local.tee 2
  br_if 0
  end_loop
  local.get 0
  i32.const 0
  i32.lt_s
  if
  local.get 1
  i32.const 1
  i32.sub
  local.tee 1
  i32.const 45
  i32.store8 0
  end_if
  local.get 1
  i32.const lo.scratch
  i32.const 12
  i32.add
  local.get 1
  i32.sub
  call host_write_stderr
  end_function
|}
