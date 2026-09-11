(** Drives jobs to completion: a pending queue, the running set (at most
    [parallelism] at a time) and the finished list. Values throughout: each call
    returns the next state. *)

type t

val create : Job.pending list -> t
(** Every job pending, in the order given. *)

val poll : parallelism:int -> timeout:float -> t -> t
(** One round: start pending jobs, in order, until [parallelism] are running,
    then [Job.poll] every running job. Call repeatedly until [is_finished]. *)

val cancel : t -> t
(** Cancels every running job and skips every pending one. *)

val is_finished : t -> bool

(** {1 Viewing} *)

val jobs : t -> Job.pending list
(** Every job, in the order given to [create]. *)

type status = Pending | Running of Job.running | Finished of Job.finished

val status : t -> Job.pending -> status

val count : t -> f:(Job.Verdict.t -> bool) -> int
(** How many finished jobs have a verdict satisfying [f]. *)
