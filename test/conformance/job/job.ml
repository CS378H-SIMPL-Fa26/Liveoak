module Unix_ = Unix
open Core

type t = { test : Lo_testcase.t; mode : Mode.t } [@@deriving equal]

type step = {
  name : string;
  command : Lwt_process.command;
  input : string option;
  program : bool;
      (** the step runs the test program: stdin, stdout and exit are its own *)
}

type step_result = {
  step : step;
  status : Unix_.process_status;
  seconds : float;
  stdout : string;
  stderr : string;
}

let create (test : Lo_testcase.t) (mode : Mode.t) : t = { test; mode }
let test t = t.test
let mode t = t.mode
let dir t (cfg : Config.t) = Output_dir.test_dir cfg t.test
let object_file t cfg = dir t cfg ^/ t.test.name ^ Constants.object_extension
let native_file t cfg = dir t cfg ^/ t.test.name ^ Constants.native_extension
let name (step : step) = step.name
let command (step : step) = step.command
let input (step : step) = step.input
let runs_program (step : step) = step.program

let step_result step status ~seconds ~stdout ~stderr =
  { step; status; seconds; stdout; stderr }

let succeeded r =
  match r.status with
  | Unix_.WEXITED 0 -> true
  | Unix_.WEXITED _ | Unix_.WSIGNALED _ | Unix_.WSTOPPED _ -> false

let steps t (cfg : Config.t) : step list =
  let open Constants in
  let test = t.test in
  let tool name argv =
    {
      name;
      command = (List.hd_exn argv, Array.of_list argv);
      input = None;
      program = false;
    }
  in
  let program name argv =
    { (tool name argv) with input = test.input; program = true }
  in
  (* The subcommand, then the level's flags, then the rest. *)
  let liveoakc subcommand rest =
    (compiler :: subcommand :: Lo_testcase.Level.compiler_flags test.level)
    @ rest
  in
  let obj = object_file t cfg
  and wasm = dir t cfg ^/ test.name ^ wasm_extension
  and native = native_file t cfg in
  match (t.mode, test.category) with
  | Check, _ -> [ tool "check" (liveoakc "check" [ test.source ]) ]
  | Interpret, _ ->
      [ program "interpret" (liveoakc "interpret" [ test.source ]) ]
  | Compile, Invalid _ ->
      [ tool "compile" (liveoakc "compile" [ test.source; "-o"; obj ]) ]
  | Compile, (Valid _ | Runtime_abort _) ->
      [
        tool "compile" (liveoakc "compile" [ test.source; "-o"; obj ]);
        tool "link"
          ((wasm_ld :: wasm_ld_flags) @ [ obj; cfg.runtime_lib; "-o"; wasm ]);
        program "run" [ wasmrun; wasm ];
      ]
  | Native, Invalid _ ->
      [
        tool "native"
          (liveoakc "native-compile"
             [
               test.source; "-o"; native; "-runtime-lib"; cfg.native_runtime_lib;
             ]);
      ]
  | Native, (Valid _ | Runtime_abort _) ->
      [
        tool "native"
          (liveoakc "native-compile"
             [
               test.source; "-o"; native; "-runtime-lib"; cfg.native_runtime_lib;
             ]);
        program "run" [ native ];
      ]

let exit_code r =
  match r.status with
  | Unix_.WEXITED n -> Some n
  | Unix_.WSIGNALED _ | Unix_.WSTOPPED _ -> None

let exit_string r =
  match r.status with
  | Unix_.WEXITED n -> Int.to_string n
  | Unix_.WSIGNALED s | Unix_.WSTOPPED s -> sprintf "signal %d" s

(* [exit] is the required status, or [None] for any non-zero. A process can
   only return 0-255. *)
let verify t (results : step_result list) : Verdict.t =
  let first_line s =
    match String.split_lines s with l :: _ -> String.strip l | [] -> ""
  in
  (* the compiler names the file by the path it was given; the name will do *)
  let diagnostic r =
    match first_line r.stderr with
    | "" -> ""
    | line -> (
        ": "
        ^
        match String.chop_prefix line ~prefix:t.test.source with
        | Some rest -> Filename.basename t.test.source ^ rest
        | None -> line)
  in
  (* a step is named only when it is not the mode itself: link and run *)
  let where r =
    if String.equal r.step.name (Mode.name t.mode) then ""
    else r.step.name ^ ": "
  in
  (* the tool printed its usage or rejected the subcommand: this mode is not
     implemented *)
  let unavailable r =
    let stderr = String.lowercase r.stderr in
    String.is_substring stderr ~substring:"unknown subcommand"
    ||
    match exit_code r with
    | Some 2 -> String.is_substring stderr ~substring:"usage"
    | Some _ | None -> String.is_prefix (String.strip stderr) ~prefix:"usage:"
  in
  let exit_ok exit r =
    match (exit, exit_code r) with
    | Some want, Some got -> got = want
    | None, Some got -> got <> 0
    | (Some _ | None), None -> false
  in
  let must = function
    | Some n -> sprintf "must be %d" n
    | None -> "must be non-zero"
  in
  let rejected r ~code ~exit : Verdict.t =
    if not (exit_ok exit r) then
      Fail
        (sprintf "%sexit %s, %s%s" (where r) (exit_string r) (must exit)
           (diagnostic r))
    else
      match code with
      | Some code when not (String.is_substring r.stderr ~substring:code) ->
          Fail (sprintf "%sstderr lacks %s%s" (where r) code (diagnostic r))
      | Some _ | None -> Pass
  in
  let exits_zero r : Verdict.t =
    if exit_ok (Some 0) r then Pass
    else
      Fail
        (sprintf "%sexit %s, must be 0%s" (where r) (exit_string r)
           (diagnostic r))
  in
  let ran r ~exit ~stderr : Verdict.t =
    let stdout =
      match t.test.expected_out with
      | Some file -> Some (In_channel.read_all file)
      | None -> None
    in
    let stdout_ok =
      match stdout with Some want -> String.equal r.stdout want | None -> true
    in
    let stderr_ok =
      match stderr with
      | Some s -> String.is_substring r.stderr ~substring:s
      | None -> true
    in
    if not (exit_ok exit r) then
      Fail (sprintf "%sexit %s, %s" (where r) (exit_string r) (must exit))
    else if not stdout_ok then
      Fail (sprintf "%sstdout differs from expected.out" (where r))
    else if not stderr_ok then
      Fail
        (sprintf "%sstderr lacks %S" (where r)
           (Option.value stderr ~default:""))
    else Pass
  in
  let abort_exit : Lo_testcase.Category.exit_code -> int option = function
    | Code n -> Some (n land 255)
    | Wasm_trap -> None
  in
  match (t.mode, t.test.category, results) with
  | _, _, [] -> Error "nothing ran"
  | _, _, first :: _ when unavailable first ->
      let names_it l =
        String.is_substring (String.lowercase l) ~substring:"unknown subcommand"
      in
      let reason =
        match List.find (String.split_lines first.stderr) ~f:names_it with
        | Some line -> String.strip line
        | None -> first_line first.stderr
      in
      Error (sprintf "%sunavailable: %s" (where first) reason)
  (* the grader gives no credit for a rejection that is not exit 1 from check *)
  | Check, Invalid { error_code }, [ check ] ->
      rejected check ~code:error_code ~exit:(Some 1)
  | (Interpret | Compile | Native), Invalid { error_code }, [ compiler ] ->
      rejected compiler ~code:error_code ~exit:None
  | Check, (Valid _ | Runtime_abort _), [ check ] -> exits_zero check
  | Interpret, Valid { return_value }, [ run ]
  | Compile, Valid { return_value }, [ _; _; run ] ->
      ran run ~exit:(Some (return_value land 255)) ~stderr:None
  | Native, Valid { return_value }, [ _; run ] ->
      ran run ~exit:(Some (return_value land 255)) ~stderr:None
  | Interpret, Runtime_abort { exit; stderr_substring }, [ run ]
  | Compile, Runtime_abort { exit; stderr_substring }, [ _; _; run ] ->
      ran run ~exit:(abort_exit exit) ~stderr:stderr_substring
  | Native, Runtime_abort { exit; stderr_substring }, [ _; run ] ->
      ran run ~exit:(abort_exit exit) ~stderr:stderr_substring
  (* the toolchain failed before the program ran *)
  | Compile, (Valid _ | Runtime_abort _), ([ stopped ] | [ _; stopped ]) ->
      exits_zero stopped
  | Native, (Valid _ | Runtime_abort _), [ stopped ] -> exits_zero stopped
  | _, _, _ :: _ :: _ -> Error "more processes ran than the job has"

module Result_file = struct
  type step = {
    name : string;
    seconds : float;
    exit : string;
    stdout : string;
    stderr : string;
  }
  [@@deriving sexp]

  type t = {
    mode : Mode.t;
    verdict : Verdict.t;
    seconds : float;
    category : Lo_testcase.Category.t;
    steps : step list;
  }
  [@@deriving sexp]
end

let dump t (cfg : Config.t) ~(verdict : Verdict.t) ~(seconds : float)
    (results : step_result list) : unit =
  let record r : Result_file.step =
    {
      name = r.step.name;
      seconds = r.seconds;
      exit = exit_string r;
      stdout = r.stdout;
      stderr = r.stderr;
    }
  in
  let result : Result_file.t =
    {
      mode = t.mode;
      verdict;
      seconds;
      category = t.test.category;
      steps = List.map results ~f:record;
    }
  in
  Out_channel.write_all
    (dir t cfg ^/ Mode.name t.mode ^ Constants.result_extension)
    ~data:(Sexp.to_string_hum (Result_file.sexp_of_t result) ^ "\n");
  (* the object is the compile job's alone; other modes' jobs share the folder *)
  match t.mode with
  | Compile ->
      if Sys_unix.file_exists_exn (object_file t cfg) then
        Sys_unix.remove (object_file t cfg)
  | Native ->
      if Sys_unix.file_exists_exn (native_file t cfg) then
        Sys_unix.remove (native_file t cfg)
  | Check | Interpret -> ()

let step r = r.step
let seconds r = r.seconds
let stdout r = r.stdout
let stderr r = r.stderr
