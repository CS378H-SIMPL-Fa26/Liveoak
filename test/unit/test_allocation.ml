module A = Liveoak_backend.Native.Allocation
module R = Liveoak_backend.Native.Register
module Loir = Liveoak_ir.Loir

let check condition =
  if not condition then failwith "allocation assertion failed"

let invalid f =
  match f () with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "expected Invalid_argument"

let func : Loir.Func.t =
  {
    name = "test";
    params = [ ("x", Loir.TInt) ];
    locals =
      [ ("x", Loir.TInt); ("unused", Loir.TBool); ("pointer", Loir.TPtr) ];
    temps = [ ("x", Loir.TAddr); ("t", Loir.TInt) ];
    ret = Loir.TVoid;
    blocks = [];
  }

let () =
  let baseline = A.spill_everything func in
  check (List.length (A.virtual_registers baseline) = 5);
  check
    (List.for_all
       (fun (vreg, _) -> A.location baseline vreg = A.Stack)
       (A.virtual_registers baseline));
  check (A.type_of_vreg baseline (A.Vreg.Var "x") = Loir.TInt);
  check (A.type_of_vreg baseline (A.Vreg.Temp "x") = Loir.TAddr);
  check (A.used_callee_saved baseline = []);
  let allocated = A.assign baseline (A.Vreg.Var "x") R.R12 in
  let allocated = A.assign allocated (A.Vreg.Temp "t") R.R12 in
  let allocated = A.assign allocated (A.Vreg.Var "unused") R.Rbx in
  check (A.location baseline (A.Vreg.Var "x") = A.Stack);
  check (A.location allocated (A.Vreg.Temp "x") = A.Stack);
  check (A.used_callee_saved allocated = R.[ Rbx; R12 ]);
  let spilled = A.spill allocated (A.Vreg.Var "x") in
  check (A.used_callee_saved spilled = R.[ Rbx; R12 ]);
  let spilled = A.spill spilled (A.Vreg.Temp "t") in
  check (A.used_callee_saved spilled = R.[ Rbx ]);
  let ids = List.map fst (A.virtual_registers spilled) in
  check (ids = List.sort A.Vreg.compare ids);
  invalid (fun () -> A.location baseline (A.Vreg.Var "missing"));
  invalid (fun () -> A.type_of_vreg baseline (A.Vreg.Temp "missing"));
  invalid (fun () -> A.spill baseline (A.Vreg.Var "missing"));
  List.iter
    (fun reg -> invalid (fun () -> A.assign baseline (A.Vreg.Var "x") reg))
    R.[ Rsp; Rbp; Rax; Rdi; R11 ];
  invalid (fun () -> A.assign baseline (A.Vreg.Temp "x") R.R12);
  check
    (A.location
       (A.assign baseline (A.Vreg.Var "pointer") R.R12)
       (A.Vreg.Var "pointer")
    = A.Register R.R12);
  invalid (fun () ->
      A.spill_everything { func with locals = [ ("x", Loir.TBool) ] });
  let empty =
    A.spill_everything { func with params = []; locals = []; temps = [] }
  in
  check (A.virtual_registers empty = [] && A.used_callee_saved empty = [])
