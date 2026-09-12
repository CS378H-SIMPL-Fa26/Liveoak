open Liveoak_wasm

let signature : Signature.t = { params = 0; results = 1 }
let declarations = [ Decl.Functype ("lo_entry", signature) ]

(* Local 0 is the frame, whose one root is the Main object. *)
let emit classes : Func.t =
  let size = Abi.frame_size 1 in
  let main = [ Instr.Local_get 0; Load (Abi.root_offset 0) ] in
  let empty_string (f : Liveoak_sema.Typed_ast.Field.t) =
    main @ [ Instr.Address Abi.empty_string; Store (Abi.field_offset f.index) ]
  in
  {
    symbol = "lo_entry";
    signature;
    locals = 1;
    body =
      [ Instr.Call "lo_runtime_init" ]
      @ [
          Instr.Global_get Abi.stack_pointer;
          Instr.int size;
          Sub;
          Local_tee 0;
          Global_set Abi.stack_pointer;
        ]
      @ [
          Instr.Local_get 0;
          Instr.int 1;
          Store 4;
          Local_get 0;
          Instr.int 0;
          Store (Abi.root_offset 0);
        ]
      @ [ Instr.Local_get 0; Call "lo_push_frame" ]
      @ [
          Instr.Local_get 0;
          Address (Abi.class_symbol "Main");
          Call "lo_alloc";
          Store (Abi.root_offset 0);
        ]
      @ List.concat_map empty_string (Classes.string_fields classes "Main")
      @ main
      @ [ Instr.Call (Abi.constructor_symbol ~owner:"Main" 0) ]
      @ main
      @ [ Instr.Call (Abi.method_symbol ~owner:"Main" "main") ]
      @ [
          Instr.Call "lo_pop_frame";
          Local_get 0;
          Instr.int size;
          Add;
          Global_set Abi.stack_pointer;
        ]
      @ [ Instr.Call "lo_runtime_shutdown" ];
  }
