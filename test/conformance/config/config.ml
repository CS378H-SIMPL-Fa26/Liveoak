open Core

type t = {
  tests_dir : string;
  out_dir : string;
  runtime_lib : string;
  native_runtime_lib : string;
  modes : Mode.t list;
  levels : Lo_testcase.Level.t list option;
  jobs : int;
  timeout : float;
  verbose : bool;
  no_tui : bool;
}
[@@deriving sexp]

let validate cfg =
  let executable p =
    Sys_unix.file_exists_exn p && Result.is_ok (Core_unix.access p [ `Exec ])
  in
  let on_path prog =
    let path = match Sys.getenv "PATH" with Some p -> p | None -> "" in
    List.exists (String.split path ~on:':') ~f:(fun dir ->
        executable (dir ^/ prog))
  in
  let has mode = List.mem cfg.modes mode ~equal:Mode.equal in
  let tools =
    [ Constants.compiler ]
    @ (if has Mode.Compile then [ Constants.wasm_ld; Constants.wasmrun ] else [])
    @ (if has Mode.Native then [ Constants.cc ] else [])
  in
  let archives =
    (if has Mode.Compile then [ (cfg.runtime_lib, "Wasm runtime archive") ] else [])
    @
    if has Mode.Native then
      [ (cfg.native_runtime_lib, "native runtime archive") ]
    else []
  in
  let problems =
    List.filter_map ((cfg.tests_dir, "test directory") :: archives)
      ~f:(fun (path, what) ->
        if Sys_unix.file_exists_exn path then None
        else Some (sprintf "%s not found: %s" what path))
    @ List.filter_map tools ~f:(fun tool ->
        if on_path tool then None
        else Some (sprintf "%s not found on PATH" tool))
  in
  if not (List.is_empty problems) then begin
    List.iter problems ~f:(eprintf "lo_test_runner: %s\n");
    exit 2
  end
