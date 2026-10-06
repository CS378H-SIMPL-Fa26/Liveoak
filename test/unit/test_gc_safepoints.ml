(* Lecture 11, slide 18: the pool contains only callee-saved registers.
   Slide 19: calls save live roots, clear dead roots, and reload survivors.
   Synthetic cases cover direct/indirect calls, spills, result register reuse,
   loop liveness, and pointer arguments passed on the stack. *)
module N = Liveoak_backend.Native
module L = Liveoak_ir.Loir
module V = N.Allocation.Vreg
module R = N.Register

let check condition message = if not condition then failwith message

let index text fragment =
  let rec search i =
    if i + String.length fragment > String.length text then
      failwith ("missing assembly: " ^ fragment)
    else if String.sub text i (String.length fragment) = fragment then i
    else search (i + 1)
  in
  search 0

let contains text fragment =
  try
    ignore (index text fragment);
    true
  with Failure _ -> false

let block label instrs terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let func : L.Func.t =
  {
    name = "roots";
    params =
      [
        ("keep", L.TPtr);
        ("argument", L.TPtr);
        ("spilled", L.TPtr);
        ("dead", L.TPtr);
        ("target", L.TAddr);
      ];
    locals = [];
    temps = [ ("result", L.TPtr) ];
    ret = L.TPtr;
    blocks =
      [
        block "entry"
          [
            L.Instr.Call
              {
                dest = Some "result";
                callee = "move_heap";
                args = [ L.Operand.Var "argument" ];
              };
            L.Instr.Call_indirect
              {
                dest = None;
                callee = L.Operand.Var "target";
                args = [ L.Operand.Temp "result"; L.Operand.Var "spilled" ];
                dispatch =
                  {
                    receiver_class = "Object";
                    method_owner = "Object";
                    method_name = "consume";
                    slot = 0;
                  };
              };
          ]
          (L.Terminator.Ret (Some (L.Operand.Var "keep")));
      ];
  }

let allocation =
  N.Allocation.spill_everything func |> fun a ->
  N.Allocation.assign a (V.Var "keep") R.Rbx |> fun a ->
  N.Allocation.assign a (V.Var "argument") R.R12 |> fun a ->
  N.Allocation.assign a (V.Temp "result") R.R12

let emit func allocation =
  let b = Buffer.create 128 in
  let prepared = Result.get_ok (N.Prepared_function.create func) in
  N.Emit.emit_function b [] [] 0 prepared ~allocation;
  Buffer.contents b

let () =
  let frame = N.Frame.create func ~allocation in
  check (N.Frame.root_count frame = 5) "allocated pointers lost root homes";
  let mem vreg =
    let home =
      match vreg with
      | V.Var name -> N.Frame.var_home frame name
      | V.Temp name -> N.Frame.temp_home frame name
    in
    Printf.sprintf "QWORD PTR [rbp-%d]" (N.Frame.offset home)
  in
  let text = emit func allocation in
  let first = index text "  call move_heap\n" in
  let second = index text "  call r11\n" in
  let before = String.sub text 0 first in
  let between = String.sub text first (second - first) in
  let after = String.sub text second (String.length text - second) in
  let save v r = "mov " ^ mem v ^ ", " ^ r in
  let reload r v = "mov " ^ r ^ ", " ^ mem v in
  check (contains before (save (V.Var "keep") "rbx")) "live root not saved";
  check
    (contains before (save (V.Var "argument") "r12"))
    "dying argument not rooted";
  check (contains before (save (V.Var "dead") "0")) "dead root not cleared";
  check
    (contains before (save (V.Temp "result") "0"))
    "future result rooted prematurely";
  check
    (not (contains between (reload "r12" (V.Var "argument"))))
    "dead argument reloaded";
  check
    (not (contains between (reload "r12" (V.Temp "result"))))
    "call result overwritten from old root";
  check
    (index between (reload "rbx" (V.Var "keep")) < index between "mov r12, rax")
    "result stored before survivor reload";
  check
    (contains between (save (V.Temp "result") "r12"))
    "indirect-call argument not rooted";
  check
    (contains between (save (V.Var "argument") "0"))
    "expired argument root retained";
  check
    (not (contains between (save (V.Var "spilled") "0")))
    "live spilled root cleared";
  check
    (contains after (reload "rbx" (V.Var "keep")))
    "indirect call omitted relocation reload";
  check
    (not (contains after (reload "r12" (V.Temp "result"))))
    "dying indirect argument reloaded";
  let spilled = N.Allocation.spill_everything func in
  ignore (emit func spilled)

let () =
  let loop : L.Func.t =
    {
      name = "loop_roots";
      params = [ ("p", L.TPtr); ("again", L.TBool) ];
      locals = [];
      temps = [];
      ret = L.TPtr;
      blocks =
        [
          block "entry" [] (L.Terminator.Br "loop");
          block "loop"
            [
              L.Instr.Call { dest = None; callee = "lo_gc_collect"; args = [] };
            ]
            (L.Terminator.Cbr
               {
                 cond = L.Operand.Var "again";
                 if_true = "loop";
                 if_false = "exit";
               });
          block "exit" [] (L.Terminator.Ret (Some (L.Operand.Var "p")));
        ];
    }
  in
  let allocated =
    match N.Linear_scan.allocate loop with
    | Ok value -> value
    | Error error ->
        failwith (Format.asprintf "%a" N.Linear_scan.pp_error error)
  in
  let register =
    match N.Allocation.location allocated.allocation (V.Var "p") with
    | N.Allocation.Register r -> R.name R.W64 r
    | N.Allocation.Stack -> failwith "loop pointer was not allocated"
  in
  let text = emit allocated.func allocated.allocation in
  let call = index text "call lo_gc_collect" in
  let after = String.sub text call (String.length text - call) in
  check
    (contains after ("mov " ^ register ^ ", QWORD PTR"))
    "pointer live through a loop and successor was not reloaded";
  let pressure =
    let params = List.init 8 (fun i -> ("p" ^ string_of_int i, L.TPtr)) in
    {
      loop with
      name = "pointer_pressure";
      params;
      blocks =
        [
          block "entry"
            [
              L.Instr.Call
                {
                  dest = None;
                  callee = "consume_many";
                  args = List.map (fun (name, _) -> L.Operand.Var name) params;
                };
            ]
            (L.Terminator.Ret (Some (L.Operand.Var "p0")));
        ];
    }
  in
  let result =
    match N.Linear_scan.allocate pressure with
    | Ok value -> value
    | Error _ -> failwith "pointer pressure allocation failed"
  in
  let assigned =
    N.Allocation.virtual_registers result.allocation
    |> List.filter (fun (v, _) ->
        N.Allocation.location result.allocation v <> N.Allocation.Stack)
  in
  check (List.length assigned = 5) "pointer pressure did not fill register pool";
  let frame = N.Frame.create result.func ~allocation:result.allocation in
  check
    (N.Frame.root_count frame = 8)
    "spilled or allocated argument lost its root";
  let text = emit result.func result.allocation in
  check (contains text "push rax") "stack arguments not emitted"

let () =
  List.iter
    (fun register ->
      check
        (List.mem register N.Abi.callee_saved_registers)
        "allocation pool contains a caller-saved register")
    N.Allocation.registers
