module Live = Mir_liveness

type t = {
  homes : X86.Address.t Mir.Vreg_map.t;
  roots : (Mir.Vreg.t * X86.Address.t) list;
  return_home : X86.Address.t option;
  saved_registers : (Register.t * X86.Address.t) list;
  size : int;
  shadow_frame : X86.Address.t option;
}

let below_rbp offset = X86.Address.base_disp Register.Rbp (-offset)

(* Pointers live before some call: the values a collection may see. *)
let live_at_calls liveness =
  List.fold_left
    (fun live (facts : Live.instruction_facts) ->
      match facts.operation with
      | Instruction (Mir.Call _) | Terminator (Mir.Abort _) ->
          Mir.Vreg_set.union live
            (Mir.Vreg_set.filter
               (fun (v : Mir.Vreg.t) -> v.ty = TPtr)
               facts.before)
      | _ -> live)
    Mir.Vreg_set.empty
    (Live.instructions liveness)

let create (f : Mir.func) liveness allocation =
  let spilled v = Allocation.location allocation v = Allocation.Stack in
  let live_at_calls = live_at_calls liveness in
  let rooted, ordinary =
    List.partition
      (fun (v : Mir.Vreg.t) ->
        v.ty = TPtr && (spilled v || Mir.Vreg_set.mem v live_at_calls))
      f.vregs
  in
  let ordinary = List.filter spilled ordinary in
  let slot = Abi.slot_size in
  (* From rbp down: ordinary homes, the return slot, register saves, and the
     shadow frame, whose roots follow its header. *)
  let ordinary_count = List.length ordinary + if f.ret = TVoid then 0 else 1 in
  let saved = Allocation.used_callee_saved allocation in
  let unshadowed = slot * (ordinary_count + List.length saved) in
  let shadow_bytes =
    if rooted = [] then 0
    else Abi.shadow_header_size + (slot * List.length rooted)
  in
  let size = Abi.align (unshadowed + shadow_bytes) Abi.stack_alignment in
  let homes = List.mapi (fun i v -> (v, below_rbp (slot * (i + 1)))) ordinary in
  let roots =
    List.mapi
      (fun i v -> (v, below_rbp (size - Abi.shadow_root_offset i)))
      rooted
  in
  {
    homes =
      List.fold_left
        (fun map (v, address) ->
          if spilled v then Mir.Vreg_map.add v address map else map)
        Mir.Vreg_map.empty (homes @ roots);
    roots;
    return_home =
      (if f.ret = TVoid then None
       else Some (below_rbp (slot * (List.length ordinary + 1))));
    saved_registers =
      List.mapi
        (fun i register ->
          (register, below_rbp (slot * (ordinary_count + i + 1))))
        saved;
    size;
    shadow_frame = (if rooted = [] then None else Some (below_rbp size));
  }

let home t v =
  match Mir.Vreg_map.find_opt v t.homes with
  | Some address -> address
  | None ->
      invalid_arg (Format.asprintf "native frame: %a has no home" Mir.pp_vreg v)

let roots t = t.roots
let return_home t = t.return_home
let saved_registers t = t.saved_registers
let size t = t.size
let shadow_frame t = t.shadow_frame
let root_count t = List.length t.roots
