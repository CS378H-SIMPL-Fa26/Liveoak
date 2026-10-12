type location = Register of Register.t | Stack
type t = location Mir.Vreg_map.t

let callee_saved = Register.[ Rbx; R12; R13; R14; R15 ]
let caller_saved = Register.[ Rcx; Rsi; Rdi; R8; R9 ]
let registers = caller_saved @ callee_saved

let spill_everything (f : Mir.func) =
  List.fold_left
    (fun allocation v -> Mir.Vreg_map.add v Stack allocation)
    Mir.Vreg_map.empty f.vregs

let unknown (v : Mir.Vreg.t) =
  invalid_arg
    (Format.asprintf "native allocation: unknown virtual register %a"
       Mir.pp_vreg v)

let location allocation v =
  match Mir.Vreg_map.find_opt v allocation with
  | Some location -> location
  | None -> unknown v

let assign allocation v register =
  if not (Mir.Vreg_map.mem v allocation) then unknown v;
  if not (List.mem register registers) then
    invalid_arg "native allocation: register is not in the allocation pool";
  Mir.Vreg_map.add v (Register register) allocation

let spill allocation v =
  if not (Mir.Vreg_map.mem v allocation) then unknown v;
  Mir.Vreg_map.add v Stack allocation

let used_callee_saved allocation =
  List.filter
    (fun register ->
      Mir.Vreg_map.exists
        (fun _ location -> location = Register register)
        allocation)
    callee_saved
