(* Live view, redrawn on a tick while the jobs run and kept open afterwards
   for browsing. Tests are grouped into finished, running and pending. Up and
   down select a test; Enter opens its window: every mode's verdict, then
   each step's command, exit, stdout (as a diff against expected.out where
   there is one) and stderr. Esc or q closes the window, or quits at the
   table; f toggles following the running tests. *)

open Core
open Lwt.Syntax

type view = {
  mutable frame : int;
  mutable scroll : int;  (** the first table line on screen *)
  mutable selected : string option;  (** the selected test's source *)
  mutable page : int;  (** lines on screen, set by the last draw *)
  mutable follow : bool;
  mutable detail : int option;  (** the open window's scroll, when open *)
  started : float;
}

type action =
  | Quit
  | Back
  | Open
  | Move of int
  | Page of int
  | Toggle_follow
  | Redraw
  | Ignore

type row = Lo_testcase.t * Job_handle.t list
type line = Heading of string * int | Row of row | Rule

let style ?(bold = false) colour =
  { LTerm_style.none with foreground = Some colour; bold = Some bold }

let plain = LTerm_style.none
let dim = { plain with foreground = Some (LTerm_style.index 8) }
let heading = style ~bold:true LTerm_style.default

(* a full-width rule, labelled or not *)
let rule ?(label = "") width =
  let bar n = String.concat (List.init (Int.max 0 n) ~f:(fun _ -> "─")) in
  if String.is_empty label then bar width
  else sprintf "── %s %s" label (bar (width - Report.columns label - 4))

let verdict_style : Verdict.t -> LTerm_style.t = function
  | Pass -> style LTerm_style.green
  | Fail _ | Timeout _ -> style ~bold:true LTerm_style.red
  | Error _ -> style LTerm_style.yellow
  | Skipped _ -> dim

let action : LTerm_event.t -> action =
  let is c u = Stdlib.Uchar.equal u (Stdlib.Uchar.of_char c) in
  function
  | Key { code = Char u; control = true; _ } when is 'c' u -> Quit
  | Key { code = Escape; _ } -> Back
  | Key { code = Char u; _ } when is 'q' u -> Back
  | Key { code = Enter; _ } -> Open
  | Key { code = Up; _ } -> Move (-1)
  | Key { code = Down; _ } -> Move 1
  | Key { code = Prev_page; _ } -> Page (-1)
  | Key { code = Next_page; _ } -> Page 1
  | Key { code = Char u; _ } when is 'f' u -> Toggle_follow
  | Resize _ -> Redraw
  | _ -> Ignore

let running ((_, handles) : row) =
  List.exists handles ~f:(fun h ->
      match Job_handle.status h with
      | Running _ -> true
      | Pending | Finished _ -> false)

let finished ((_, handles) : row) =
  List.for_all handles ~f:(fun h ->
      match Job_handle.status h with
      | Finished _ -> true
      | Pending | Running _ -> false)

(* finished first, then running, then pending: following the running tests
   shows recent results above them and what comes next below *)
let sections handles =
  let done_, rest = List.partition_tf (Report.by_test handles) ~f:finished in
  let active, waiting = List.partition_tf rest ~f:running in
  [ ("finished", done_); ("running", active); ("pending", waiting) ]

let rows handles = List.concat_map (sections handles) ~f:snd

let lines handles =
  List.concat_map (sections handles) ~f:(fun (name, rows) ->
      if List.is_empty rows then []
      else Heading (name, List.length rows) :: List.map rows ~f:(fun r -> Row r))
  @ [ Rule ]

let source ((test : Lo_testcase.t), _) = test.source

let is_selected view row =
  Option.equal String.equal view.selected (Some (source row))

(* the selected row's place among the rows, or the first row *)
let index view rows =
  match List.findi rows ~f:(fun _ row -> is_selected view row) with
  | Some (i, _) -> i
  | None -> 0

let select view rows i =
  view.selected <-
    Option.map
      (List.nth rows (Int.max 0 (Int.min i (List.length rows - 1))))
      ~f:source

let put ctx (size : LTerm_geom.size) ?(style = plain) row col s =
  if row >= 0 && row < size.rows && col < size.cols then
    LTerm_draw.draw_string ctx row col ~style (Zed_string.unsafe_of_utf8 s)

(* title, then the progress bar, counts and key hints; the bar gives way to
   the hints on a narrow terminal *)
let draw_header ctx size (cfg : Config.t) view handles now =
  let put = put ctx size in
  let total = List.length handles
  and finished = Report.count handles ~f:(fun _ -> true) in
  let n f = Report.count handles ~f in
  let hints =
    match view.detail with
    | None ->
        sprintf "↑↓ select  ⏎ open  f follow:%s  q quit"
          (if view.follow then "on" else "off")
    | Some _ -> "↑↓ PgUp PgDn scroll  esc back"
  in
  let bar_w = Int.max 10 (Int.min 40 (size.cols - 38 - Report.columns hints)) in
  let filled = if total = 0 then 0 else finished * bar_w / total in
  put ~style:heading 0 1
    (Report.fit
       (sprintf "lo_test_runner  %s   jobs %d   %.1fs%s" cfg.tests_dir cfg.jobs
          (now -. view.started)
          (if finished = total then "   done" else ""))
       (size.cols - 2));
  put 1 1
    (sprintf "[%s%s] %d/%d" (String.make filled '#')
       (String.make (bar_w - filled) '-')
       finished total);
  put ~style:(style LTerm_style.green) 1 (bar_w + 12)
    (sprintf "✔ %d" (n Verdict.is_pass));
  put ~style:(style LTerm_style.red) 1 (bar_w + 20)
    (sprintf "✘ %d" (n Verdict.is_fail));
  put ~style:(style LTerm_style.yellow) 1 (bar_w + 28)
    (sprintf "! %d" (n Verdict.is_error));
  put ~style:dim 1 (bar_w + 36) (Report.fit hints (size.cols - bar_w - 37))

(* the sections, one row per test: a cell per mode, then the modes that did
   not pass *)
let draw_table ctx size (cfg : Config.t) view handles now =
  let put = put ctx size in
  let rows = rows handles and lines = lines handles in
  let longest_name =
    List.fold rows ~init:4 ~f:(fun w ((t : Lo_testcase.t), _) ->
        Int.max w (Report.columns t.name))
  in
  let layout =
    Report.layout ~width:(Some size.cols) ~modes:(List.length cfg.modes)
      ~longest_name
  in
  let column j = Report.cells_column layout + (j * Constants.cell_width) in
  put ~style:heading 2 Report.name_column "test";
  List.iteri cfg.modes ~f:(fun j m ->
      put ~style:heading 2 (column j) (Mode.name m));
  let visible = Int.max 1 (size.rows - 3) and nlines = List.length lines in
  view.page <- visible;
  if view.follow then
    view.selected <-
      Option.map ~f:source
        (List.find rows ~f:running
        |> Option.first_some (List.find rows ~f:(Fn.non finished))
        |> Option.first_some (List.last rows));
  if Option.is_none view.selected then select view rows 0;
  let cursor =
    match
      List.findi lines ~f:(fun _ -> function
        | Row row -> is_selected view row
        | Heading _ | Rule -> false)
    with
    | Some (i, _) -> i
    | None -> 0
  in
  (* following centres the selection; otherwise it just stays on screen *)
  if view.follow then view.scroll <- cursor - (visible / 2)
  else if cursor < view.scroll then view.scroll <- cursor
  else if cursor >= view.scroll + visible then
    view.scroll <- cursor - visible + 1;
  view.scroll <- Int.max 0 (Int.min view.scroll (Int.max 0 (nlines - visible)));
  let cell h =
    match Job_handle.status h with
    | Pending -> ("·", dim, None)
    | Running { since } ->
        let spinner =
          Constants.spinner.(view.frame % Array.length Constants.spinner)
        in
        (spinner, style LTerm_style.cyan, Some (now -. since))
    | Finished { verdict; seconds } ->
        (Verdict.glyph verdict, verdict_style verdict, Some seconds)
  in
  List.iteri
    (List.take (List.drop lines view.scroll) visible)
    ~f:(fun i l ->
      let row = 3 + i in
      match l with
      | Rule -> put ~style:dim row 1 (rule (size.cols - 2))
      | Heading (name, count) ->
          let st =
            if String.equal name "running" then
              style ~bold:true LTerm_style.cyan
            else heading
          in
          put ~style:st row 1
            (rule ~label:(sprintf "%s (%d)" name count) (size.cols - 2))
      | Row (((test : Lo_testcase.t), handles) as r) ->
          let selected = is_selected view r in
          if selected then put ~style:heading row 0 "›";
          put ~style:dim row 1 (Lo_testcase.label test);
          put
            ~style:(if selected then heading else plain)
            row Report.name_column
            (Report.fit test.name layout.name_width);
          List.iteri handles ~f:(fun j h ->
              let glyph, st, elapsed = cell h in
              put ~style:st row (column j) glyph;
              Option.iter elapsed ~f:(fun t ->
                  put ~style:dim row (column j + 2) (sprintf "%.1fs" t)));
          put ~style:dim row
            (column (List.length cfg.modes))
            (Report.fit (Report.summary handles) layout.reason_width))

let describe : Lo_testcase.Category.t -> string = function
  | Valid { return_value } -> sprintf "valid, returns %d" return_value
  | Invalid { error_code = Some code } -> "invalid, " ^ code
  | Invalid { error_code = None } -> "invalid"
  | Runtime_abort { exit; stderr_substring } -> (
      let exit =
        match exit with Code n -> sprintf "aborts %d" n | Wasm_trap -> "traps"
      in
      match stderr_substring with
      | Some s -> sprintf "%s with %S" exit s
      | None -> exit)

(* expected against actual, line by line: a longest-common-subsequence walk,
   fine for program output but skipped when the product of the lengths gets
   large *)
let line_diff expected actual =
  let a = Array.of_list (String.split_lines expected)
  and b = Array.of_list (String.split_lines actual) in
  let n = Array.length a and m = Array.length b in
  if n * m > 250_000 then None
  else begin
    let lcs = Array.make_matrix ~dimx:(n + 1) ~dimy:(m + 1) 0 in
    for i = n - 1 downto 0 do
      for j = m - 1 downto 0 do
        lcs.(i).(j) <-
          (if String.equal a.(i) b.(j) then 1 + lcs.(i + 1).(j + 1)
           else Int.max lcs.(i + 1).(j) lcs.(i).(j + 1))
      done
    done;
    let rec walk i j =
      if i = n && j = m then []
      else if i = n then `Actual b.(j) :: walk i (j + 1)
      else if j = m then `Expected a.(i) :: walk (i + 1) j
      else if String.equal a.(i) b.(j) then `Same a.(i) :: walk (i + 1) (j + 1)
      else if lcs.(i + 1).(j) >= lcs.(i).(j + 1) then
        `Expected a.(i) :: walk (i + 1) j
      else `Actual b.(j) :: walk i (j + 1)
    in
    Some (walk 0 0)
  end

(* the selected test's window: each mode's verdict, then every step's
   command, exit, stdout (against expected.out where there is one) and
   stderr *)
let detail_lines (cfg : Config.t) ((test : Lo_testcase.t), handles) now =
  let block label text =
    match String.split_lines text with
    | [] -> [ (dim, sprintf "  %s: (empty)" label) ]
    | lines ->
        (dim, sprintf "  %s:" label)
        :: List.map lines ~f:(fun l -> (plain, "    " ^ l))
  in
  let expected = Option.map test.expected_out ~f:In_channel.read_all in
  let stdout r =
    match expected with
    | Some want when Job.runs_program (Job.step r) -> (
        if String.equal want (Job.stdout r) then
          [ (dim, "  stdout: as expected.out") ]
        else
          match line_diff want (Job.stdout r) with
          | None -> block "expected" want @ block "stdout" (Job.stdout r)
          | Some diff ->
              (dim, "  stdout against expected.out (- expected, + actual):")
              :: List.map diff ~f:(function
                | `Same l -> (dim, "      " ^ l)
                | `Expected l -> (style LTerm_style.red, "    - " ^ l)
                | `Actual l -> (style LTerm_style.green, "    + " ^ l)))
    | Some _ | None -> block "stdout" (Job.stdout r)
  in
  let step r =
    let _, argv = Job.command (Job.step r) in
    [
      (dim, "  $ " ^ String.concat ~sep:" " (Array.to_list argv));
      (dim, sprintf "  exit %s  %.2fs" (Job.exit_string r) (Job.seconds r));
    ]
    @ stdout r
    @ block "stderr" (Job.stderr r)
  in
  let job h =
    let mode = Mode.name (Job.mode (Job_handle.job h)) in
    let head =
      match Job_handle.status h with
      | Pending -> (dim, mode ^ "  pending")
      | Running { since } ->
          ( style LTerm_style.cyan,
            sprintf "%s  running %.1fs" mode (now -. since) )
      | Finished { verdict; seconds } ->
          ( verdict_style verdict,
            sprintf "%s  %s %s  %.1fs" mode (Verdict.glyph verdict)
              (Verdict.reason verdict) seconds )
    in
    (head :: List.concat_map (Job_handle.results h) ~f:step) @ [ (plain, "") ]
  in
  let fixture label = function
    | Some file -> [ (dim, sprintf "%s: %s" label file) ]
    | None -> []
  in
  [
    (heading, sprintf "%s   %s" (Lo_testcase.path test) (describe test.category));
    (dim, "results: " ^ Output_dir.test_dir cfg test);
  ]
  @ fixture "stdin" test.input
  @ fixture "expected stdout" test.expected_out
  @ [ (plain, "") ]
  @ List.concat_map handles ~f:job

let draw_detail ctx size cfg view offset row now =
  let put = put ctx size in
  let lines = detail_lines cfg row now in
  let visible = Int.max 1 (size.rows - 2) in
  view.page <- visible;
  let offset = Int.max 0 (Int.min offset (List.length lines - visible)) in
  view.detail <- Some offset;
  List.iteri
    (List.take (List.drop lines offset) visible)
    ~f:(fun i (st, s) -> put ~style:st (2 + i) 1 (Report.fit s (size.cols - 2)))

let draw cfg scheduler view ui matrix =
  let size = LTerm_ui.size ui in
  let ctx = LTerm_draw.context matrix size in
  LTerm_draw.clear ctx;
  let handles = Scheduler.handles scheduler in
  let now = Core_unix.gettimeofday () in
  draw_header ctx size cfg view handles now;
  match view.detail with
  | None -> draw_table ctx size cfg view handles now
  | Some offset -> (
      match List.find (rows handles) ~f:(is_selected view) with
      | Some row -> draw_detail ctx size cfg view offset row now
      | None -> view.detail <- None)

let run (cfg : Config.t) (scheduler : Scheduler.t) : unit Lwt.t =
  let view =
    {
      frame = 0;
      scroll = 0;
      selected = None;
      page = 1;
      follow = true;
      detail = None;
      started = Core_unix.gettimeofday ();
    }
  in
  let* term = Lazy.force LTerm.stdout in
  let* ui = LTerm_ui.create term (draw cfg scheduler view) in
  let rec tick () =
    view.frame <- view.frame + 1;
    LTerm_ui.draw ui;
    let* () =
      Lwt_unix.sleep
        (if Scheduler.is_finished scheduler then 1. else Constants.tui_tick)
    in
    tick ()
  in
  let move by =
    let rows = rows (Scheduler.handles scheduler) in
    view.follow <- false;
    select view rows (index view rows + by)
  in
  let rec keys () =
    let* event = LTerm_ui.wait ui in
    let redraw () =
      LTerm_ui.draw ui;
      keys ()
    in
    match (action event, view.detail) with
    | Quit, _ | Back, None -> Lwt.return_unit
    | Back, Some _ ->
        view.detail <- None;
        redraw ()
    | Open, None ->
        view.follow <- false;
        view.detail <- Some 0;
        redraw ()
    | Move by, None ->
        move by;
        redraw ()
    | Page by, None ->
        move (by * view.page);
        redraw ()
    | Move by, Some offset ->
        view.detail <- Some (offset + by);
        redraw ()
    | Page by, Some offset ->
        view.detail <- Some (offset + (by * view.page));
        redraw ()
    | Toggle_follow, _ ->
        view.follow <- not view.follow;
        redraw ()
    | Redraw, _ -> redraw ()
    | Open, Some _ | Ignore, _ -> keys ()
  in
  let* () = Lwt.pick [ keys (); tick () ] in
  (* after a quit mid-run, the killed and skipped jobs still have to finish *)
  Scheduler.cancel scheduler;
  let* () = Scheduler.wait scheduler in
  LTerm_ui.quit ui
