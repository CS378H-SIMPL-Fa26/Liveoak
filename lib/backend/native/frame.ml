module Loir = Liveoak_ir.Loir

type stack_slot = { offset : int }
type home = { offset : int; ty : Loir.ty }

type t = {
  homes : (string * home) list;
  frame_size : int;
  shadow_base : int option;
  root_count : int;
  return_home : home option;
  saved_registers : (Register.t * stack_slot) list;
}

let create (f : Loir.Func.t) ~allocation =
  Allocation.validate allocation f;
  let homed prefix constructor declarations =
    List.filter_map
      (fun (name, ty) ->
        match Allocation.location allocation (constructor name) with
        | Allocation.Stack -> Some (prefix ^ name, ty)
        | Allocation.Register _ ->
            if Abi.is_ptr ty then Some (prefix ^ name, ty) else None)
      declarations
  in
  let bindings =
    homed "v:" (fun name -> Allocation.Vreg.Var name) (f.params @ f.locals)
    @ homed "t:" (fun name -> Allocation.Vreg.Temp name) f.temps
    |> List.fold_left
         (fun acc ((name, _) as binding) ->
           if List.mem_assoc name acc then acc else acc @ [ binding ])
         []
  in
  let roots, ordinary =
    List.partition (fun (_, ty) -> Abi.is_ptr ty) bindings
  in
  let ordinary =
    if f.ret = Loir.TVoid then ordinary else ordinary @ [ ("$return", f.ret) ]
  in
  let ordinary_bytes = Abi.slot_size * List.length ordinary in
  let saved_registers =
    Allocation.used_callee_saved allocation
    |> List.mapi (fun i reg ->
        (reg, { offset = ordinary_bytes + (Abi.slot_size * (i + 1)) }))
  in
  let save_bytes = Abi.slot_size * List.length saved_registers in
  let shadow_bytes =
    if roots = [] then 0
    else Abi.shadow_header_size + (Abi.slot_size * List.length roots)
  in
  let frame_size =
    Abi.align (ordinary_bytes + save_bytes + shadow_bytes) Abi.stack_alignment
  in
  let ordinary_homes =
    List.mapi
      (fun i (name, ty) -> (name, { offset = Abi.slot_size * (i + 1); ty }))
      ordinary
  in
  let shadow_base = if roots = [] then None else Some frame_size in
  let root_homes =
    List.mapi
      (fun i (name, ty) ->
        (name, { offset = frame_size - Abi.shadow_root_offset i; ty }))
      roots
  in
  {
    homes = ordinary_homes @ root_homes;
    saved_registers;
    frame_size;
    shadow_base;
    root_count = List.length roots;
    return_home = List.assoc_opt "$return" ordinary_homes;
  }

let home frame name =
  match List.assoc_opt name frame.homes with
  | Some h -> h
  | None -> failwith ("native backend: no stack home for " ^ name)

let var_home frame name = home frame ("v:" ^ name)
let temp_home frame name = home frame ("t:" ^ name)
let offset (h : home) = h.offset
let ty (h : home) = h.ty
let size f = f.frame_size
let shadow_base f = f.shadow_base
let root_count f = f.root_count
let return_home f = f.return_home
let saved_registers f = f.saved_registers
let slot_offset (slot : stack_slot) = slot.offset
