(* The synthesized entry: initialize the runtime, construct `Main` with its
   zero-argument constructor, and return what `main` returns. Its frame holds
   the one root, the `Main` object. *)

module T = Liveoak_sema.Typed_ast
open Asm

let declarations = [ functype "lo_entry" ~params:0 ~results:1 ]

let emit classes =
  let size = Abi.frame_size 1 in
  let empty_string (f : T.Field.t) =
    local_get 0
    ^ load (Abi.root_offset 0)
    ^ const "LO_EMPTY_STRING"
    ^ store (Abi.field_offset f.index)
  in
  function_block "lo_entry" ~params:0 ~results:1
    (instruction ".local i32" ^ call "lo_runtime_init"
    ^ instruction "global.get __stack_pointer"
    ^ int size ^ instruction "i32.sub" ^ instruction "local.tee 0"
    ^ instruction "global.set __stack_pointer"
    ^ local_get 0 ^ int 1 ^ store 4 ^ local_get 0 ^ int 0
    ^ store (Abi.root_offset 0)
    ^ local_get 0 ^ call "lo_push_frame" ^ local_get 0
    ^ const (Abi.class_symbol "Main")
    ^ call "lo_alloc"
    ^ store (Abi.root_offset 0)
    ^ String.concat ""
        (List.map empty_string (Classes.string_fields classes "Main"))
    ^ local_get 0
    ^ load (Abi.root_offset 0)
    ^ call (Abi.constructor_symbol ~owner:"Main" 0)
    ^ local_get 0
    ^ load (Abi.root_offset 0)
    ^ call (Abi.method_symbol ~owner:"Main" "main")
    ^ call "lo_pop_frame" ^ local_get 0 ^ int size ^ instruction "i32.add"
    ^ instruction "global.set __stack_pointer"
    ^ call "lo_runtime_shutdown" ^ instruction "end_function")
