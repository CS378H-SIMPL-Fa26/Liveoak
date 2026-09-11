open Core

type t = {
  order : Job.pending list;
  pending : Job.pending list;
  running : Job.running list;
  finished : Job.finished list;
}

let create (jobs : Job.pending list) : t =
  { order = jobs; pending = jobs; running = []; finished = [] }

let jobs t = t.order
let is_finished t = List.is_empty t.pending && List.is_empty t.running

let poll ~(parallelism : int) ~(timeout : float) (t : t) : t =
  let free = Int.max 0 (parallelism - List.length t.running) in
  let to_start, pending = List.split_n t.pending free in
  let still_running, finished =
    List.partition_map
      (t.running @ List.map to_start ~f:Job.start)
      ~f:(fun r ->
        match Job.poll ~timeout r with
        | Still_running r -> First r
        | Finished f -> Second f)
  in
  { t with pending; running = still_running; finished = t.finished @ finished }

let cancel (t : t) : t =
  let finished =
    t.finished
    @ List.map t.running ~f:Job.cancel
    @ List.map t.pending ~f:Job.skip
  in
  { t with pending = []; running = []; finished }

type status = Pending | Running of Job.running | Finished of Job.finished

let status t (job : Job.pending) : status =
  match
    List.find t.finished ~f:(fun f -> Job.same (Job.pending_of_finished f) job)
  with
  | Some f -> Finished f
  | None -> (
      match
        List.find t.running ~f:(fun r ->
            Job.same (Job.pending_of_running r) job)
      with
      | Some r -> Running r
      | None -> Pending)

let count t ~f =
  List.count t.finished ~f:(fun finished -> f (Job.verdict finished))
