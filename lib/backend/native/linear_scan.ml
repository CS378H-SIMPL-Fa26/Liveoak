module Loir = Liveoak_ir.Loir
module Liveness = Liveoak_ir.Loir_liveness

type prepared = Prepared_function.t
type allocated = { func : Loir.Func.t; allocation : Allocation.t }

type error =
  | Preparation_error of Prepared_function.error
  | Invalid_register_pool
  | Invalid_declarations of string

let compare_interval (a, (left : Liveness.live_interval))
    (b, (right : Liveness.live_interval)) =
  let order = Int.compare left.first right.first in
  if order <> 0 then order
  else
    let order = Int.compare left.last right.last in
    if order <> 0 then order else Liveness.Vreg.compare a b

let intervals prepared =
  Liveness.intervals (Prepared_function.liveness prepared)
  |> Liveness.Vreg_map.bindings |> List.sort compare_interval

let start (prepared : prepared) vreg (interval : Liveness.live_interval) =
  match vreg with
  | Allocation.Vreg.Var name
    when List.mem_assoc name (Prepared_function.func prepared).params ->
      0
  | _ -> interval.first

let held_end prepared vreg (interval : Liveness.live_interval) =
  match
    Liveness.facts_at_position
      (Prepared_function.liveness prepared)
      interval.last
  with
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
      match
        Liveness.type_of_vreg (Prepared_function.liveness prepared) vreg
      with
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

let allocate_prepared ?(registers = Allocation.registers) prepared =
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
  let%map initial =
    try Ok (Allocation.spill_everything (Prepared_function.func prepared))
    with Invalid_argument message -> Error (Invalid_declarations message)
  in
  scan_intervals registers prepared initial

let allocate ?registers func =
  let open Core.Result.Let_syntax in
  let%bind prepared =
    Result.map_error
      (fun error -> Preparation_error error)
      (Prepared_function.create func)
  in
  let%map allocation = allocate_prepared ?registers prepared in
  { func = Prepared_function.func prepared; allocation }

let pp_error formatter = function
  | Preparation_error error -> Prepared_function.pp_error formatter error
  | Invalid_register_pool ->
      Format.pp_print_string formatter
        "registers must be a unique subset of the allocation pool"
  | Invalid_declarations message -> Format.pp_print_string formatter message
