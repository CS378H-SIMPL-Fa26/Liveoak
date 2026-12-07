(* The lo_test_runner command: run the LO conformance suite (lo-testing)
   against liveoakc and the selected native or Wasm tools from PATH. Discover
   tests, build one job per (test, mode), run them, dump, report.
   bin/lo_test_runner.ml is the entry point. *)

open Core

(* Paths become absolute as they are parsed, so records in the output point
   somewhere unambiguous whatever the current directory was. *)
let absolute = Filename.to_absolute_exn ~relative_to:(Core_unix.getcwd ())
let absolute_path = Command.Arg_type.create absolute
let mode = Command.Arg_type.create Mode.of_string
let level = Command.Arg_type.create Lo_testcase.Level.of_string

let command =
  Command.basic
    ~summary:"Run the LO conformance suite (lo-testing) against liveoakc"
    ~readme:(fun () ->
      sprintf
        "liveoakc, cc, wasm-ld and wasmrun are taken from PATH; the suite location \
         must be given.\n\
         Wasm mode links against the archive p1-grading-contract.sh uses:\n\
        \  %s\n\
         under --runtime (default %s, the vendored crate lo-build builds),\n\
         or the file $%s names when it is set.\n\
         Native mode links against %s under --runtime, or the file $%s names.\n\
         Output goes to %s under the current directory unless --out is given."
        Constants.runtime_lib_relative Constants.default_runtime_dir
        Constants.runtime_lib_env Constants.native_runtime_lib_relative
        Constants.native_runtime_lib_env Constants.default_out_dir)
    (let%map_open.Command tests =
       flag "--tests" (required absolute_path)
         ~doc:"DIR conformance suite root (lo-testing)"
     and runtime =
       flag "--runtime" (optional absolute_path)
         ~doc:
           (sprintf "DIR runtime root holding the crate (default %s)"
              Constants.default_runtime_dir)
     and native_runtime_lib =
       flag "--native-runtime-lib" (optional absolute_path)
         ~doc:"FILE native liblo_runtime.a (overrides --runtime)"
     and out =
       flag "--out" (optional absolute_path)
         ~doc:"DIR output directory (wiped each run)"
     and modes =
       flag "--mode"
         (optional_with_default Mode.all
            (Command.Arg_type.comma_separated mode))
         ~doc:"LIST check,interpret,native,wasm (default all)"
     and levels =
       flag "--level"
         (optional (Command.Arg_type.comma_separated level))
         ~doc:"LIST LO-2,LO-3,LO-4,LO-5 (default all)"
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
     and docker =
       flag "--docker" no_arg ~doc:" run inside the course-based AMD64 image"
     and no_docker =
       flag "--no-docker" no_arg ~doc:" disable automatic Docker execution"
     and docker_image =
       flag "--docker-image" (optional_with_default "liveoak-course" string)
         ~doc:"IMAGE Docker image to use (default liveoak-course)"
     in
     fun () ->
       let modes = List.stable_dedup modes ~compare:Mode.compare in
       let cfg : Config.t =
         {
           tests_dir = tests;
           out_dir =
             (match out with
             | Some dir -> dir
             | None -> absolute Constants.default_out_dir);
           runtime_lib =
             (match (Sys.getenv Constants.runtime_lib_env, runtime) with
             | Some lib, _ -> absolute lib
             | None, Some dir -> dir ^/ Constants.runtime_lib_relative
             | None, None ->
                 absolute Constants.default_runtime_dir
                 ^/ Constants.runtime_lib_relative);
           native_runtime_lib =
             (match
                ( Sys.getenv Constants.native_runtime_lib_env,
                  native_runtime_lib,
                  runtime )
              with
             | Some lib, _, _ -> absolute lib
             | None, Some lib, _ -> lib
             | None, None, Some dir ->
                 dir ^/ Constants.native_runtime_lib_relative
             | None, None, None ->
                 absolute Constants.default_runtime_dir
                 ^/ Constants.native_runtime_lib_relative);
           modes;
           levels;
           jobs = Int.max 1 jobs;
           timeout;
           verbose;
           no_tui;
         }
       in
       if docker && no_docker then
         Docker_runner.fail "--docker and --no-docker cannot be combined";
       if docker ||
          ((not no_docker) && List.mem modes Mode.Native ~equal:Mode.equal
           && not (Docker_runner.supported_host ())) then
         Docker_runner.execute cfg ~image:docker_image ~runtime_dir:runtime
           ~native_override:(Option.is_some native_runtime_lib
             || Option.is_some (Sys.getenv Constants.native_runtime_lib_env))
           ~wasm_override:(Option.is_some (Sys.getenv Constants.runtime_lib_env));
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
       let scheduler =
         List.fold tests ~init:(Scheduler.create cfg) ~f:(fun scheduler test ->
             List.fold cfg.modes ~init:scheduler ~f:(fun scheduler mode ->
                 Scheduler.submit scheduler
                   (Job_handle.create (Job.create test mode))))
       in
       let tty = Core_unix.isatty Core_unix.stdout in
       Lwt_main.run
         (if tty && not cfg.no_tui then Tui.run cfg scheduler
          else Scheduler.wait scheduler);
       let failures = Report.failures cfg scheduler in
       let width =
         if tty then
           Option.try_with (fun () ->
               (Lwt_main.run (LTerm.get_size_from_fd Lwt_unix.stdout)
                 : LTerm_geom.size)
                 .cols)
         else None
       in
       print_string (Report.render ~colour:tty ~width cfg scheduler);
       Output_dir.write_reports cfg
         ~summary:(Report.render ~colour:false ~width:None cfg scheduler)
         ~failures;
       if cfg.verbose then List.iter failures ~f:(printf "\n✘ %s");
       printf "\noutput: %s\n" cfg.out_dir;
       exit
         (if Report.count (Scheduler.handles scheduler) ~f:Verdict.is_fail > 0
          then 1
          else 0))
