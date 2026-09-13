open Core
open Or_error.Let_syntax

type t = { categories : Category_dir.t list }

let of_path ~(root : string) (level : Lo_testcase.Level.t) : t Or_error.t =
  let path = root ^/ Lo_testcase.Level.to_string level in
  let subdirs = List.sort (Sys_unix.ls_dir path) ~compare:String.compare in
  let category_dirs =
    List.filter subdirs ~f:(fun dir -> Sys_unix.is_directory_exn (path ^/ dir))
  in
  let%map categories =
    Or_error.all
      (List.map category_dirs ~f:(fun dir ->
           Category_dir.of_path ~level (path ^/ dir)))
  in
  { categories }

let testcases (t : t) : Lo_testcase.t list Or_error.t =
  let%map per_category =
    Or_error.all (List.map t.categories ~f:Category_dir.testcases)
  in
  List.concat per_category
