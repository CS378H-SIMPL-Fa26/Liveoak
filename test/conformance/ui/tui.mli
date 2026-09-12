(** The live view: the table while the jobs run, then browsing until q. Enter
    opens the selected test's window with each step's output. *)

val run : Config.t -> Scheduler.t -> unit Lwt.t
