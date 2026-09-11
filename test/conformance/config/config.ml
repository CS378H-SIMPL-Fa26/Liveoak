open Core

type t = {
  tests_dir : string;
  out_dir : string;
  contract : string;
  modes : Job.Mode.t list;
  levels : Lo_testcase.Level.t list option;
  jobs : int;
  timeout : float;
  verbose : bool;
  no_tui : bool;
  skip_build : bool;
}
[@@deriving sexp]

let validate cfg =
  let problems =
    List.filter_map
      [ (cfg.tests_dir, "test directory"); (cfg.contract, "contract") ]
      ~f:(fun (path, what) ->
        if Sys_unix.file_exists_exn path then None
        else Some (sprintf "%s not found: %s" what path))
  in
  if not (List.is_empty problems) then begin
    List.iter problems ~f:(eprintf "lo_test_runner: %s\n");
    exit 2
  end
