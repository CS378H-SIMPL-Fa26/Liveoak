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

let rooted (f : Mir.func) liveness =
  let live = Live.live_at_calls liveness in
  List.filter
    (fun (v : Mir.Vreg.t) -> v.ty = TPtr && Mir.Vreg_set.mem v live)
    f.vregs

let create (f : Mir.func) liveness allocation =
  let rooted = rooted f liveness in
  let ordinary =
    List.filter
      (fun v ->
        Allocation.spilled allocation v
        && not (List.exists (Mir.Vreg.equal v) rooted))
      f.vregs
  in
  let slot = Abi.slot_size in
  (* The return slot keeps the result while the epilogue pops the shadow
     frame, a call that may overwrite rax. *)
  let return_slot = rooted <> [] && f.ret <> TVoid in
  (* From rbp down: ordinary homes, the return slot, register saves, and the
     shadow frame, whose roots follow its header. *)
  let ordinary_count = List.length ordinary + if return_slot then 1 else 0 in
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
        (fun map (v, address) -> Mir.Vreg_map.add v address map)
        Mir.Vreg_map.empty (homes @ roots);
    roots;
    return_home =
      (if return_slot then Some (below_rbp (slot * (List.length ordinary + 1)))
       else None);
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
