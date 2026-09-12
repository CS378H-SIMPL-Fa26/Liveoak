(* Live view: redrawn on a tick while the jobs run. q / Esc / Ctrl-C cancel,
   up/down scroll, f toggles following the active tests. *)

open Core
open Lwt.Syntax

type view = {
  mutable frame : int;
  mutable scroll : int;
  mutable follow : bool;
  started : float;
}

type action = Quit | Scroll of int | Toggle_follow | Redraw | Ignore

(* what one screen line shows *)
type line =
  | Row of Lo_testcase.t * Job_handle.t list
  | Reason of Mode.t * Verdict.t

let style ?(bold = false) colour =
  { LTerm_style.none with foreground = Some colour; bold = Some bold }

let dim = { LTerm_style.none with foreground = Some (LTerm_style.index 8) }
let heading = style ~bold:true LTerm_style.default
let column j = 11 + Constants.name_width + (j * Constants.cell_width)

let verdict_style : Verdict.t -> LTerm_style.t = function
  | Pass -> style LTerm_style.green
  | Fail _ | Timeout _ -> style ~bold:true LTerm_style.red
  | Error _ -> style LTerm_style.yellow
  | Skipped _ -> dim

let action : LTerm_event.t -> action =
  let is c u = Stdlib.Uchar.equal u (Stdlib.Uchar.of_char c) in
  function
  | Key { code = Escape; _ } -> Quit
  | Key { code = Char u; control; _ } when is 'q' u || (control && is 'c' u) ->
      Quit
  | Key { code = Up; _ } -> Scroll (-1)
  | Key { code = Down; _ } -> Scroll 1
  | Key { code = Char u; _ } when is 'f' u -> Toggle_follow
  | Resize _ -> Redraw
  | _ -> Ignore

let draw (cfg : Config.t) scheduler view ui matrix =
  let handles = Scheduler.handles scheduler in
  let size = LTerm_ui.size ui in
  let ctx = LTerm_draw.context matrix size in
  LTerm_draw.clear ctx;
  let put ?(style = LTerm_style.none) row col s =
    if row >= 0 && row < size.rows && col < size.cols then
      LTerm_draw.draw_string ctx row col ~style (Zed_string.unsafe_of_utf8 s)
  in
  let now = Core_unix.gettimeofday () in
  (* header: title, progress bar, column names *)
  let total = List.length handles
  and finished = Report.count handles ~f:(fun _ -> true) in
  let n f = Report.count handles ~f in
  let bar_w = Int.max 10 (Int.min 40 (size.cols - 50)) in
  let filled = if total = 0 then 0 else finished * bar_w / total in
  put ~style:heading 0 1
    (sprintf "lo_test_runner  %s   jobs %d   %.1fs" cfg.tests_dir cfg.jobs
       (now -. view.started));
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
  put ~style:dim 1 (bar_w + 36)
    (sprintf "q quit  ↑↓ scroll  f follow:%s"
       (if view.follow then "on" else "off"));
  put ~style:heading 2 1 (sprintf "%-9s %-*s" "" Constants.name_width "test");
  List.iteri cfg.modes ~f:(fun j m ->
      put ~style:heading 2 (column j) (Mode.name m));
  (* a row per test and a line per mode that did not pass; following keeps
     the first unfinished test in view *)
  let lines =
    List.concat_map (Report.by_test handles) ~f:(fun (test, handles) ->
        Row (test, handles)
        :: List.map (Report.reasons handles) ~f:(fun (m, v) -> Reason (m, v)))
  in
  let visible = Int.max 1 (size.rows - 3) and nlines = List.length lines in
  let unfinished h =
    match Job_handle.status h with
    | Finished _ -> false
    | Running _ | Pending -> true
  in
  let active = function
    | Row (_, handles) -> List.exists handles ~f:unfinished
    | Reason _ -> false
  in
  if view.follow then begin
    let first_active =
      match List.findi lines ~f:(fun _ l -> active l) with
      | Some (i, _) -> i
      | None -> nlines
    in
    view.scroll <- first_active - (visible / 2)
  end;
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
      | Row (test, handles) ->
          put ~style:dim row 1 (Lo_testcase.label test);
          put row 11 (String.prefix test.name Constants.name_width);
          List.iteri handles ~f:(fun j h ->
              let glyph, st, elapsed = cell h in
              put ~style:st row (column j) glyph;
              match elapsed with
              | Some t -> put ~style:dim row (column j + 2) (sprintf "%.1fs" t)
              | None -> ())
      | Reason (mode, verdict) ->
          put ~style:(verdict_style verdict) row 11 (Mode.name mode);
          put ~style:dim row 21
            (String.prefix (Verdict.reason verdict)
               (Int.max 0 (size.cols - 22))))

let run (cfg : Config.t) (scheduler : Scheduler.t) : unit Lwt.t =
  let view =
    {
      frame = 0;
      scroll = 0;
      follow = true;
      started = Core_unix.gettimeofday ();
    }
  in
  let* term = Lazy.force LTerm.stdout in
  let* ui = LTerm_ui.create term (draw cfg scheduler view) in
  let rec tick () =
    if Scheduler.is_finished scheduler then Lwt.return_unit
    else begin
      view.frame <- view.frame + 1;
      LTerm_ui.draw ui;
      let* () = Lwt_unix.sleep Constants.tui_tick in
      tick ()
    end
  in
  let rec keys () =
    let* event = LTerm_ui.wait ui in
    match action event with
    | Quit ->
        Scheduler.cancel scheduler;
        Lwt.return_unit
    | Scroll by ->
        view.follow <- false;
        view.scroll <- view.scroll + by;
        LTerm_ui.draw ui;
        keys ()
    | Toggle_follow ->
        view.follow <- not view.follow;
        LTerm_ui.draw ui;
        keys ()
    | Redraw ->
        LTerm_ui.draw ui;
        keys ()
    | Ignore -> keys ()
  in
  let* () = Lwt.pick [ tick (); keys () ] in
  (* after a cancel, the killed and skipped jobs still have to finish *)
  let* () = Scheduler.wait scheduler in
  LTerm_ui.draw ui;
  let* () = Lwt_unix.sleep Constants.tui_linger in
  LTerm_ui.quit ui
