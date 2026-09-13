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

type layout = { name_width : int; reason_width : int }

(* a leading space, the label, the name, a gutter, the cells, the reasons *)
let name_column = 1 + Constants.label_width
let gutter = 3
let cells_column layout = name_column + layout.name_width + gutter

(* the name column is as wide as the longest name; on a terminal it gives way
   before the reasons do, down to ten characters *)
let layout ~width ~modes ~longest_name =
  match width with
  | None -> { name_width = longest_name; reason_width = Int.max_value }
  | Some cols ->
      let cells = modes * Constants.cell_width in
      let fixed = name_column + gutter + cells in
      let name_width = Int.max 10 (Int.min longest_name (cols - fixed - 24)) in
      { name_width; reason_width = Int.max 0 (cols - fixed - name_width) }

(* one column per code point: enough for names, reasons and program text *)
let columns s = String.count s ~f:(fun c -> Char.to_int c land 0xC0 <> 0x80)

let fit s width =
  if width <= 0 then ""
  else if columns s <= width then s
  else begin
    let kept = Buffer.create width and n = ref 0 in
    String.iter s ~f:(fun c ->
        if Char.to_int c land 0xC0 <> 0x80 then incr n;
        if !n < width then Buffer.add_char kept c);
    Buffer.contents kept ^ "…"
  end

let pad s width = s ^ String.make (Int.max 0 (width - columns s)) ' '

let render ~(colour : bool) ~width (cfg : Config.t) (scheduler : Scheduler.t) :
    string =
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
  (* padding goes on before painting: the escape codes have no width *)
  let cell (h : Job_handle.t) =
    let width = Constants.cell_width in
    match Job_handle.status h with
    | Finished { verdict; seconds } ->
        painted verdict (Verdict.glyph verdict)
        ^ " "
        ^ dim (pad (sprintf "%.1fs" seconds) (width - 2))
    | Running _ | Pending -> pad "?" width
  in
  let handles = Scheduler.handles scheduler in
  let lines = by_test handles in
  let longest_name =
    List.fold lines ~init:4 ~f:(fun w (test, _) ->
        Int.max w (columns test.name))
  in
  let { name_width; reason_width } =
    layout ~width ~modes:(List.length cfg.modes) ~longest_name
  in
  let buf = Buffer.create 4096 in
  let line fmt =
    ksprintf (fun s -> Buffer.add_string buf (String.rstrip s ^ "\n")) fmt
  in
  let gutter = String.make gutter ' ' in
  let mode_headers =
    String.concat
      (List.map cfg.modes ~f:(fun m -> pad (Mode.name m) Constants.cell_width))
  in
  line "%s"
    (bold
       (sprintf " %s%s%s%s"
          (pad "" Constants.label_width)
          (pad "test" name_width) gutter mode_headers));
  List.iter lines ~f:(fun (test, handles) ->
      line " %s%s%s%s%s"
        (dim (pad (Lo_testcase.label test) Constants.label_width))
        (pad (fit test.name name_width) name_width)
        gutter
        (String.concat (List.map handles ~f:cell))
        (dim (fit (summary handles) reason_width)));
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
