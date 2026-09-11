open Core
open Job

let worst_reason (scheduler : Scheduler.t) (jobs : Job.pending list) =
  List.find_map jobs ~f:(fun job ->
      match Scheduler.status scheduler job with
      | Finished finished when Verdict.is_bad (Job.verdict finished) ->
          Some (Verdict.reason (Job.verdict finished))
      | Finished _ | Running _ | Pending -> None)

let render ~(colour : bool) (cfg : Config.t) (scheduler : Scheduler.t) : string
    =
  let paint c s = if colour then sprintf "\027[%sm%s\027[0m" c s else s in
  let green = paint "32"
  and red = paint "31"
  and yellow = paint "33"
  and dim = paint "2"
  and bold = paint "1" in
  let cell (job : Job.pending) =
    match Scheduler.status scheduler job with
    | Finished finished ->
        let glyph =
          match Job.verdict finished with
          | Pass as v -> green (Verdict.glyph v)
          | (Fail _ | Timeout _) as v -> red (Verdict.glyph v)
          | Error _ as v -> yellow (Verdict.glyph v)
          | Skipped _ as v -> dim (Verdict.glyph v)
        in
        sprintf "%s %-6s" glyph (dim (sprintf "%.1fs" (Job.seconds finished)))
    | Running _ | Pending -> sprintf "%s %-6s" "?" ""
  in
  let buf = Buffer.create 4096 in
  let line fmt = ksprintf (fun s -> Buffer.add_string buf (s ^ "\n")) fmt in
  let mode_headers =
    String.concat ~sep:" "
      (List.map cfg.modes ~f:(fun m -> sprintf "%-8s" (Mode.name m)))
  in
  line "%s" (bold (sprintf "  %-9s %-30s %s" "" "test" mode_headers));
  let jobs = Scheduler.jobs scheduler in
  let lines = Job.by_test jobs in
  List.iter lines ~f:(fun (test, jobs) ->
      let reason =
        match worst_reason scheduler jobs with
        | Some r -> String.prefix r Constants.reason_width
        | None -> ""
      in
      line "  %-9s %-30s %s %s"
        (dim (Lo_testcase.label test))
        (String.prefix test.name Constants.name_width)
        (String.concat ~sep:" " (List.map jobs ~f:cell))
        (dim reason));
  let n f = Scheduler.count scheduler ~f in
  line "";
  line "%s %d  %s %d  %s %d  %s %d   (%d jobs over %d tests)" (green "passed")
    (n Verdict.is_pass) (red "failed") (n Verdict.is_fail) (yellow "errors")
    (n Verdict.is_error) (dim "skipped")
    (n (function Skipped _ -> true | _ -> false))
    (List.length jobs) (List.length lines);
  List.iter cfg.modes ~f:(fun m ->
      let of_mode =
        List.filter jobs ~f:(fun job -> Mode.equal (Job.mode job) m)
      in
      let passed =
        List.count of_mode ~f:(fun job ->
            match Scheduler.status scheduler job with
            | Finished finished -> Verdict.is_pass (Job.verdict finished)
            | Running _ | Pending -> false)
      in
      line "  %-9s %d/%d passed" (Mode.name m) passed (List.length of_mode));
  Buffer.contents buf

let failures (scheduler : Scheduler.t) : string list =
  List.filter_map (Scheduler.jobs scheduler) ~f:(fun job ->
      match Scheduler.status scheduler job with
      | Finished finished when Verdict.is_bad (Job.verdict finished) ->
          Some
            (sprintf "%s [%s]: %s\n    %s\n"
               (Lo_testcase.path (Job.test job))
               (Mode.name (Job.mode job))
               (Verdict.reason (Job.verdict finished))
               (Job.dir job))
      | Finished _ | Running _ | Pending -> None)
