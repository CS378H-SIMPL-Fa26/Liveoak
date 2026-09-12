(** The plain-text table and summary: one line per test, one column per mode. *)

val by_test : Job_handle.t list -> (Lo_testcase.t * Job_handle.t list) list
val count : Job_handle.t list -> f:(Verdict.t -> bool) -> int
val summary : Job_handle.t list -> string
(** The modes of a test that did not pass, with their reasons; empty when
    none did. *)
val render : colour:bool -> Config.t -> Scheduler.t -> string
val failures : Config.t -> Scheduler.t -> string list
