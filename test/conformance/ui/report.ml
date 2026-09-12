open Core

(* jobs are submitted test by test, mode by mode, so a test's handles are adjacent *)
let by_test (handles : Job_handle.t list) :
    (Lo_testcase.t * Job_handle.t list) list =
  let test h = Job.test (Job_handle.job h) in
  List.group handles ~break:(fun a b ->
      not (String.equal (test a).source (test b).source))
  |> List.map ~f:(fun group -> (test (List.hd_exn group), group))

let count (handles : Job_handle.t list) ~f =
  List.count handles ~f:(fun h ->
      match Job_handle.status h with
      | Finished { verdict; _ } -> f verdict
      | Pending | Running _ -> false)

(* modes that did not pass, named together where they share a reason *)
let summary (handles : Job_handle.t list) : string =
  List.filter_map handles ~f:(fun h ->
      match Job_handle.status h with
      | Finished { verdict; _ } when Verdict.is_bad verdict ->
          Some (Mode.name (Job.mode (Job_handle.job h)), Verdict.reason verdict)
      | Finished _ | Running _ | Pending -> None)
  |> List.group ~break:(fun (_, a) (_, b) -> not (String.equal a b))
  |> List.map ~f:(fun group ->
      sprintf "%s: %s"
        (String.concat ~sep:", " (List.map group ~f:fst))
        (snd (List.hd_exn group)))
  |> String.concat ~sep:"  |  "

let render ~(colour : bool) (cfg : Config.t) (scheduler : Scheduler.t) : string
    =
  let paint c s = if colour then sprintf "\027[%sm%s\027[0m" c s else s in
  let green = paint "32"
  and red = paint "31"
  and yellow = paint "33"
  and dim = paint "2"
  and bold = paint "1" in
  let painted verdict =
    match (verdict : Verdict.t) with
    | Pass -> green
    | Fail _ | Timeout _ -> red
    | Error _ -> yellow
    | Skipped _ -> dim
  in
  let cell (h : Job_handle.t) =
    match Job_handle.status h with
    | Finished { verdict; seconds } ->
        sprintf "%s %-6s"
          (painted verdict (Verdict.glyph verdict))
          (dim (sprintf "%.1fs" seconds))
    | Running _ | Pending -> sprintf "%s %-6s" "?" ""
  in
  let buf = Buffer.create 4096 in
  let line fmt = ksprintf (fun s -> Buffer.add_string buf (s ^ "\n")) fmt in
  let mode_headers =
    String.concat ~sep:" "
      (List.map cfg.modes ~f:(fun m -> sprintf "%-8s" (Mode.name m)))
  in
  line "%s" (bold (sprintf "  %-9s %-30s %s" "" "test" mode_headers));
  let handles = Scheduler.handles scheduler in
  let lines = by_test handles in
  List.iter lines ~f:(fun (test, handles) ->
      line "  %-9s %-30s %s %s"
        (dim (Lo_testcase.label test))
        (String.prefix test.name Constants.name_width)
        (String.concat ~sep:" " (List.map handles ~f:cell))
        (dim (String.prefix (summary handles) Constants.reason_width)));
  let n f = count handles ~f in
  line "";
  line "%s %d  %s %d  %s %d  %s %d   (%d jobs over %d tests)" (green "passed")
    (n Verdict.is_pass) (red "failed") (n Verdict.is_fail) (yellow "errors")
    (n Verdict.is_error) (dim "skipped")
    (n (function Skipped _ -> true | _ -> false))
    (List.length handles) (List.length lines);
  List.iter cfg.modes ~f:(fun m ->
      let of_mode =
        List.filter handles ~f:(fun h ->
            Mode.equal (Job.mode (Job_handle.job h)) m)
      in
      line "  %-9s %d/%d passed" (Mode.name m)
        (count of_mode ~f:Verdict.is_pass)
        (List.length of_mode));
  Buffer.contents buf

let failures (cfg : Config.t) (scheduler : Scheduler.t) : string list =
  List.filter_map (Scheduler.handles scheduler) ~f:(fun h ->
      let job = Job_handle.job h in
      match Job_handle.status h with
      | Finished { verdict; _ } when Verdict.is_bad verdict ->
          Some
            (sprintf "%s [%s]: %s\n    %s\n"
               (Lo_testcase.path (Job.test job))
               (Mode.name (Job.mode job))
               (Verdict.reason verdict) (Job.dir job cfg))
      | Finished _ | Running _ | Pending -> None)
