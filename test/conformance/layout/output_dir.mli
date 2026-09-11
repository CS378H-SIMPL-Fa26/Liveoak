(** The directory a run writes, [--out]. At the top: [run.sexp], and after the
    run [summary.txt] and [failures.txt]. Under it, one folder per test
    mirroring the suite's tree, prepared here with the source, the fixtures and
    [test.sexp]; each job then writes its own streams and result there (see
    [Job.dump]). [Report] renders text; this module writes files. *)

val test_dir : Config.t -> Lo_testcase.t -> string
(** [<out>/LO-2/ValidPrograms/test_80]: where a test's jobs run and dump. *)

val prepare : Config.t -> Lo_testcase.t list -> unit
(** Wipes a previous run's output directory, refusing to delete a directory that
    is not one, and creates every test's folder with its source, its fixtures
    and [test.sexp] (name, paths, category). *)

val write_reports : Config.t -> summary:string -> failures:string list -> unit
(** Writes [summary.txt] and [failures.txt]. *)
