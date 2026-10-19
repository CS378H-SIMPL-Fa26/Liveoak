module Live = Mir_liveness

type location = Register of Register.t | Stack
type piece = { ranges : Live.range list; location : location }
type t = piece list Mir.Vreg_map.t

let callee_saved = Register.[ Rbx; R12; R13; R14; R15 ]
let caller_saved = Register.[ Rcx; Rsi; Rdi; R8; R9; Rdx; Rax ]
let registers = caller_saved @ callee_saved

let first piece =
  match piece.ranges with
  | { from; _ } :: _ -> from
  | [] -> invalid_arg "native allocation: an empty piece"

let covers piece point =
  List.exists
    (fun { Live.from; until } -> from <= point && point < until)
    piece.ranges

let overlap a b =
  List.exists
    (fun { Live.from; until } ->
      List.exists
        (fun { Live.from = from'; until = until' } ->
          from < until' && from' < until)
        b.ranges)
    a.ranges

let make bindings =
  List.fold_left
    (fun allocation (vreg, pieces) ->
      List.iter
        (fun piece ->
          match piece.location with
          | Register r when not (List.mem r registers) ->
              invalid_arg
                "native allocation: register is not in the allocation pool"
          | _ -> ())
        pieces;
      List.iteri
        (fun i a ->
          List.iteri
            (fun j b ->
              if i < j && overlap a b then
                invalid_arg
                  (Format.asprintf "native allocation: pieces of %a overlap"
                     Mir.pp_vreg vreg))
            pieces)
        pieces;
      let pieces =
        List.filter (fun piece -> piece.ranges <> []) pieces
        |> List.sort (fun a b -> Int.compare (first a) (first b))
      in
      Mir.Vreg_map.add vreg pieces allocation)
    Mir.Vreg_map.empty bindings

let spill_everything (f : Mir.func) =
  make
    (List.map
       (fun v ->
         ( v,
           [ { ranges = [ { from = 0; until = max_int } ]; location = Stack } ]
         ))
       f.vregs)

let pieces allocation v =
  Option.value (Mir.Vreg_map.find_opt v allocation) ~default:[]

let location_at allocation v point =
  List.find_opt (fun piece -> covers piece point) (pieces allocation v)
  |> Option.map (fun piece -> piece.location)

let spilled allocation v =
  List.exists (fun piece -> piece.location = Stack) (pieces allocation v)

let used_callee_saved allocation =
  List.filter
    (fun register ->
      Mir.Vreg_map.exists
        (fun _ pieces ->
          List.exists (fun piece -> piece.location = Register register) pieces)
        allocation)
    callee_saved
