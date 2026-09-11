(* The lo_test_runner command: run the LO conformance suite (lo-testing)
   through the P1 grading contract, the way the grader does. Build once with
   lo-build, then one job per (test, mode), run, dump, report.
   bin/lo_test_runner.ml is the entry point. *)

open Core

(* Paths become absolute as they are parsed, so records in the output point
   somewhere unambiguous whatever the current directory was. *)
let absolute = Filename.to_absolute_exn ~relative_to:(Core_unix.getcwd ())
let absolute_path = Command.Arg_type.create absolute
let mode = Command.Arg_type.create Job.Mode.of_string
let level = Command.Arg_type.create Lo_testcase.Level.of_string

let command =
  Command.basic
    ~summary:
      "Run the LO conformance suite (lo-testing) through the P1 grading \
       contract"
    ~readme:(fun () ->
      sprintf
        "The runner drives the compiler exactly as the grader does: it sources \
         the contract\n\
         (default %s in the current directory), runs lo-build once, then \
         lo-check for\n\
         every test and lo-compile plus lo-wasmrun for the programs that must \
         run.\n\
         Output goes to %s under the current directory unless --out is given."
        Constants.default_contract Constants.default_out_dir)
    (let%map_open.Command tests =
       flag "--tests" (required absolute_path)
         ~doc:"DIR conformance suite root (lo-testing)"
     and contract =
       flag "--contract"
         (optional_with_default Constants.default_contract absolute_path)
         ~doc:"FILE the grading contract"
     and out =
       flag "--out" (optional absolute_path)
         ~doc:"DIR output directory (wiped each run)"
     and modes =
       flag "--mode"
         (optional_with_default Job.Mode.all
            (Command.Arg_type.comma_separated mode))
         ~doc:"LIST check,compile (default both)"
     and levels =
       flag "--level"
         (optional (Command.Arg_type.comma_separated level))
         ~doc:"LIST LO-2,LO-3,LO-4 (default all)"
     and jobs =
       flag "--jobs"
         (optional_with_default Constants.default_jobs int)
         ~doc:"N concurrent jobs"
     and timeout =
       flag "--timeout"
         (optional_with_default 10. float)
         ~doc:"SECONDS per invocation (default 10)"
     and verbose =
       flag "--verbose" no_arg
         ~doc:" list each failure's reason after the summary"
     and no_tui =
       flag "--no-tui" no_arg ~doc:" no live view; print the report at the end"
     and skip_build =
       flag "--skip-build" no_arg ~doc:" do not run lo-build first"
     in
     fun () ->
       let cfg : Config.t =
         {
           tests_dir = tests;
           contract = absolute contract;
           out_dir =
             (match out with
             | Some dir -> dir
             | None -> absolute Constants.default_out_dir);
           modes;
           levels;
           jobs = Int.max 1 jobs;
           timeout;
           verbose;
           no_tui;
           skip_build;
         }
       in
       Config.validate cfg;
       let fail error =
         eprintf "lo_test_runner: %s\n" (Error.to_string_hum error);
         exit 2
       in
       let layout =
         match Tests_layout.load ~root:cfg.tests_dir ~levels:cfg.levels with
         | Ok layout -> layout
         | Error error -> fail error
       in
       let tests =
         match Tests_layout.testcases layout with
         | Ok tests -> tests
         | Error error -> fail error
       in
       if List.is_empty tests then begin
         eprintf "lo_test_runner: no tests found under %s\n" cfg.tests_dir;
         exit 2
       end;
       Output_dir.prepare cfg tests;
       (* the build phase: what the grader does once before any test *)
       if not cfg.skip_build then begin
         let log = cfg.out_dir ^/ Constants.build_log in
         printf "lo-build (log: %s) ... %!" log;
         match Contract.build cfg.contract ~log with
         | Ok () -> printf "ok\n%!"
         | Error tail ->
             printf "failed\n";
             eprintf
               "lo_test_runner: the submission did not build; lo-build's last \
                lines:\n\
                %s\n"
               tail;
             exit 2
       end;
       let jobs =
         List.concat_map tests ~f:(fun test ->
             let dir = Output_dir.test_dir cfg test in
             List.map cfg.modes ~f:(Job.create cfg.contract ~dir test))
       in
       let tty = Core_unix.isatty Core_unix.stdout in
       let rec run_to_completion scheduler =
         if Scheduler.is_finished scheduler then scheduler
         else begin
           ignore (Core_unix.nanosleep Constants.poll_interval);
           run_to_completion
             (Scheduler.poll ~parallelism:cfg.jobs ~timeout:cfg.timeout
                scheduler)
         end
       in
       let scheduler = Scheduler.create jobs in
       let scheduler =
         if tty && not cfg.no_tui then Lwt_main.run (Tui.run cfg scheduler)
         else run_to_completion scheduler
       in
       let failures = Report.failures scheduler in
       print_string (Report.render ~colour:tty cfg scheduler);
       Output_dir.write_reports cfg
         ~summary:(Report.render ~colour:false cfg scheduler)
         ~failures;
       if cfg.verbose then List.iter failures ~f:(printf "\n✘ %s");
       printf "\noutput: %s\n" cfg.out_dir;
       exit
         (if Scheduler.count scheduler ~f:Job.Verdict.is_fail > 0 then 1 else 0))
