(** The output directory: [run.sexp], [summary.txt], [failures.txt], and one
    folder per test mirroring the suite's tree. *)

val test_dir : Config.t -> Lo_testcase.t -> string

val prepare : Config.t -> Lo_testcase.t list -> unit
(** Wipes a previous run's output (refusing anything else), writes [run.sexp],
    and creates every test's folder with its source, fixtures and [test.sexp].
*)

val write_reports : Config.t -> summary:string -> failures:string list -> unit
