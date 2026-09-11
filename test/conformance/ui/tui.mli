(** The live view: redrawn on a tick until every job has finished, or until the
    user cancels. *)

val run : Config.t -> Scheduler.t -> unit Lwt.t
