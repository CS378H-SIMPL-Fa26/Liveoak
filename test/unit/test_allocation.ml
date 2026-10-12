module A = Liveoak_backend.Native.Allocation
module R = Liveoak_backend.Native.Register
module Mir = Liveoak_backend.Native.Mir
module Loir = Liveoak_ir.Loir

let check condition =
  if not condition then failwith "allocation assertion failed"

let invalid f =
  match f () with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "expected Invalid_argument"

let vreg id ty name = { Mir.Vreg.id; ty; name }
let x = vreg 0 Loir.TInt "x"
let unused = vreg 1 Loir.TBool "unused"
let pointer = vreg 2 Loir.TPtr "pointer"
let address = vreg 3 Loir.TAddr "x"
let t = vreg 4 Loir.TInt "t"

let func : Mir.func =
  {
    name = "test";
    params = [ x ];
    vregs = [ x; unused; pointer; address; t ];
    ret = Loir.TVoid;
    blocks = [];
  }

let () =
  let baseline = A.spill_everything func in
  check (List.for_all (fun v -> A.location baseline v = A.Stack) func.vregs);
  check (A.used_callee_saved baseline = []);
  let allocated = A.assign baseline x R.R12 in
  let allocated = A.assign allocated t R.R12 in
  let allocated = A.assign allocated unused R.Rbx in
  let allocated = A.assign allocated address R.Rcx in
  check (A.location baseline x = A.Stack);
  check (A.location allocated address = A.Register R.Rcx);
  check (A.used_callee_saved allocated = R.[ Rbx; R12 ]);
  let spilled = A.spill allocated x in
  check (A.used_callee_saved spilled = R.[ Rbx; R12 ]);
  let spilled = A.spill spilled t in
  check (A.used_callee_saved spilled = R.[ Rbx ]);
  let missing = vreg 99 Loir.TInt "missing" in
  invalid (fun () -> A.location baseline missing);
  invalid (fun () -> A.spill baseline missing);
  invalid (fun () -> A.assign baseline missing R.Rbx);
  (* The reserved scratch registers and the frame registers are never
     handed out. *)
  List.iter
    (fun reg -> invalid (fun () -> A.assign baseline x reg))
    R.[ Rsp; Rbp; Rax; Rdx; R10; R11 ];
  List.iter
    (fun reg -> check (A.location (A.assign baseline x reg) x = A.Register reg))
    A.registers;
  check (A.registers = A.caller_saved @ A.callee_saved);
  check (A.location (A.assign baseline pointer R.R12) pointer = A.Register R.R12);
  let empty = A.spill_everything { func with params = []; vregs = [] } in
  check (A.used_callee_saved empty = [])
