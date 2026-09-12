(* The assembly text: LLVM's wasm32 syntax, one instruction per line. *)

let instruction text = "  " ^ text ^ "\n"
let const value = instruction ("i32.const " ^ value)
let int value = const (Int.to_string value)
let call symbol = instruction ("call " ^ symbol)
let local_get index = instruction ("local.get " ^ Int.to_string index)
let local_set index = instruction ("local.set " ^ Int.to_string index)
let load offset = instruction ("i32.load " ^ Int.to_string offset)
let store offset = instruction ("i32.store " ^ Int.to_string offset)
let i32s count = String.concat ", " (List.init count (fun _ -> "i32"))

let functype symbol ~params ~results =
  Printf.sprintf ".functype %s (%s) -> (%s)" symbol (i32s params) (i32s results)

let call_indirect ~params ~results =
  instruction
    (Printf.sprintf "call_indirect (%s) -> (%s)" (i32s params) (i32s results))

(* A function: its section, symbol and signature, then [body], which ends
   the function itself. *)
let function_block symbol ~params ~results body =
  String.concat "\n"
    [
      "";
      Printf.sprintf ".section .text.%s,\"\",@" symbol;
      ".globl " ^ symbol;
      ".type " ^ symbol ^ ",@function";
      symbol ^ ":";
      "  " ^ functype symbol ~params ~results;
      "";
    ]
  ^ body

(* A sized, 4-byte-aligned data object of [lines]. *)
let data_block ~section symbol ~size lines =
  String.concat "\n"
    ([
       "";
       Printf.sprintf ".section .%s.%s,\"\",@" section symbol;
       ".p2align 2";
       ".type " ^ symbol ^ ",@object";
       symbol ^ ":";
     ]
    @ List.map (fun line -> "  " ^ line) lines
    @ [ Printf.sprintf ".size %s, %d" symbol size; "" ])

let int32s values = List.map (fun v -> ".int32 " ^ v) values
