(** One test in one mode: what to run, what must happen, and how to record it.
    Running the processes is [Job_handle]'s business. *)

type t [@@deriving equal]
type step
type step_result

val create : Lo_testcase.t -> Mode.t -> t
val test : t -> Lo_testcase.t
val mode : t -> Mode.t

val dir : t -> Config.t -> string
(** The test's folder in the output directory. *)

val steps : t -> Config.t -> step list
(** In order, stopping at the first failure: one compiler process for check and
    interpret; compile, link and run for compile; native-compile and direct run
    for native; or the compiler alone for a program that must be rejected.
    Tools come from PATH. *)

val name : step -> string
val command : step -> Lwt_process.command
val input : step -> string option

val runs_program : step -> bool
(** The step is the test program itself: its stdout is what expected output is
    compared against. *)

val step_result :
  step ->
  Unix.process_status ->
  seconds:float ->
  stdout:string ->
  stderr:string ->
  step_result

val succeeded : step_result -> bool
val step : step_result -> step
val exit_string : step_result -> string
val seconds : step_result -> float
val stdout : step_result -> string
val stderr : step_result -> string

val verify : t -> step_result list -> Verdict.t
(** The category matched against what ran: a rejection is exit 1 from check
    (non-zero elsewhere) with the code on stderr; a run exits as declared,
    prints expected.out, and for an abort writes the declared text. *)

val dump :
  t ->
  Config.t ->
  verdict:Verdict.t ->
  seconds:float ->
  step_result list ->
  unit
(** Writes [<mode>.result.sexp] into the job's folder. *)
