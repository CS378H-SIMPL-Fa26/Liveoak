module Loir = Liveoak_ir.Loir
module Liveness = Liveoak_ir.Loir_liveness

type allocated = { func : Loir.Func.t; allocation : Allocation.t }

type error =
  | Preparation_error of Prepared_function.error
  | Invalid_register_pool
  | Invalid_declarations of string

type interval = { vreg : Allocation.Vreg.t; start : int; end_exclusive : int }

let start_order a b =
  let order = Int.compare a.start b.start in
  if order <> 0 then order
  else
    let order = Int.compare a.end_exclusive b.end_exclusive in
    if order <> 0 then order else Liveness.Vreg.compare a.vreg b.vreg

let end_order a b =
  let order = Int.compare a.end_exclusive b.end_exclusive in
  if order <> 0 then order
  else
    (* Prefer spilling the earlier start when ends tie. The final vreg
       comparison makes both active ordering and victim selection deterministic. *)
    let order = Int.compare b.start a.start in
    if order <> 0 then order else Liveness.Vreg.compare a.vreg b.vreg

let allocation_intervals prepared =
  let liveness = Prepared_function.liveness prepared in
  let params = (Prepared_function.func prepared).params in
  Liveness.intervals liveness
  |> Liveness.Vreg_map.bindings
  |> List.filter_map (fun (vreg, (live : Liveness.live_interval)) ->
      match Liveness.type_of_vreg liveness vreg with
      | Some (Loir.TInt | Loir.TBool | Loir.TPtr) ->
          let start =
            match vreg with
            (* The prologue assigns every parameter before the body runs, so
               their registers must be distinct even when first uses differ. *)
            | Allocation.Vreg.Var name when List.mem_assoc name params -> 0
            | _ -> live.first
          in
          let end_exclusive =
            match Liveness.facts_at_position liveness live.last with
            (* A final write still executes even when its result is unused.
               Hold its register until the following position; it must not
               expire before that write executes. *)
            | Some facts when Liveness.Vreg_set.mem vreg facts.def ->
                live.last + 1
            (* The emitter reads operands before writing the result, allowing
               a last read to hand its register to that instruction's result. *)
            | _ -> live.last
          in
          Some { vreg; start; end_exclusive }
      | _ -> None)
  |> List.sort start_order

type active = { interval : interval; register : Register.t }

let activate active interval register =
  { interval; register } :: active
  |> List.sort (fun a b -> end_order a.interval b.interval)

let scan_intervals registers intervals initial =
  let rec scan allocation active = function
    | [] -> allocation
    | current :: remaining -> (
        let active =
          List.filter
            (fun entry -> entry.interval.end_exclusive > current.start)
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
            let allocation =
              Allocation.assign allocation current.vreg register
            in
            scan allocation (activate active current register) remaining
        | None -> (
            match List.rev active with
            | victim :: rest when end_order victim.interval current > 0 ->
                (* Locations apply to the whole function, and emission happens
                   after allocation. Eviction makes every access to the victim
                   use its stack home; no transfer at this position is needed. *)
                let allocation =
                  Allocation.spill allocation victim.interval.vreg
                in
                let allocation =
                  Allocation.assign allocation current.vreg victim.register
                in
                scan allocation
                  (activate (List.rev rest) current victim.register)
                  remaining
            | _ -> scan allocation active remaining))
  in
  scan initial [] intervals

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
  scan_intervals registers (allocation_intervals prepared) initial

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
