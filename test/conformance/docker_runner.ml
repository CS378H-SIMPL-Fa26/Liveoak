open Core

let shell argv = String.concat ~sep:" " (List.map argv ~f:Filename.quote)
let run argv = Stdlib.Sys.command (shell argv)

let supported_host () =
  Stdlib.Sys.command
    "test \"$(uname -s)\" = Linux && test \"$(uname -m)\" = x86_64" = 0

let fail message =
  eprintf "lo_test_runner: %s\n" message;
  exit 2

let rec repository dir =
  if Sys_unix.file_exists_exn (dir ^/ "docker/Dockerfile")
     && Sys_unix.file_exists_exn (dir ^/ "dune-project") then dir
  else
    let parent = Filename.dirname dir in
    if String.equal parent dir then
      fail "run Docker mode from inside the Liveoak repository"
    else repository parent

let mount ~source ~target ~readonly =
  if String.is_substring source ~substring:"," then
    fail "Docker mount paths must not contain commas";
  [ "--mount";
    "type=bind,source=" ^ source ^ ",target=" ^ target
    ^ (if readonly then ",readonly" else "") ]

let execute (cfg : Config.t) ~image ~runtime_dir ~native_override ~wasm_override =
  let root = repository (Core_unix.getcwd ()) in
  (match Sys_unix.is_directory cfg.tests_dir with
   | `Yes -> ()
   | `No | `Unknown -> fail ("test directory not found: " ^ cfg.tests_dir));
  if run [ "docker"; "info"; "--format"; "{{.OSType}}" ] <> 0 then
    fail "Docker is unavailable; start Docker Desktop and retry";
  if run [ "docker"; "image"; "inspect"; "--format"; "{{.Architecture}}"; image ] <> 0 then begin
    eprintf "lo_test_runner: building %s (first run may take several minutes)\n" image;
    let status = run [ "docker"; "build"; "--platform=linux/amd64";
                       "-f"; root ^/ "docker/Dockerfile"; "-t"; image; root ] in
    if status <> 0 then exit status
  end;
  let has mode = List.mem cfg.modes mode ~equal:Mode.equal in
  let mounts = ref (mount ~source:root ~target:"/work" ~readonly:true
                   @ mount ~source:cfg.tests_dir ~target:"/suite" ~readonly:true) in
  let build_runtime = ref [] in
  let runtime_source =
    match runtime_dir with
    | None -> "/work/runtime"
    | Some dir ->
        mounts := !mounts @ mount ~source:dir ~target:"/runtime" ~readonly:true;
        "/runtime"
  in
  let archive ~needed ~override ~path ~target ~wasm =
    if not needed then "/unused-runtime.a"
    else if override then begin
      if not (Sys_unix.file_exists_exn path) then fail ("runtime archive not found: " ^ path);
      mounts := !mounts @ mount ~source:path ~target ~readonly:true;
      target
    end else begin
      build_runtime := !build_runtime @
        [ shell ([ "cargo"; "build"; "--manifest-path";
                   runtime_source ^ "/rust/Cargo.toml"; "--release"; "--lib" ]
                 @ if wasm then [ "--target"; "wasm32-unknown-unknown" ] else []) ];
      "/tmp/liveoak-runtime/" ^ (if wasm then "wasm32-unknown-unknown/" else "")
      ^ "release/liblo_runtime.a"
    end
  in
  let native = archive ~needed:(has Mode.Native) ~override:native_override
      ~path:cfg.native_runtime_lib ~target:"/native-runtime.a" ~wasm:false in
  let wasm = archive ~needed:(has Mode.Wasm) ~override:wasm_override
      ~path:cfg.runtime_lib ~target:"/wasm-runtime.a" ~wasm:true in
  let output_parent = Filename.dirname cfg.out_dir in
  let output_name = Filename.basename cfg.out_dir in
  if List.mem [ "/"; "."; ".." ] output_name ~equal:String.equal then
    fail "--out must name a results directory, not a filesystem root";
  Core_unix.mkdir_p output_parent;
  mounts := !mounts @ mount ~source:output_parent ~target:"/output" ~readonly:false;
  let args =
    [ "/tmp/liveoak-build/default/bin/lo_test_runner.exe"; "--no-docker";
      "--tests"; "/suite"; "--out"; "/output/" ^ output_name;
      "--mode"; String.concat ~sep:"," (List.map cfg.modes ~f:Mode.name);
      "--native-runtime-lib"; native; "--jobs"; Int.to_string cfg.jobs;
      "--timeout"; Float.to_string cfg.timeout ]
    @ (match cfg.levels with None -> [] | Some levels ->
        [ "--level"; String.concat ~sep:"," (List.map levels ~f:Lo_testcase.Level.to_string) ])
    @ (if cfg.verbose then [ "--verbose" ] else [])
    @ (if cfg.no_tui then [ "--no-tui" ] else [])
  in
  let script = String.concat ~sep:" && "
      ([ "dune build @install" ] @ !build_runtime @ [ "exec " ^ shell args ]) in
  eprintf "lo_test_runner: running in %s (linux/amd64)\n" image;
  let status = run
      ([ "docker"; "run"; "--rm"; "--platform=linux/amd64" ]
       @ (if Core_unix.isatty Core_unix.stdin && Core_unix.isatty Core_unix.stdout
          then [ "-it" ] else [])
       @ !mounts
       @ [ "-w"; "/work"; "-e"; "DUNE_BUILD_DIR=/tmp/liveoak-build";
           "-e"; "CARGO_TARGET_DIR=/tmp/liveoak-runtime";
           "-e"; "LO_RUNTIME_LIB=" ^ wasm;
           "-e"; "PATH=/tmp/liveoak-build/install/default/bin:/opt/cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
           image; "bash"; "-c"; script ]) in
  eprintf "lo_test_runner: host results: %s\n" cfg.out_dir;
  exit status
