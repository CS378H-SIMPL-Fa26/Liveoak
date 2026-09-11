module Unix_ = Unix
open Core

module Mode = struct
  type t = Check | Compile [@@deriving equal, compare, sexp]

  let all = [ Check; Compile ]
  let name = function Check -> "check" | Compile -> "compile"

  let of_string s =
    match String.lowercase s with
    | "check" -> Check
    | "compile" -> Compile
    | _ -> failwithf "unknown mode %S (check|compile)" s ()
end

module Stage = struct
  type t = Check | Compile | Run [@@deriving equal, sexp]

  let name = function Check -> "check" | Compile -> "compile" | Run -> "run"

  let func = function
    | Check -> Constants.lo_check
    | Compile -> Constants.lo_compile
    | Run -> Constants.lo_wasmrun
end

module Invocation = struct
  type t = { stage : Stage.t; argv : string list; stdin : string option }
end

module Invocation_result = struct
  type t = {
    stage : Stage.t;
    exit_code : int option;
    signal : int option;
    seconds : float;
    stdout : string;
    stderr : string;
  }

  let exited_zero r = match r.exit_code with Some 0 -> true | _ -> false

  let exit_string r =
    match (r.exit_code, r.signal) with
    | Some n, _ -> Int.to_string n
    | None, Some s -> sprintf "signal %d" s
    | None, None -> "unknown"
end

module Verdict = struct
  type t =
    | Pass
    | Fail of string
    | Error of string
    | Timeout of string
    | Skipped of string
  [@@deriving sexp]

  let reason = function
    | Pass -> ""
    | Fail m | Error m | Timeout m | Skipped m -> m

  let is_pass = function Pass -> true | _ -> false
  let is_fail = function Fail _ | Timeout _ -> true | _ -> false
  let is_error = function Error _ -> true | _ -> false
  let is_bad = function Pass | Skipped _ -> false | _ -> true

  let glyph = function
    | Pass -> "✔"
    | Fail _ -> "✘"
    | Error _ -> "!"
    | Timeout _ -> "⏱"
    | Skipped _ -> "–"
end

module Expectation = struct
  type exit = Exactly of int | Nonzero

  type t =
    | Must_reject of { code : string option }
    | Must_check
    | Must_run of {
        exit : exit;
        stdout : string option;
        stderr_substring : string option;
      }

  let of_test (test : Lo_testcase.t) (mode : Mode.t) : t =
    let stdout =
      match test.expected_out with
      | Some file -> Some (In_channel.read_all file)
      | None -> None
    in
    match (test.category, mode) with
    | Invalid { error_code }, _ -> Must_reject { code = error_code }
    | (Valid _ | Runtime_abort _), Check -> Must_check
    | Valid { return_value }, Compile ->
        (* a process can only return 0-255 *)
        Must_run
          {
            exit = Exactly (return_value land 255);
            stdout;
            stderr_substring = None;
          }
    | Runtime_abort { exit; stderr_substring }, Compile ->
        let exit =
          match exit with
          | Code n -> Exactly (n land 255)
          | Wasm_trap -> Nonzero
        in
        Must_run { exit; stdout; stderr_substring }
end

type pending = {
  test : Lo_testcase.t;
  mode : Mode.t;
  dir : string;
  invocations : Invocation.t list;
  expectation : Expectation.t;
}

type running = {
  job : pending;
  since : float;
  pid : int;
  index : int;
  invocation_since : float;
  results : Invocation_result.t list;
}

type finished = {
  job : pending;
  verdict : Verdict.t;
  seconds : float;
  results : Invocation_result.t list;
}

type polled = Still_running of running | Finished of finished

let now = Unix_.gettimeofday

let wasm_path (job : pending) =
  job.dir ^/ job.test.name ^ Constants.wasm_extension

let create (contract : string) ~(dir : string) (test : Lo_testcase.t)
    (mode : Mode.t) : pending =
  let job =
    {
      test;
      mode;
      dir;
      invocations = [];
      expectation = Expectation.of_test test mode;
    }
  in
  let invocation ?stdin (stage : Stage.t) args : Invocation.t =
    {
      stage;
      argv = Contract.invocation contract (Stage.func stage) args;
      stdin;
    }
  in
  let invocations =
    match mode with
    | Check -> [ invocation Check [ test.source ] ]
    | Compile ->
        [
          invocation Compile [ test.source; wasm_path job ];
          invocation Run [ wasm_path job ] ?stdin:test.input;
        ]
  in
  { job with invocations }

let test (job : pending) = job.test
let mode (job : pending) = job.mode
let dir (job : pending) = job.dir

let same (a : pending) (b : pending) =
  String.equal a.test.source b.test.source && Mode.equal a.mode b.mode

(* jobs are created test by test, mode by mode, so a test's jobs are adjacent *)
let by_test (jobs : pending list) : (Lo_testcase.t * pending list) list =
  List.group jobs ~break:(fun a b ->
      not (String.equal a.test.source b.test.source))
  |> List.map ~f:(fun group -> ((List.hd_exn group).test, group))

let pending_of_running (r : running) = r.job
let elapsed (r : running) = now () -. r.since
let pending_of_finished (f : finished) = f.job
let verdict (f : finished) = f.verdict
let seconds (f : finished) = f.seconds
let stream_path (job : pending) stage ext = job.dir ^/ Stage.name stage ^ ext

let judge (job : pending) (results : Invocation_result.t list) : Verdict.t =
  let open Invocation_result in
  let first_line s =
    match String.split_lines s with l :: _ -> String.strip l | [] -> ""
  in
  (* The tool ran but does not know this subcommand: it printed its usage,
     either exiting 2 itself or wrapped by a contract function that returns
     1. A diagnostic never begins with "usage:". (A contract missing a
     function is caught by [Config.validate] up front.) *)
  let unavailable r =
    let stderr = String.lowercase r.stderr in
    match r.exit_code with
    | Some 2 -> String.is_substring stderr ~substring:"usage"
    | Some _ | None -> String.is_prefix (String.strip stderr) ~prefix:"usage:"
  in
  (* lo-check must exit exactly 1 to reject; any other non-zero status is a
     crash, which the grader gives no credit for. lo-compile need only fail. *)
  let must_reject first ~code : Verdict.t =
    let code_missing =
      match code with
      | Some code -> not (String.is_substring first.stderr ~substring:code)
      | None -> false
    in
    match (first.stage, first.exit_code) with
    | _, Some 0 -> Fail "accepted, but must be rejected"
    | Stage.Check, Some n when n <> 1 ->
        Fail (sprintf "exit %d, but a rejection must exit 1" n)
    | _, None ->
        Fail (sprintf "%s, but a rejection must exit 1" (exit_string first))
    | _, Some _ when code_missing ->
        Fail
          (sprintf "expected %s; got: %s"
             (Option.value code ~default:"")
             (first_line first.stderr))
    | _, Some _ -> Pass
  in
  let must_check first : Verdict.t =
    if exited_zero first then Pass
    else Fail (sprintf "check failed: %s" (first_line first.stderr))
  in
  let must_run last ~exit ~stdout ~stderr_substring : Verdict.t =
    let expected_exit =
      match exit with
      | Expectation.Exactly n -> Int.to_string n
      | Nonzero -> "an abort"
    in
    let exit_problem =
      match (exit, last.exit_code) with
      | Expectation.Exactly want, Some got when got = want -> None
      | Nonzero, Some got when got <> 0 -> None
      | _ ->
          Some (sprintf "exit %s, expected %s" (exit_string last) expected_exit)
    in
    let stdout_problem =
      match stdout with
      | Some want when not (String.equal last.stdout want) ->
          Some "stdout differs from expected.out"
      | _ -> None
    in
    let stderr_problem =
      match stderr_substring with
      | Some s when not (String.is_substring last.stderr ~substring:s) ->
          Some (sprintf "stderr lacks %S" s)
      | _ -> None
    in
    match last.stage with
    | Stage.Check | Compile ->
        (* the program never ran: the toolchain stopped here *)
        Error
          (sprintf "%s %s: %s" (Stage.func last.stage)
             (if unavailable last then "unavailable" else "failed")
             (first_line last.stderr))
    | Run -> (
        match (exit_problem, stdout_problem, stderr_problem) with
        | Some problem, _, _ | None, Some problem, _ | None, None, Some problem
          ->
            Fail problem
        | None, None, None -> Pass)
  in
  match (results, job.expectation) with
  | [], _ -> Error "no invocation ran"
  | first :: _, _ when unavailable first ->
      Error
        (sprintf "%s unavailable: %s" (Stage.func first.stage)
           (first_line first.stderr))
  | first :: _, Must_reject { code } -> must_reject first ~code
  | first :: _, Must_check -> must_check first
  | _, Must_run { exit; stdout; stderr_substring } ->
      must_run (List.last_exn results) ~exit ~stdout ~stderr_substring

module Result_file = struct
  type stage = {
    stage : Stage.t;
    seconds : float;
    exit : string;
    exit_must_be : string;
    stdout : string option;
    stdout_must_equal : string option;
    stderr : string;
    stderr_must_contain : string option;
  }
  [@@deriving sexp]

  type t = {
    mode : Mode.t;
    verdict : Verdict.t;
    seconds : float;
    stages : stage list;
  }
  [@@deriving sexp]
end

(* Record what each stage did next to what the test required of it, then
   drop the raw streams: the record is the dump. *)
let dump (f : finished) =
  let record (r : Invocation_result.t) : Result_file.stage =
    let exit_must_be, stderr_must_contain, stdout_must_equal =
      match (r.stage, f.job.expectation) with
      | Check, Must_reject { code } -> ("1", code, None)
      | Compile, Must_reject { code } -> ("non-zero", code, None)
      | Run, Must_run { exit; stdout; stderr_substring } ->
          let exit =
            match exit with
            | Exactly n -> Int.to_string n
            | Nonzero -> "non-zero"
          in
          (exit, stderr_substring, stdout)
      | (Check | Compile), (Must_check | Must_run _)
      | Run, (Must_reject _ | Must_check) ->
          ("0", None, None)
    in
    {
      stage = r.stage;
      seconds = r.seconds;
      exit = Invocation_result.exit_string r;
      exit_must_be;
      (* only the program's stdout is ever checked; the grader ignores the others *)
      stdout =
        (match r.stage with Run -> Some r.stdout | Check | Compile -> None);
      stdout_must_equal;
      stderr = r.stderr;
      stderr_must_contain;
    }
  in
  let result : Result_file.t =
    {
      mode = f.job.mode;
      verdict = f.verdict;
      seconds = f.seconds;
      stages = List.map f.results ~f:record;
    }
  in
  Out_channel.write_all
    (f.job.dir ^/ Mode.name f.job.mode ^ Constants.result_extension)
    ~data:(Sexp.to_string_hum (Result_file.sexp_of_t result) ^ "\n");
  List.iter f.job.invocations ~f:(fun invocation ->
      List.iter [ Constants.stdout_extension; Constants.stderr_extension ]
        ~f:(fun ext ->
          let path = stream_path f.job invocation.stage ext in
          if Sys_unix.file_exists_exn path then Sys_unix.remove path))

(* Start invocation [index] with its streams redirected into the job's
   directory. *)
let spawn (job : pending) ~since ~index ~results : running =
  let invocation = List.nth_exn job.invocations index in
  let input =
    let path =
      match invocation.stdin with Some file -> file | None -> "/dev/null"
    in
    Unix_.openfile path [ O_RDONLY ] 0
  in
  let output ext =
    Unix_.openfile
      (stream_path job invocation.stage ext)
      [ O_WRONLY; O_CREAT; O_TRUNC ]
      0o644
  in
  let out = output Constants.stdout_extension
  and err = output Constants.stderr_extension in
  let pid =
    Unix_.create_process
      (List.hd_exn invocation.argv)
      (Array.of_list invocation.argv)
      input out err
  in
  List.iter [ input; out; err ] ~f:Unix_.close;
  { job; since; pid; index; invocation_since = now (); results }

let finish (job : pending) ~since ~results verdict : finished =
  let finished =
    { job; verdict; seconds = now () -. since; results = List.rev results }
  in
  dump finished;
  finished

let kill pid =
  (try Unix_.kill pid Stdlib.Sys.sigkill with _ -> ());
  try ignore (Unix_.waitpid [] pid) with _ -> ()

let start (job : pending) : running =
  spawn job ~since:(now ()) ~index:0 ~results:[]

let poll ~(timeout : float) (r : running) : polled =
  match Unix_.waitpid [ WNOHANG ] r.pid with
  | 0, _ when Float.(now () -. r.invocation_since > timeout) ->
      kill r.pid;
      let stage = (List.nth_exn r.job.invocations r.index).stage in
      Finished
        (finish r.job ~since:r.since ~results:r.results
           (Timeout (sprintf "%s timed out (%.0fs)" (Stage.func stage) timeout)))
  | 0, _ -> Still_running r
  | _, status ->
      (* the invocation ended: read its streams back *)
      let stage = (List.nth_exn r.job.invocations r.index).stage in
      let exit_code, signal =
        match status with
        | WEXITED n -> (Some n, None)
        | WSIGNALED s | WSTOPPED s -> (None, Some s)
      in
      let result : Invocation_result.t =
        {
          stage;
          exit_code;
          signal;
          seconds = now () -. r.invocation_since;
          stdout =
            In_channel.read_all
              (stream_path r.job stage Constants.stdout_extension);
          stderr =
            In_channel.read_all
              (stream_path r.job stage Constants.stderr_extension);
        }
      in
      let results = result :: r.results in
      let next = r.index + 1 in
      (* the grader checks this as its own test right after lo-compile returns *)
      let wasm = wasm_path r.job in
      let no_wasm =
        Stage.equal stage Compile
        && not
             (Sys_unix.file_exists_exn wasm
             && Int64.(Core_unix.((stat wasm).st_size) > 0L))
      in
      if Invocation_result.exited_zero result && no_wasm then
        Finished
          (finish r.job ~since:r.since ~results (Fail "no .wasm produced"))
      else if
        next < List.length r.job.invocations
        && Invocation_result.exited_zero result
      then Still_running (spawn r.job ~since:r.since ~index:next ~results)
      else
        Finished
          (finish r.job ~since:r.since ~results
             (judge r.job (List.rev results)))

let cancel (r : running) : finished =
  kill r.pid;
  finish r.job ~since:r.since ~results:r.results (Skipped "cancelled")

let skip (job : pending) : finished =
  finish job ~since:(now ()) ~results:[] (Skipped "cancelled")
