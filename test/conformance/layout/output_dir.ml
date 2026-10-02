open Core

let test_dir (cfg : Config.t) (test : Lo_testcase.t) =
  cfg.out_dir ^/ Lo_testcase.path test

let write path sexp =
  Out_channel.write_all path ~data:(Sexp.to_string_hum sexp ^ "\n")

module Test_file = struct
  type t = {
    name : string;
    source : string;
    input : string option;
    expected_out : string option;
    category : Lo_testcase.Category.t;
  }
  [@@deriving sexp]
end

module Run_file = struct
  type t = {
    started : string;
    config : Config.t;
    commands : (string * string list) list;
  }
  [@@deriving sexp]
end

let write_run (cfg : Config.t) =
  let open Constants in
  let src = "<test>.lo"
  and obj = "<test>" ^ object_extension
  and wasm = "<test>" ^ wasm_extension
  and native = "<test>" ^ native_extension in
  let stdin = "< " ^ input_copy in
  let commands =
    [
      ("check", [ compiler; "check"; src ]);
      ("interpret", [ compiler; "interpret"; src; stdin ]);
      ("compile", [ compiler; "compile"; src; "-o"; obj ]);
      ("link", (wasm_ld :: wasm_ld_flags) @ [ obj; cfg.runtime_lib; "-o"; wasm ]);
      ("run", [ wasmrun; wasm; stdin ]);
      ( "native",
        [
          compiler;
          "native-compile";
          src;
          "-o";
          native;
          "-runtime-lib";
          cfg.native_runtime_lib;
        ] );
      ("native-run", [ native; stdin ]);
    ]
  in
  let started =
    Core_unix.strftime
      (Core_unix.localtime (Core_unix.gettimeofday ()))
      "%Y-%m-%d %H:%M:%S %Z"
  in
  write (cfg.out_dir ^/ run_file)
    (Run_file.sexp_of_t { started; config = cfg; commands })

(* Wipe a previous run's output; refuse to delete anything else. Then record
   the run and give every test its folder with the source, the fixtures and
   test.sexp. *)
let prepare (cfg : Config.t) (tests : Lo_testcase.t list) : unit =
  let out_dir = cfg.out_dir in
  let rec rm_rf path =
    match Sys_unix.is_directory path with
    | `Yes ->
        List.iter (Sys_unix.ls_dir path) ~f:(fun f -> rm_rf (path ^/ f));
        Core_unix.rmdir path
    | `No -> Sys_unix.remove path
    | `Unknown -> ()
  in
  let previous_output () =
    List.is_empty (Sys_unix.ls_dir out_dir)
    || Sys_unix.file_exists_exn (out_dir ^/ Constants.run_file)
  in
  (match Sys_unix.is_directory out_dir with
  | `Yes when previous_output () -> rm_rf out_dir
  | `Yes ->
      failwithf
        "refusing to clear %s: not a previous lo_test_runner output directory \
         (no %s)"
        out_dir Constants.run_file ()
  | `No when Sys_unix.file_exists_exn out_dir ->
      failwithf "%s exists and is not a directory" out_dir ()
  | `No | `Unknown -> ());
  Core_unix.mkdir_p out_dir;
  write_run cfg;
  let copy ~src ~dst =
    Out_channel.write_all dst ~data:(In_channel.read_all src)
  in
  List.iter tests ~f:(fun test ->
      let dir = test_dir cfg test in
      Core_unix.mkdir_p dir;
      copy ~src:test.source ~dst:(dir ^/ Filename.basename test.source);
      (match test.input with
      | Some src -> copy ~src ~dst:(dir ^/ Constants.input_copy)
      | None -> ());
      (match test.expected_out with
      | Some src -> copy ~src ~dst:(dir ^/ Constants.expected_out_copy)
      | None -> ());
      write
        (dir ^/ Constants.test_file)
        (Test_file.sexp_of_t
           {
             name = test.name;
             source = test.source;
             input = test.input;
             expected_out = test.expected_out;
             category = test.category;
           }))

let write_reports (cfg : Config.t) ~(summary : string) ~(failures : string list)
    : unit =
  Out_channel.write_all (cfg.out_dir ^/ Constants.summary_file) ~data:summary;
  Out_channel.write_all
    (cfg.out_dir ^/ Constants.failures_file)
    ~data:(String.concat failures)
