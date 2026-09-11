(* Live view: a lambda-term screen redrawn on a tick while the scheduler
   runs. Keys: q / Esc / Ctrl-C cancel, up/down scroll, f toggles following
   the active tests. *)

open Core
open Lwt.Infix
open Job

type view = { frame : int ref; scroll : int ref; follow : bool ref; t0 : float }

let run (cfg : Config.t) (scheduler : Scheduler.t) : Scheduler.t Lwt.t =
  (* the latest scheduler state, for the draw callback *)
  let scheduler = ref scheduler in
  let v =
    {
      frame = ref 0;
      scroll = ref 0;
      follow = ref true;
      t0 = Core_unix.gettimeofday ();
    }
  in
  let style ?(bold = false) colour =
    { LTerm_style.none with foreground = Some colour; bold = Some bold }
  in
  let dim = { LTerm_style.none with foreground = Some (LTerm_style.index 8) } in
  let heading = style ~bold:true LTerm_style.default in
  let name_w = Constants.name_width and cell_w = Constants.cell_width in
  let column j = 11 + name_w + (j * cell_w) in
  let draw ui matrix =
    let scheduler = !scheduler in
    let jobs = Scheduler.jobs scheduler in
    let size = LTerm_ui.size ui in
    let ctx = LTerm_draw.context matrix size in
    LTerm_draw.clear ctx;
    let put ?(style = LTerm_style.none) row col s =
      if row >= 0 && row < size.rows && col < size.cols then
        LTerm_draw.draw_string ctx row col ~style (Zed_string.unsafe_of_utf8 s)
    in
    let total = List.length jobs
    and finished = Scheduler.count scheduler ~f:(fun _ -> true) in
    let n f = Scheduler.count scheduler ~f in
    (* header: title, progress bar, column names *)
    put ~style:heading 0 1
      (sprintf "lo_test_runner  %s   jobs %d   %.1fs" cfg.tests_dir cfg.jobs
         (Core_unix.gettimeofday () -. v.t0));
    let bar_w = Int.max 10 (Int.min 40 (size.cols - 50)) in
    let filled = if total = 0 then 0 else finished * bar_w / total in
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
         (if !(v.follow) then "on" else "off"));
    put ~style:heading 2 1 (sprintf "%-9s %-*s" "" name_w "test");
    List.iteri cfg.modes ~f:(fun j m ->
        put ~style:heading 2 (column j) (Mode.name m));
    (* one line per test, scrolled: follow keeps the first unfinished test in view *)
    let lines = Job.by_test jobs in
    let unfinished job =
      match Scheduler.status scheduler job with
      | Finished _ -> false
      | Running _ | Pending -> true
    in
    let visible = Int.max 1 (size.rows - 3) and nlines = List.length lines in
    if !(v.follow) then begin
      let first_active =
        match
          List.findi lines ~f:(fun _ (_, jobs) ->
              List.exists jobs ~f:unfinished)
        with
        | Some (i, _) -> i
        | None -> nlines
      in
      v.scroll := first_active - (visible / 2)
    end;
    v.scroll := Int.max 0 (Int.min !(v.scroll) (Int.max 0 (nlines - visible)));
    let cell (job : Job.pending) : string * LTerm_style.t * float option =
      match Scheduler.status scheduler job with
      | Pending -> ("·", dim, None)
      | Running running ->
          ( Constants.spinner.(!(v.frame) % Array.length Constants.spinner),
            style LTerm_style.cyan,
            Some (Job.elapsed running) )
      | Finished finished -> (
          let seconds = Some (Job.seconds finished) in
          match Job.verdict finished with
          | Pass as verdict ->
              (Verdict.glyph verdict, style LTerm_style.green, seconds)
          | (Fail _ | Timeout _) as verdict ->
              (Verdict.glyph verdict, style ~bold:true LTerm_style.red, seconds)
          | Error _ as verdict ->
              (Verdict.glyph verdict, style LTerm_style.yellow, seconds)
          | Skipped _ as verdict -> (Verdict.glyph verdict, dim, seconds))
    in
    List.iteri
      (List.take (List.drop lines !(v.scroll)) visible)
      ~f:(fun i (test, jobs) ->
        let row = 3 + i in
        put ~style:dim row 1 (Lo_testcase.label test);
        put row 11 (String.prefix test.name name_w);
        List.iteri jobs ~f:(fun j job ->
            let glyph, st, elapsed = cell job in
            put ~style:st row (column j) glyph;
            match elapsed with
            | Some t -> put ~style:dim row (column j + 2) (sprintf "%.1fs" t)
            | None -> ());
        let col = column (List.length cfg.modes) in
        match Report.worst_reason scheduler jobs with
        | Some reason ->
            put ~style:dim row col
              (String.prefix reason (Int.max 0 (size.cols - col - 1)))
        | None -> ())
  in
  Lazy.force LTerm.stdout >>= fun term ->
  LTerm_ui.create term draw >>= fun ui ->
  let rec tick () =
    if Scheduler.is_finished !scheduler then Lwt.return_unit
    else begin
      scheduler :=
        Scheduler.poll ~parallelism:cfg.jobs ~timeout:cfg.timeout !scheduler;
      incr v.frame;
      LTerm_ui.draw ui;
      Lwt_unix.sleep Constants.tui_tick >>= tick
    end
  in
  let is c u = Stdlib.Uchar.equal u (Stdlib.Uchar.of_char c) in
  let quit () =
    scheduler := Scheduler.cancel !scheduler;
    Lwt.return_unit
  in
  let redraw_then k =
    LTerm_ui.draw ui;
    k ()
  in
  let rec keys () =
    LTerm_ui.wait ui >>= function
    | LTerm_event.Key { LTerm_key.code = LTerm_key.Escape; _ } -> quit ()
    | Key { code = Char u; control; _ } when is 'q' u || (control && is 'c' u)
      ->
        quit ()
    | Key { code = Up; _ } ->
        v.follow := false;
        decr v.scroll;
        redraw_then keys
    | Key { code = Down; _ } ->
        v.follow := false;
        incr v.scroll;
        redraw_then keys
    | Key { code = Char u; _ } when is 'f' u ->
        v.follow := not !(v.follow);
        redraw_then keys
    | Resize _ -> redraw_then keys
    | _ -> keys ()
  in
  Lwt.pick [ tick (); keys () ] >>= fun () ->
  LTerm_ui.draw ui;
  Lwt_unix.sleep Constants.tui_linger >>= fun () ->
  LTerm_ui.quit ui >>= fun () -> Lwt.return !scheduler
