(** A job is one test run in one mode. It passes through three opaque types:
    [pending] (the tool invocations to make, in order, and what the suite's
    README expects of them), [running] (which invocation is in flight, and the
    results so far) and [finished] (the verdict and every result). [create]
    makes a pending job, [start] runs its first invocation, [poll] advances a
    running job by whatever its child has done, and a job that finishes writes
    its outputs to the test's folder. [Scheduler] decides which jobs to start
    and polls the rest. *)

(** What the grader does with a program, and so the mode a job runs in: [Check]
    is [lo-check]; [Compile] is [lo-compile] then [lo-wasmrun]. *)
module Mode : sig
  type t = Check | Compile [@@deriving equal, compare, sexp]

  val all : t list

  val name : t -> string
  (** "check", "compile" *)

  val of_string : string -> t
  (** Case-insensitive; fails on anything else, for the [--mode] flag. *)
end

(** The contract functions a job calls, in order: a check job is one invocation;
    a compile job is compile, then run. *)
module Stage : sig
  type t = Check | Compile | Run [@@deriving equal, sexp]

  val name : t -> string
  (** "check", "compile", "run": the stem of the stage's stream files. *)

  val func : t -> string
  (** "lo-check", "lo-compile", "lo-wasmrun" *)
end

(** The judgement on a job. *)
module Verdict : sig
  type t =
    | Pass
    | Fail of string  (** the test's contract was not met *)
    | Error of string
        (** the toolchain could not run the job; says nothing about the test *)
    | Timeout of string  (** an invocation exceeded the per-invocation limit *)
    | Skipped of string  (** cancelled before it finished *)
  [@@deriving sexp]

  val reason : t -> string
  val is_pass : t -> bool

  val is_fail : t -> bool
  (** [Fail] or [Timeout]: the run's exit status becomes non-zero. *)

  val is_error : t -> bool

  val is_bad : t -> bool
  (** Anything but [Pass] and [Skipped]: worth listing in the failures. *)

  val glyph : t -> string
  (** One character for the table and the live view. *)
end

(** {1 The lifecycle} *)

type pending
type running
type finished

val create : string -> dir:string -> Lo_testcase.t -> Mode.t -> pending
(** [create contract ~dir test mode]: the invocations the grader makes. [Check]
    calls [lo-check] on the source; [Compile] calls [lo-compile] with the source
    and [dir/<name>.wasm], then [lo-wasmrun] on that module with the test's
    input on stdin. *)

val start : pending -> running
(** Spawns the first invocation with its streams redirected into the job's
    folder. *)

type polled = Still_running of running | Finished of finished

val poll : timeout:float -> running -> polled
(** Advances by whatever the child has done, without blocking: still running, on
    to the next invocation, or finished. A job finishes when an invocation
    fails, when the last one ends, when one exceeds [timeout] (killed), or when
    [lo-compile] succeeds without writing the module. Finishing judges the
    results against the expectation, with the contract's rules (a rejection must
    exit exactly 1 from [lo-check]), and writes the job's outputs: its non-empty
    streams, and [<mode>.result.sexp] with the verdict and each invocation's
    exit and timing. *)

val cancel : running -> finished
(** Kills the child; the job finishes as [Skipped]. *)

val skip : pending -> finished
(** Finishes a job that never started as [Skipped]. *)

(** {1 Viewing} *)

val test : pending -> Lo_testcase.t
val mode : pending -> Mode.t

val dir : pending -> string
(** The test's output folder. *)

val same : pending -> pending -> bool
(** The same test in the same mode. *)

val by_test : pending list -> (Lo_testcase.t * pending list) list
(** Grouped by test, in order: one line per test for a table. *)

val pending_of_running : running -> pending

val elapsed : running -> float
(** Seconds since the job started. *)

val pending_of_finished : finished -> pending
val verdict : finished -> Verdict.t

val seconds : finished -> float
(** How long the job took. *)
