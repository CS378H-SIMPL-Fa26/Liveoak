module Loir = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Liveness = Liveoak_ir.Loir_liveness

type prepared = { func : Loir.Func.t; cfg : Cfg.t; liveness : Liveness.t }
type allocated = { func : Loir.Func.t; allocation : Allocation.t }

type error =
  | Cfg_errors of Cfg.error list
  | Liveness_error of Liveness.error
  | Invalid_register_pool
  | Invalid_declarations of string

let prepare (func : Loir.Func.t) =
  let open Core.Result.Let_syntax in
  let build_cfg func =
    Result.map_error (fun errors -> Cfg_errors errors) (Cfg.build func)
  in
  let%bind cfg = build_cfg func in
  let reachable = Cfg.reachable cfg in
  let blocks =
    List.filter
      (fun (block : Loir.Block.t) -> Cfg.Label_set.mem block.label reachable)
      func.blocks
  in
  let func = { func with blocks } in
  let%bind cfg = build_cfg func in
  let%map liveness =
    Result.map_error
      (fun error -> Liveness_error error)
      (Liveness.analyze func cfg)
  in
  { func; cfg; liveness }

let compare_interval (a, (left : Liveness.live_interval))
    (b, (right : Liveness.live_interval)) =
  let order = Int.compare left.first right.first in
  if order <> 0 then order
  else
    let order = Int.compare left.last right.last in
    if order <> 0 then order else Liveness.Vreg.compare a b

let intervals prepared =
  Liveness.intervals prepared.liveness
  |> Liveness.Vreg_map.bindings |> List.sort compare_interval

let start (prepared : prepared) vreg (interval : Liveness.live_interval) =
  match vreg with
  | Allocation.Vreg.Var name when List.mem_assoc name prepared.func.params -> 0
  | _ -> interval.first

let held_end prepared vreg (interval : Liveness.live_interval) =
  match Liveness.facts_at_position prepared.liveness interval.last with
  | Some facts when Liveness.Vreg_set.mem vreg facts.def -> interval.last + 1
  | _ -> interval.last

let start_order prepared (a, left) (b, right) =
  let order = Int.compare (start prepared a left) (start prepared b right) in
  if order <> 0 then order
  else
    let order =
      Int.compare (held_end prepared a left) (held_end prepared b right)
    in
    if order <> 0 then order else Liveness.Vreg.compare a b

let end_order prepared (a, left) (b, right) =
  let order =
    Int.compare (held_end prepared a left) (held_end prepared b right)
  in
  if order <> 0 then order
  else
    (* The earlier start loses when ends tie (lecture 11, slide 8). *)
    let order = Int.compare (start prepared b right) (start prepared a left) in
    if order <> 0 then order else Liveness.Vreg.compare a b

type active = {
  vreg : Allocation.Vreg.t;
  interval : Liveness.live_interval;
  register : Register.t;
}

let allocation_intervals prepared =
  intervals prepared
  |> List.filter (fun (vreg, _) ->
      match Liveness.type_of_vreg prepared.liveness vreg with
      | Some (Loir.TInt | Loir.TBool | Loir.TPtr) -> true
      | _ -> false)
  |> List.sort (start_order prepared)

let activate prepared active (vreg, interval) register =
  { vreg; interval; register } :: active
  |> List.sort (fun a b ->
      end_order prepared (a.vreg, a.interval) (b.vreg, b.interval))

let scan_intervals registers prepared initial =
  let rec scan allocation active = function
    | [] -> allocation
    | ((vreg, interval) as current) :: remaining -> (
        let position = start prepared vreg interval in
        let active =
          List.filter
            (fun entry ->
              held_end prepared entry.vreg entry.interval > position)
            active
        in
        let free =
          List.find_opt
            (fun reg ->
              not (List.exists (fun entry -> entry.register = reg) active))
            registers
        in
        match free with
        | Some register ->
            let allocation = Allocation.assign allocation vreg register in
            scan allocation
              (activate prepared active current register)
              remaining
        | None -> (
            match List.rev active with
            | victim :: rest
              when end_order prepared (victim.vreg, victim.interval) current > 0
              ->
                let allocation = Allocation.spill allocation victim.vreg in
                let allocation =
                  Allocation.assign allocation vreg victim.register
                in
                scan allocation
                  (activate prepared (List.rev rest) current victim.register)
                  remaining
            | _ -> scan allocation active remaining))
  in
  scan initial [] (allocation_intervals prepared)

let allocate ?(registers = Allocation.registers) func =
  let open Core.Result.Let_syntax in
  let%bind () =
    if
      List.length (List.sort_uniq compare registers) <> List.length registers
      || List.exists
           (fun reg -> not (List.mem reg Allocation.registers))
           registers
    then Error Invalid_register_pool
    else Ok ()
  in
  let%bind prepared = prepare func in
  let%map initial =
    try Ok (Allocation.spill_everything prepared.func)
    with Invalid_argument message -> Error (Invalid_declarations message)
  in
  {
    func = prepared.func;
    allocation = scan_intervals registers prepared initial;
  }

let pp_error formatter = function
  | Cfg_errors errors ->
      Format.pp_print_list
        ~pp_sep:(fun formatter () -> Format.fprintf formatter "; ")
        Cfg.pp_error formatter errors
  | Liveness_error error -> Liveness.pp_error formatter error
  | Invalid_register_pool ->
      Format.pp_print_string formatter
        "registers must be a unique subset of the allocation pool"
  | Invalid_declarations message -> Format.pp_print_string formatter message
