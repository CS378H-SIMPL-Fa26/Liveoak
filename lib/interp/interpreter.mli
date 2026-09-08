type runtime_error = { message : string; exit_code : int }

val run : Liveoak_sema.Typed_ast.t -> (int32, runtime_error) result
(** Execute a checked LO-2 program. Runtime aborts are returned as data; the
    command-line driver is responsible for printing the message and exiting with
    [exit_code]. *)
