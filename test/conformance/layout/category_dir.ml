open Core

type kind = Valid | Invalid | Runtime_abort
type t = { kind : kind; level : Lo_testcase.Level.t; files : Test_file.t list }

let of_path ~(level : Lo_testcase.Level.t) (path : string) : t Or_error.t =
  (* test_<N> or test_<N>_<descriptor> *)
  let number (file : Test_file.t) =
    match String.chop_prefix (Test_file.name file) ~prefix:"test_" with
    | None -> Int.max_value
    | Some rest -> (
        let digits =
          match String.lsplit2 rest ~on:'_' with
          | Some (n, _) -> n
          | None -> rest
        in
        match Stdlib.int_of_string_opt digits with
        | Some n -> n
        | None -> Int.max_value)
  in
  let by_number a b =
    [%compare: int * string]
      (number a, Test_file.name a)
      (number b, Test_file.name b)
  in
  let files =
    Sys_unix.ls_dir path
    |> List.filter ~f:(String.is_suffix ~suffix:".lo")
    |> List.map ~f:(fun file -> Test_file.of_path (path ^/ file))
    |> List.sort ~compare:by_number
  in
  match Filename.basename path with
  | "ValidPrograms" -> Ok { kind = Valid; level; files }
  | "InvalidPrograms" -> Ok { kind = Invalid; level; files }
  | "RuntimeAbortPrograms" -> Ok { kind = Runtime_abort; level; files }
  | _ -> Or_error.errorf "%s: not a category directory" path

let testcases (t : t) : Lo_testcase.t list Or_error.t =
  let of_header =
    match t.kind with
    | Valid -> Lo_testcase.Category.valid_of_header
    | Invalid -> Lo_testcase.Category.invalid_of_header
    | Runtime_abort -> Lo_testcase.Category.runtime_abort_of_header
  in
  Or_error.all
    (List.map t.files ~f:(Test_file.testcase ~level:t.level ~of_header))
