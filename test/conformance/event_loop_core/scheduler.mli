(** Runs submitted jobs, at most [Config.jobs] at a time. Lwt drives them;
    nothing here is polled. *)

type t

val create : Config.t -> t
val submit : t -> Job_handle.t -> t
val handles : t -> Job_handle.t list
val is_finished : t -> bool

val wait : t -> unit Lwt.t
(** Resolves when every job has finished. *)

val cancel : t -> unit
