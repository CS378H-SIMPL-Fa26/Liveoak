module Live = Mir_liveness
module Label_map = Liveoak_ir.Loir_cfg.Label_map
module Label_set = Liveoak_ir.Loir_cfg.Label_set

type use = { at : int; needs_register : bool }

type piece = {
  id : int;
  vreg : Mir.Vreg.t;
  mutable ranges : Live.range list;
  mutable location : Allocation.location option;
}

let first piece = (List.hd piece.ranges).Live.from
let last piece = (List.nth piece.ranges (List.length piece.ranges - 1)).until

let covers piece point =
  List.exists
    (fun { Live.from; until } -> from <= point && point < until)
    piece.ranges

let intersects a b =
  List.exists
    (fun { Live.from; until } ->
      List.exists
        (fun { Live.from = from'; until = until' } ->
          from < until' && from' < until)
        b.ranges)
    a.ranges

(* The ranges before [point], and the ranges from it on. *)
let cut ranges point =
  List.fold_right
    (fun ({ Live.from; until } as range) (before, after) ->
      if until <= point then (range :: before, after)
      else if point <= from then (before, range :: after)
      else
        ( { range with until = point } :: before,
          { range with from = point } :: after ))
    ranges ([], [])

module Unhandled = Set.Make (struct
  type t = piece

  let compare a b =
    let order = Int.compare (first a) (first b) in
    if order <> 0 then order
    else
      let order = Int.compare (last a) (last b) in
      if order <> 0 then order else Int.compare a.id b.id
end)

(* Each block's loop depth: the number of natural loops that contain it. A
   loop's body is its header and every block that reaches one of its back
   edges without passing the header. *)
let loop_depths (f : Mir.func) liveness =
  let edges =
    List.concat_map
      (fun (block : Mir.block) ->
        List.map
          (fun target -> (block.label, target))
          (Mir.successors block.terminator))
      f.blocks
  in
  let predecessors label =
    List.filter_map
      (fun (source, target) -> if target = label then Some source else None)
      edges
  in
  let latches =
    List.fold_left
      (fun latches (source, header) ->
        Label_map.update header
          (fun sources -> Some (source :: Option.value sources ~default:[]))
          latches)
      Label_map.empty (Live.back_edges liveness)
  in
  let body header latches =
    let rec visit body = function
      | [] -> body
      | label :: rest when Label_set.mem label body -> visit body rest
      | label :: rest ->
          visit (Label_set.add label body) (predecessors label @ rest)
    in
    visit (Label_set.singleton header) latches
  in
  let bodies = Label_map.mapi body latches in
  List.fold_left
    (fun depths (block : Mir.block) ->
      Label_map.add block.label
        (Label_map.fold
           (fun _ body depth ->
             if Label_set.mem block.label body then depth + 1 else depth)
           bodies 0)
        depths)
    Label_map.empty f.blocks

let check_pool name pool default =
  if
    List.length (List.sort_uniq compare pool) <> List.length pool
    || List.exists (fun r -> not (List.mem r default)) pool
  then invalid_arg ("native allocation: invalid " ^ name ^ " pool")

let add_to map vreg item =
  Mir.Vreg_map.update vreg
    (fun items -> Some (item :: Option.value items ~default:[]))
    map

let find map vreg = Option.value (Mir.Vreg_map.find_opt vreg map) ~default:[]

(* Every read with whether it needs a register, and every read and write. *)
let uses_and_occurrences facts =
  let uses, occurrences =
    List.fold_left
      (fun (uses, occurrences) (facts : Live.instruction_facts) ->
        let needs_register =
          match facts.operation with
          | Instruction (Mir.Call _) | Terminator (Mir.Abort _) -> false
          | _ -> true
        in
        let at = Live.input facts.position in
        let uses, occurrences =
          Mir.Vreg_set.fold
            (fun vreg (uses, occurrences) ->
              ( add_to uses vreg { at; needs_register },
                add_to occurrences vreg at ))
            facts.use (uses, occurrences)
        in
        ( uses,
          Mir.Vreg_set.fold
            (fun vreg occurrences ->
              add_to occurrences vreg (Live.output facts.position))
            facts.def occurrences ))
      (Mir.Vreg_map.empty, Mir.Vreg_map.empty)
      facts
  in
  (Mir.Vreg_map.map List.rev uses, Mir.Vreg_map.map List.rev occurrences)

let allocate ?(caller_saved = Allocation.caller_saved)
    ?(callee_saved = Allocation.callee_saved) (f : Mir.func) liveness =
  check_pool "caller-saved" caller_saved Allocation.caller_saved;
  check_pool "callee-saved" callee_saved Allocation.callee_saved;
  let facts = Live.instructions liveness in
  let uses, occurrences = uses_and_occurrences facts in
  (* The first read at or after [from], within the piece, that needs a
     register; [max_int] when there is none. *)
  let next_use piece from =
    let until = last piece in
    match
      List.find_opt
        (fun use -> use.needs_register && from <= use.at && use.at < until)
        (find uses piece.vreg)
    with
    | Some use -> use.at
    | None -> max_int
  in
  (* The piece's last read or write before [point], or its first sub-point. *)
  let last_occurrence piece point =
    List.fold_left
      (fun latest at -> if latest < at && at < point then at else latest)
      (first piece)
      (find occurrences piece.vreg)
  in
  let calls =
    List.filter_map
      (fun (facts : Live.instruction_facts) ->
        match facts.operation with
        | Instruction (Mir.Call _) -> Some (facts.position, facts.def)
        | _ -> None)
      facts
  in
  let divisions =
    List.filter_map
      (fun (facts : Live.instruction_facts) ->
        match facts.operation with
        | Instruction (Mir.Div { rhs; _ }) ->
            Some (facts.position, facts.def, rhs)
        | _ -> None)
      facts
  in
  let shadow_frame = Frame.rooted f liveness <> [] in
  let crosses_call piece =
    (shadow_frame && covers piece 1)
    || List.exists
         (fun (position, def) ->
           covers piece (Live.input position)
           && covers piece (Live.output position)
           && not (Mir.Vreg_set.mem piece.vreg def))
         calls
  in
  (* A division computes in rax and rdx after loading the dividend into rax,
     so its divisor may be in neither. *)
  let crosses_division piece =
    List.exists
      (fun (position, def, divisor) ->
        covers piece (Live.input position)
        && (Mir.Vreg.equal piece.vreg divisor
           || covers piece (Live.output position)
              && not (Mir.Vreg_set.mem piece.vreg def)))
      divisions
  in
  let spans = Live.blocks liveness in
  let depths = loop_depths f liveness in
  (* Each block boundary, with the depth of the block that ends there. *)
  let boundaries =
    let rec pairs = function
      | (previous : Live.block_span) :: (next :: _ as rest) ->
          (Live.input next.first, Label_map.find previous.label depths)
          :: pairs rest
      | _ -> []
    in
    pairs spans
  in
  (* Where to cut a piece that must leave its register by [hi]: at the
     boundary after [lo] whose block is least deeply nested, the latest of
     equals, or else at [hi]. *)
  let cut_point ~lo ~hi =
    List.fold_left
      (fun best (point, depth) ->
        if lo < point && point <= hi then
          match best with
          | Some (_, best_depth) when best_depth < depth -> best
          | _ -> Some (point, depth)
        else best)
      None boundaries
    |> Option.fold ~none:hi ~some:fst
  in
  let next_id = ref 0 in
  let all = ref [] in
  let new_piece vreg ranges location =
    let piece = { id = !next_id; vreg; ranges; location } in
    incr next_id;
    all := piece :: !all;
    piece
  in
  let unhandled =
    ref
      (List.fold_left
         (fun unhandled vreg ->
           match Live.ranges liveness vreg with
           | [] -> unhandled
           | ranges -> Unhandled.add (new_piece vreg ranges None) unhandled)
         Unhandled.empty f.vregs)
  in
  let active = ref [] in
  let inactive = ref [] in
  (* The holder leaves its register at [point]: it waits in its stack home
     until its next use from [position] on that needs a register, where a new
     piece begins. *)
  let evict holder position =
    let point =
      cut_point ~lo:(last_occurrence holder position) ~hi:(position land lnot 1)
    in
    let kept, rest = cut holder.ranges point in
    let reload = next_use { holder with ranges = rest } position in
    let waiting, reloaded =
      if reload = max_int then (rest, []) else cut rest reload
    in
    holder.ranges <- kept;
    if waiting <> [] then ignore (new_piece holder.vreg waiting (Some Stack));
    if reloaded <> [] then
      unhandled :=
        Unhandled.add (new_piece holder.vreg reloaded None) !unhandled
  in
  let rec scan () =
    match Unhandled.min_elt_opt !unhandled with
    | None -> ()
    | Some current ->
        unhandled := Unhandled.remove current !unhandled;
        let position = first current in
        let live (piece, _) = last piece > position in
        let here (piece, _) = covers piece position in
        let still_active, now_inactive =
          List.partition here (List.filter live !active)
        in
        let reactivated, still_inactive =
          List.partition here (List.filter live !inactive)
        in
        active := still_active @ reactivated;
        inactive := now_inactive @ still_inactive;
        let allowed =
          if crosses_call current then callee_saved
          else if crosses_division current then
            List.filter
              (fun r -> not (List.mem r Register.[ Rax; Rdx ]))
              caller_saved
            @ callee_saved
          else caller_saved @ callee_saved
        in
        let holders register =
          List.filter (fun (_, r) -> r = register) !active
          @ List.filter
              (fun (piece, r) -> r = register && intersects piece current)
              !inactive
        in
        let take register =
          current.location <- Some (Allocation.Register register);
          active := (current, register) :: !active
        in
        (match List.find_opt (fun r -> holders r = []) allowed with
        | Some register -> take register
        | None -> (
            (* A holder read at this very sub-point cannot give way. *)
            let best =
              List.fold_left
                (fun best register ->
                  let use =
                    List.fold_left
                      (fun soonest (piece, _) ->
                        min soonest (next_use piece position))
                      max_int (holders register)
                  in
                  match best with
                  | _ when use <= position -> best
                  | Some (_, best_use) when best_use >= use -> best
                  | _ -> Some (register, use))
                None allowed
            in
            let own = next_use current position in
            match best with
            | Some (register, use) when own <= use ->
                List.iter
                  (fun ((piece, _) as holder) ->
                    evict piece position;
                    active := List.filter (fun h -> h != holder) !active;
                    inactive := List.filter (fun h -> h != holder) !inactive)
                  (holders register);
                take register
            | Some _ | None ->
                let reload =
                  if best = None then next_use current (position + 1) else own
                in
                current.location <- Some Stack;
                if reload <> max_int then (
                  let kept, rest = cut current.ranges reload in
                  current.ranges <- kept;
                  unhandled :=
                    Unhandled.add (new_piece current.vreg rest None) !unhandled)
            ));
        scan ()
  in
  scan ();
  List.fold_left
    (fun bindings piece ->
      match (piece.ranges, piece.location) with
      | [], _ -> bindings
      | ranges, Some location ->
          add_to bindings piece.vreg { Allocation.ranges; location }
      | _, None -> invalid_arg "native allocation: a piece left unallocated")
    Mir.Vreg_map.empty !all
  |> Mir.Vreg_map.bindings |> Allocation.make
