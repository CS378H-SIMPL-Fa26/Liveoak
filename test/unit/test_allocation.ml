module A = Liveoak_backend.Native.Allocation
module R = Liveoak_backend.Native.Register
module Mir = Liveoak_backend.Native.Mir
module Loir = Liveoak_ir.Loir
module Live = Liveoak_backend.Native.Mir_liveness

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

let func : Mir.func =
  {
    name = "test";
    params = [ x ];
    vregs = [ x; unused; pointer ];
    ret = Loir.TVoid;
    blocks = [];
    kept = Mir.Vreg_set.empty;
  }

let piece ranges location : A.piece =
  {
    ranges = List.map (fun (from, until) -> { Live.from; until }) ranges;
    location;
  }

let () =
  let baseline = A.spill_everything func in
  check
    (List.for_all
       (fun v ->
         A.location_at baseline v 0 = Some A.Stack && A.spilled baseline v)
       func.vregs);
  check (A.used_callee_saved baseline = []);
  (* x: r12 over 1-4 and 9, its home over 5-8, nowhere after. *)
  let split =
    A.make
      [
        ( x,
          [
            piece [ (5, 9) ] A.Stack;
            piece [ (1, 5); (9, 10) ] (A.Register R.R12);
          ] );
        (pointer, [ piece [ (2, 3) ] (A.Register R.Rcx) ]);
        (unused, []);
      ]
  in
  check (A.location_at split x 1 = Some (A.Register R.R12));
  check (A.location_at split x 5 = Some A.Stack);
  check (A.location_at split x 9 = Some (A.Register R.R12));
  check (A.location_at split x 10 = None);
  (* Pieces come in order of their first sub-point. *)
  check
    (List.map (fun (p : A.piece) -> p.location) (A.pieces split x)
    = [ A.Register R.R12; A.Stack ]);
  check (A.spilled split x);
  check (not (A.spilled split pointer));
  check (A.pieces split unused = [] && A.location_at split unused 0 = None);
  check (A.used_callee_saved split = R.[ R12 ]);
  invalid (fun () ->
      A.make
        [
          (x, [ piece [ (1, 5) ] A.Stack; piece [ (4, 6) ] (A.Register R.Rbx) ]);
        ]);
  (* The scratch registers and the frame registers are never handed out. *)
  List.iter
    (fun reg ->
      invalid (fun () -> A.make [ (x, [ piece [ (1, 2) ] (A.Register reg) ]) ]))
    R.[ Rsp; Rbp; R10; R11 ];
  List.iter
    (fun reg ->
      check
        (A.location_at
           (A.make [ (x, [ piece [ (1, 2) ] (A.Register reg) ]) ])
           x 1
        = Some (A.Register reg)))
    A.registers;
  check (A.registers = A.caller_saved @ A.callee_saved);
  check (A.used_callee_saved (A.make []) = [])
