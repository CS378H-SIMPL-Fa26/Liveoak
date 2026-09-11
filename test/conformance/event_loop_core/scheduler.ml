open Core

type t = {
  cfg : Config.t;
  pool : unit Lwt_pool.t;
  newest_first : Job_handle.t list;
}

let create (cfg : Config.t) =
  {
    cfg;
    pool = Lwt_pool.create cfg.jobs (fun () -> Lwt.return_unit);
    newest_first = [];
  }

let submit t handle =
  {
    t with
    newest_first = Job_handle.start t.cfg t.pool handle :: t.newest_first;
  }

let handles t = List.rev t.newest_first

let is_finished t =
  List.for_all t.newest_first ~f:(fun h ->
      match Job_handle.status h with
      | Finished _ -> true
      | Pending | Running _ -> false)

let wait t = Lwt_list.iter_p Job_handle.wait t.newest_first
let cancel t = List.iter t.newest_first ~f:Job_handle.cancel
