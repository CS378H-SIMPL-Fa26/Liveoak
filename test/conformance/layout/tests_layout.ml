open Core
open Or_error.Let_syntax

type t = { root : string; levels : Level_dir.t list }

let load ~(root : string) ~(levels : Lo_testcase.Level.t list option) :
    t Or_error.t =
  let wanted =
    match levels with None -> Lo_testcase.Level.all | Some chosen -> chosen
  in
  let missing =
    List.filter wanted ~f:(fun level ->
        not
          (Sys_unix.is_directory_exn
             (root ^/ Lo_testcase.Level.to_string level)))
  in
  match missing with
  | _ :: _ ->
      Or_error.errorf "%s: no directory for %s" root
        (String.concat ~sep:", "
           (List.map missing ~f:Lo_testcase.Level.to_string))
  | [] ->
      let%map levels =
        Or_error.all (List.map wanted ~f:(Level_dir.of_path ~root))
      in
      { root; levels }

let testcases (t : t) : Lo_testcase.t list Or_error.t =
  let%map per_level = Or_error.all (List.map t.levels ~f:Level_dir.testcases) in
  List.concat per_level
