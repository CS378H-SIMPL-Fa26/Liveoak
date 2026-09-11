(** The plain-text table and summary printed after a run and written to the
    output directory: one line per test, one column per mode. *)

val worst_reason : Scheduler.t -> Job.pending list -> string option
(** The reason of the first failing or erroring job among a test's jobs. *)

val render : colour:bool -> Config.t -> Scheduler.t -> string
(** The table, then the pass, fail, error and skip counts overall and per mode.
    [colour] adds ANSI codes. *)

val failures : Scheduler.t -> string list
(** One entry per failing or erroring job, in table order: its path, mode,
    reason and output folder. *)
