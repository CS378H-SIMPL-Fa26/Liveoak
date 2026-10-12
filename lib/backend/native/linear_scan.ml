module Live = Mir_liveness

type interval = {
  vreg : Mir.Vreg.t;
  start : int;
  end_exclusive : int;
  crosses_call : bool;
}

let start_order a b =
  let order = Int.compare a.start b.start in
  if order <> 0 then order
  else
    let order = Int.compare a.end_exclusive b.end_exclusive in
    if order <> 0 then order else Mir.Vreg.compare a.vreg b.vreg

(* The interval to spill first: the one that ends last, and of equal ends the
   one that started earlier, so the register it frees stays free longest. *)
let spill_order a b =
  let order = Int.compare a.end_exclusive b.end_exclusive in
  if order <> 0 then order
  else
    let order = Int.compare b.start a.start in
    if order <> 0 then order else Mir.Vreg.compare a.vreg b.vreg

let intervals (f : Mir.func) liveness =
  let crossing = Live.crosses_call liveness in
  let is_param v = List.exists (Mir.Vreg.equal v) f.params in
  Live.intervals liveness |> Mir.Vreg_map.bindings
  |> List.map (fun (vreg, (live : Live.live_interval)) ->
      let start = if is_param vreg then 0 else live.first in
      let end_exclusive =
        match Live.facts_at_position liveness live.last with
        | Some facts when Mir.Vreg_set.mem vreg facts.def -> live.last + 1
        | _ -> live.last
      in
      {
        vreg;
        start;
        end_exclusive = max end_exclusive (start + 1);
        crosses_call = is_param vreg || Mir.Vreg_set.mem vreg crossing;
      })
  |> List.sort start_order

type active = { interval : interval; register : Register.t }

let check_pool name pool default =
  if
    List.length (List.sort_uniq compare pool) <> List.length pool
    || List.exists (fun r -> not (List.mem r default)) pool
  then invalid_arg ("native allocation: invalid " ^ name ^ " pool")

let allocate ?(caller_saved = Allocation.caller_saved)
    ?(callee_saved = Allocation.callee_saved) f liveness =
  check_pool "caller-saved" caller_saved Allocation.caller_saved;
  check_pool "callee-saved" callee_saved Allocation.callee_saved;
  let allowed interval =
    if interval.crosses_call then callee_saved else caller_saved @ callee_saved
  in
  let rec scan allocation active = function
    | [] -> allocation
    | current :: rest -> (
        (* Expire: a span ending at the new start has handed its register on. *)
        let active =
          List.filter (fun a -> a.interval.end_exclusive > current.start) active
        in
        let allowed = allowed current in
        let held register =
          List.exists (fun a -> a.register = register) active
        in
        match List.find_opt (fun r -> not (held r)) allowed with
        | Some register ->
            scan
              (Allocation.assign allocation current.vreg register)
              ({ interval = current; register } :: active)
              rest
        | None -> (
            let candidates =
              List.filter (fun a -> List.mem a.register allowed) active
              |> List.sort (fun a b -> spill_order b.interval a.interval)
            in
            match candidates with
            | victim :: _ when spill_order victim.interval current > 0 ->
                let allocation =
                  Allocation.assign
                    (Allocation.spill allocation victim.interval.vreg)
                    current.vreg victim.register
                in
                let active =
                  { interval = current; register = victim.register }
                  :: List.filter (fun a -> a != victim) active
                in
                scan allocation active rest
            | _ -> scan allocation active rest))
  in
  scan (Allocation.spill_everything f) [] (intervals f liveness)
