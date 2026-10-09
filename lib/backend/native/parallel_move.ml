type source =
  | Register of Register.t
  | Immediate of int64
  | Memory of X86.Address.t
  | Address of X86.Address.t

type move = { dst : Register.t; src : source; width : Register.width }

let reads register move = move.src = Register register

let perform b move =
  match move.src with
  | Register src ->
      (* A whole register: its upper half may be part of the value. *)
      if src <> move.dst then X86.mov b ~width:W64 ~dst:move.dst ~src
  | Immediate n -> X86.immediate b ~width:move.width ~dst:move.dst n
  | Memory address -> X86.load b ~width:move.width ~dst:move.dst ~src:address
  | Address address -> X86.lea b ~dst:move.dst ~src:address

let rec emit b ~scratch moves =
  let moves = List.filter (fun m -> m.src <> Register m.dst) moves in
  match moves with
  | [] -> ()
  | _ -> (
      (* A move whose destination no other move still reads can go now. *)
      let free m =
        not (List.exists (fun other -> other != m && reads m.dst other) moves)
      in
      match List.find_opt free moves with
      | Some m ->
          perform b m;
          emit b ~scratch (List.filter (fun other -> other != m) moves)
      | None -> (
          (* Every destination is still read: a cycle. Park one source. *)
          match
            List.find_map
              (fun m -> match m.src with Register r -> Some r | _ -> None)
              moves
          with
          | Some parked ->
              X86.mov b ~width:W64 ~dst:scratch ~src:parked;
              emit b ~scratch
                (List.map
                   (fun m ->
                     if reads parked m then { m with src = Register scratch }
                     else m)
                   moves)
          | None -> assert false))
