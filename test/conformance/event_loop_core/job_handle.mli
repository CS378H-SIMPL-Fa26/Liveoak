(** A submitted job: the promise of its outcome, and its status meanwhile. *)

type t

type status =
  | Pending
  | Running of { since : float }
  | Finished of { verdict : Verdict.t; seconds : float }

val create : Job.t -> t
val job : t -> Job.t
val status : t -> status

val results : t -> Job.step_result list
(** What ran, in order; empty until the job has finished. *)

val start : Config.t -> unit Lwt_pool.t -> t -> t
(** Queues the job on the pool; once it has a slot its steps run in order, each
    under [Config.timeout], then the results are verified and dumped. *)

val cancel : t -> unit
(** Kills the step in flight; the job finishes as [Skipped]. *)

val wait : t -> unit Lwt.t
