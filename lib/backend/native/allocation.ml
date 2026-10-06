module Loir = Liveoak_ir.Loir
module Vreg = Liveoak_ir.Loir_liveness.Vreg
module Vreg_map = Liveoak_ir.Loir_liveness.Vreg_map

type location = Register of Register.t | Stack
type assignment = { ty : Loir.ty; location : location }
type t = assignment Vreg_map.t

let invalid_virtual_register reason vreg =
  let kind, name =
    match vreg with
    | Vreg.Var name -> ("variable", name)
    | Vreg.Temp name -> ("temporary", name)
  in
  invalid_arg (Printf.sprintf "native allocation: %s %s %S" reason kind name)

let collect_virtual_registers (func : Loir.Func.t) =
  let variables =
    List.map (fun (name, ty) -> (Vreg.Var name, ty)) (func.params @ func.locals)
  in
  let temporaries =
    List.map (fun (name, ty) -> (Vreg.Temp name, ty)) func.temps
  in
  variables @ temporaries

let assignments_of_list assignments =
  List.fold_left
    (fun allocation (vreg, assignment) ->
      match Vreg_map.find_opt vreg allocation with
      | None -> Vreg_map.add vreg assignment allocation
      | Some previous when previous.ty = assignment.ty -> allocation
      | Some _ -> invalid_virtual_register "conflicting types for" vreg)
    Vreg_map.empty assignments

let spill_everything func =
  collect_virtual_registers func
  |> List.map (fun (vreg, ty) -> (vreg, { ty; location = Stack }))
  |> assignments_of_list

let find allocation vreg =
  match Vreg_map.find_opt vreg allocation with
  | Some assignment -> assignment
  | None -> invalid_virtual_register "unknown" vreg

let location allocation vreg = (find allocation vreg).location
let type_of_vreg allocation vreg = (find allocation vreg).ty

(* Lecture 11, slide 18: the pool preserves all intervals across calls. *)
let registers = Register.[ Rbx; R12; R13; R14; R15 ]

let assign allocation vreg register =
  let assignment = find allocation vreg in
  if not (List.mem register registers) then
    invalid_arg "native allocation: register is not in the allocation pool";
  (match assignment.ty with
  | Loir.TInt | Loir.TBool | Loir.TPtr -> ()
  | _ ->
      invalid_arg
        "native allocation: raw addresses and void values cannot use registers");
  Vreg_map.add vreg { assignment with location = Register register } allocation

let spill allocation vreg =
  let assignment = find allocation vreg in
  Vreg_map.add vreg { assignment with location = Stack } allocation

let virtual_registers allocation =
  Vreg_map.bindings allocation
  |> List.map (fun (vreg, assignment) -> (vreg, assignment.ty))

let used_callee_saved allocation =
  List.filter
    (fun reg ->
      Vreg_map.exists
        (fun _ assignment -> assignment.location = Register reg)
        allocation)
    Abi.callee_saved_registers

let validate allocation func =
  let expected = spill_everything func in
  if not (Vreg_map.equal (fun a b -> a.ty = b.ty) allocation expected) then
    invalid_arg "native allocation: declarations do not match the function"
