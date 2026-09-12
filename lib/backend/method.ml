(* A method is a function taking `this` first. Source bodies are emitted as
   written; the preamble's intrinsic bodies call the runtime: Input reads
   through it, Output prints through it for stdout and through the host's
   stderr import otherwise. *)

module T = Liveoak_sema.Typed_ast
open Asm

let intrinsic (env : Env.t) : T.Method.intrinsic -> string =
  let to_stderr text =
    local_get 0 ^ load Abi.stream_offset ^ instruction "if" ^ text
    ^ instruction "else"
  in
  let leave = Stmt.branch Stmt.body 0 in
  function
  | Read_int -> call "lo_read_int" ^ leave
  | Read_bool -> call "lo_read_bool" ^ leave
  | Read_string -> call "lo_read_string" ^ leave
  | Eof -> call "lo_eof" ^ leave
  | Print_int ->
      to_stderr (local_get 1 ^ call "lo.stderr.int")
      ^ local_get 1 ^ call "lo_print_int" ^ instruction "end_if"
  | Print_bool ->
      to_stderr
        (local_get 1 ^ instruction "if"
        ^ String_pool.push env.strings "true"
        ^ call "host_write_stderr" ^ instruction "else"
        ^ String_pool.push env.strings "false"
        ^ call "host_write_stderr" ^ instruction "end_if")
      ^ local_get 1 ^ call "lo_print_bool" ^ instruction "end_if"
  | Print_string ->
      to_stderr
        (local_get 1 ^ int Abi.string_data_offset ^ instruction "i32.add"
       ^ local_get 1
        ^ load Abi.string_length_offset
        ^ call "host_write_stderr")
      ^ local_get 1 ^ call "lo_print_string" ^ instruction "end_if"
  | Println ->
      to_stderr (String_pool.push env.strings "\n" ^ call "host_write_stderr")
      ^ call "lo_println" ^ instruction "end_if"

let emit classes strings ~owner (m : T.Method.t) =
  let env = Env.create classes strings ~formals:m.formals ~locals:m.locals in
  let params, results = Abi.signature_of m.target in
  let body =
    match m.body with
    | Source block -> Stmt.block env Stmt.body block
    | Intrinsic i -> intrinsic env i
  in
  Func.define env
    ~symbol:(Abi.method_symbol ~owner m.target.name)
    ~params ~results ~locals:(List.length m.locals) body
