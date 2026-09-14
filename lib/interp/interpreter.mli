module Layout := Liveoak_ir.Layout

val run : Layout.t -> (int32, Runtime_error.t) result
(** Execute a checked program. Runtime aborts are returned as data; the
    command-line driver is responsible for printing the message and exiting with
    [exit_code]. *)
