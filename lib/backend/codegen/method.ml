open Wasm
module T = Liveoak_sema.Typed_ast

(* Output's methods branch on the receiver's stream field. *)
let by_stream ~stderr ~stdout =
  [
    Instr.Local_get 0;
    Load Abi_constants.stream_offset;
    If (Unit, stderr, stdout);
  ]

let intrinsic frame literals : T.Method.intrinsic -> Instr.t list =
  let write_stderr bytes =
    Literals.push literals bytes @ [ Instr.Call "host_write_stderr" ]
  in
  function
  | Read_int -> Instr.Call "lo_read_int" :: Stmt.return_ frame
  | Read_bool -> Instr.Call "lo_read_bool" :: Stmt.return_ frame
  | Read_string -> Instr.Call "lo_read_string" :: Stmt.return_ frame
  | Eof -> Instr.Call "lo_eof" :: Stmt.return_ frame
  | Print_int ->
      by_stream
        ~stderr:[ Local_get 1; Call "lo.stderr.int" ]
        ~stdout:[ Local_get 1; Call "lo_print_int" ]
  | Print_bool ->
      by_stream
        ~stderr:
          [ Local_get 1; If (Unit, write_stderr "true", write_stderr "false") ]
        ~stdout:[ Local_get 1; Call "lo_print_bool" ]
  | Print_string ->
      by_stream
        ~stderr:
          [
            Local_get 1;
            Instr.int Abi_constants.string_data_offset;
            Add;
            Local_get 1;
            Load Abi_constants.string_length_offset;
            Call "host_write_stderr";
          ]
        ~stdout:[ Local_get 1; Call "lo_print_string" ]
  | Println ->
      by_stream ~stderr:(write_stderr "\n") ~stdout:[ Call "lo_println" ]

let emit classes literals ~owner (m : T.Method.t) =
  let frame =
    Frame.create classes literals ~formals:m.formals ~locals:m.locals
  in
  let body =
    match m.body with
    | Source block -> Stmt.block frame block
    | Intrinsic i -> intrinsic frame literals i
  in
  Frame.define frame
    ~symbol:(Abi_constants.method_symbol ~owner m.target.name)
    (Abi_constants.signature_of m.target)
    body
