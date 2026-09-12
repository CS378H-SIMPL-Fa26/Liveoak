module Unix_ = Unix
open Core
open Lwt.Infix

type outcome = {
  verdict : Verdict.t;
  seconds : float;
  results : Job.step_result list;
}

type t = {
  job : Job.t;
  started : float option ref;  (** set when the handle gets a slot *)
  cancelled : bool ref;
  child : Lwt_process.process_full option ref;
      (** the process in flight, to kill *)
  outcome : outcome Lwt.t option;  (** [None] until started *)
}

type status =
  | Pending
  | Running of { since : float }
  | Finished of { verdict : Verdict.t; seconds : float }

let create job =
  {
    job;
    started = ref None;
    cancelled = ref false;
    child = ref None;
    outcome = None;
  }

let job t = t.job

let status t =
  match t.outcome with
  | None -> Pending
  | Some promise -> (
      match (Lwt.state promise, !(t.started)) with
      | Return { verdict; seconds; _ }, _ -> Finished { verdict; seconds }
      | Fail exn, _ ->
          Finished { verdict = Error (Exn.to_string exn); seconds = 0. }
      | Sleep, Some since -> Running { since }
      | Sleep, None -> Pending)

let results t =
  match Option.map t.outcome ~f:Lwt.state with
  | Some (Return outcome) -> outcome.results
  | Some (Fail _ | Sleep) | None -> []

let now = Unix_.gettimeofday

(* feed the step its input, read both streams as it runs, kill it past the timeout *)
let exec (cfg : Config.t) t (step : Job.step) =
  let started = now () in
  let child = Lwt_process.open_process_full (Job.command step) in
  t.child := Some child;
  let feed =
    Lwt.catch
      (fun () ->
        (match Job.input step with
          | Some file -> Lwt_io.write child#stdin (In_channel.read_all file)
          | None -> Lwt.return_unit)
        >>= fun () -> Lwt_io.close child#stdin)
      (fun _ -> Lwt.return_unit)
  in
  let ran =
    Lwt.both feed
      (Lwt.both (Lwt_io.read child#stdout) (Lwt_io.read child#stderr))
    >>= fun ((), (stdout, stderr)) ->
    child#status >|= fun status -> `Exited (status, stdout, stderr)
  in
  Lwt.pick [ ran; (Lwt_unix.sleep cfg.timeout >|= fun () -> `Timed_out) ]
  >>= fun raced ->
  t.child := None;
  match raced with
  | `Timed_out ->
      child#terminate;
      child#close >|= fun _ -> `Timed_out
  | `Exited (status, stdout, stderr) ->
      child#close >|= fun _ ->
      `Exited
        (Job.step_result step status
           ~seconds:(now () -. started)
           ~stdout ~stderr)

(* the steps in order, stopping at the first failure; results newest first *)
let run (cfg : Config.t) pool t : outcome Lwt.t =
  Lwt_pool.use pool (fun () ->
      let since = now () in
      t.started := Some since;
      let finish verdict results =
        let seconds = now () -. since in
        let results = List.rev results in
        Job.dump t.job cfg ~verdict ~seconds results;
        Lwt.return { verdict; seconds; results }
      in
      let rec go results = function
        | [] -> finish (Job.verify t.job (List.rev results)) results
        | (step : Job.step) :: rest -> (
            exec cfg t step >>= function
            | `Timed_out ->
                finish
                  (Timeout
                     (sprintf "%s timed out (%.0fs)" (Job.name step) cfg.timeout))
                  results
            | `Exited result ->
                let results = result :: results in
                if !(t.cancelled) then finish (Skipped "cancelled") results
                else if Job.succeeded result && not (List.is_empty rest) then
                  go results rest
                else finish (Job.verify t.job (List.rev results)) results)
      in
      if !(t.cancelled) then finish (Skipped "cancelled") []
      else go [] (Job.steps t.job cfg))

let start cfg pool t =
  match t.outcome with
  | None -> { t with outcome = Some (run cfg pool t) }
  | Some _ -> t

let cancel t =
  t.cancelled := true;
  match !(t.child) with Some child -> child#terminate | None -> ()

let wait t =
  match t.outcome with
  | None -> Lwt.return_unit
  | Some promise ->
      Lwt.catch (fun () -> promise >|= fun _ -> ()) (fun _ -> Lwt.return_unit)
