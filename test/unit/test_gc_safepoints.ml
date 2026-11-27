(* Calls save live roots, clear dead roots, and reload survivors, and the
   prologue nulls only the slots a call could find unwritten. Synthetic cases
   cover direct and indirect calls, spills, a result reusing a dying argument's
   register, a pointer never read, liveness around a loop, and pointer
   arguments passed on the stack. *)
module N = Liveoak_backend.Native
module L = Liveoak_ir.Loir
module R = N.Register
module A = N.Allocation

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

let occurrences text fragment =
  let rec count i n =
    match index (String.sub text i (String.length text - i)) fragment with
    | j -> count (i + j + 1) (n + 1)
    | exception Failure _ -> n
  in
  count 0 0

let block label instrs terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let prepare func =
  match N.Prepared_function.create ~literals:[] func with
  | Ok prepared -> prepared
  | Error _ -> failwith "preparation failed"

let vreg prepared name =
  List.find
    (fun (v : N.Mir.Vreg.t) -> String.equal v.name name)
    (N.Prepared_function.func prepared).vregs

let emit prepared allocation =
  let b = Buffer.create 128 in
  ignore
    (N.Emit.function_ b ~method_names:[] ~ordinal:0
       (N.Prepared_function.func prepared)
       (N.Prepared_function.liveness prepared)
       allocation);
  Buffer.contents b

let frame prepared allocation =
  N.Frame.create
    (N.Prepared_function.func prepared)
    (N.Prepared_function.liveness prepared)
    allocation

(* Each named register in its machine register, everything else in its stack
   home, at every sub-point. *)
let everywhere prepared registers =
  A.make
    (List.map
       (fun (v : N.Mir.Vreg.t) ->
         let location =
           match List.assoc_opt v.name registers with
           | Some r -> A.Register r
           | None -> A.Stack
         in
         ( v,
           [
             {
               A.ranges = [ { N.Mir_liveness.from = 0; until = max_int } ];
               location;
             };
           ] ))
       (N.Prepared_function.func prepared).vregs)

let linear_scan prepared =
  N.Linear_scan.allocate
    (N.Prepared_function.func prepared)
    (N.Prepared_function.liveness prepared)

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
    source = None;
    generator = None;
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
                  Some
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

let () =
  let prepared = prepare func in
  let v = vreg prepared in
  let allocation =
    everywhere prepared R.[ ("keep", Rbx); ("argument", R12); ("result", R12) ]
  in
  let frame = frame prepared allocation in
  check (N.Frame.root_count frame = 4) "pointers lost their roots";
  check
    (not (List.mem_assq (v "dead") (N.Frame.roots frame)))
    "a pointer never live at a call was rooted";
  let slot name =
    "QWORD PTR "
    ^ N.X86.Address.to_string (List.assq (v name) (N.Frame.roots frame))
  in
  let text = emit prepared allocation in
  let first = index text "  call move_heap\n" in
  let second = index text "  call r11\n" in
  let before = String.sub text 0 first in
  let between = String.sub text first (second - first) in
  let after = String.sub text second (String.length text - second) in
  let save name source = "mov " ^ slot name ^ ", " ^ source in
  let reload register name = "mov " ^ register ^ ", " ^ slot name in
  check (contains before (save "keep" "rbx")) "live root not saved";
  check (contains before (save "argument" "r12")) "dying argument not rooted";
  check (contains before (save "result" "0")) "future result rooted prematurely";
  (* [keep] and [spilled] are live at both calls, which find them in their
     slots; [argument] is dead at the second. *)
  check
    (not (contains before (save "keep" "0")))
    "prologue nulled a root live at every call";
  check
    (not (contains before (save "spilled" "0")))
    "prologue nulled a spilled root live at every call";
  check
    (contains before (save "argument" "0"))
    "prologue skipped a root dead at a later call";
  check
    (not (contains between (reload "r12" "argument")))
    "dead argument reloaded";
  check
    (not (contains between (reload "r12" "result")))
    "call result overwritten from old root";
  check
    (index between (reload "rbx" "keep") < index between "mov r12, rax")
    "result stored before survivor reload";
  check
    (contains between (save "result" "r12"))
    "indirect-call argument not rooted";
  check
    (contains between (save "argument" "0"))
    "expired argument root retained";
  check
    (not (contains between (save "spilled" "0")))
    "live spilled root cleared";
  check
    (contains after (reload "rbx" "keep"))
    "indirect call omitted relocation reload";
  check
    (not (contains after (reload "r12" "result")))
    "dying indirect argument reloaded";
  ignore
    (emit prepared (A.spill_everything (N.Prepared_function.func prepared)));
  (* Linear scan keeps what crosses a call in a callee-saved register. *)
  let scanned = linear_scan prepared in
  match A.pieces scanned (v "keep") with
  | [ { location = A.Register r; _ } ] ->
      check
        (List.mem r A.callee_saved)
        "crossing root in a caller-saved register"
  | _ -> failwith "crossing root not kept in one register"

let () =
  let loop : L.Func.t =
    {
      name = "loop_roots";
      params = [ ("p", L.TPtr); ("again", L.TBool) ];
      locals = [];
      temps = [];
      ret = L.TPtr;
      source = None;
      generator = None;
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
  let prepared = prepare loop in
  let allocation = linear_scan prepared in
  let register =
    match A.pieces allocation (vreg prepared "p") with
    | [ { location = A.Register r; _ } ] -> R.name R.W64 r
    | _ -> failwith "loop pointer was not kept in one register"
  in
  let text = emit prepared allocation in
  let call = index text "call lo_gc_collect" in
  let after = String.sub text call (String.length text - call) in
  check
    (contains after ("mov " ^ register ^ ", QWORD PTR"))
    "pointer live through a loop and its successor was not reloaded";
  let params = List.init 8 (fun i -> ("p" ^ string_of_int i, L.TPtr)) in
  let pressure =
    prepare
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
  let allocation = linear_scan pressure in
  let assigned =
    List.filter
      (fun (name, _) ->
        List.exists
          (fun (piece : A.piece) -> piece.location <> A.Stack)
          (A.pieces allocation (vreg pressure name)))
      params
  in
  check
    (List.length assigned = 5)
    "pointer pressure did not fill the callee-saved pool";
  check
    (N.Frame.root_count (frame pressure allocation) = 8)
    "spilled or allocated argument lost its root";
  let text = emit pressure allocation in
  (* rbp, then the seventh and eighth arguments. *)
  check (occurrences text "\n  push " = 3) "stack arguments not pushed"

let () =
  let disjoint a b = List.for_all (fun r -> not (List.mem r b)) a in
  check
    (List.for_all
       (fun r -> List.mem r N.Abi.callee_saved_registers)
       A.callee_saved)
    "callee-saved pool holds a caller-saved register";
  check
    (List.for_all
       (fun r -> List.mem r N.Abi.caller_saved_registers)
       A.caller_saved)
    "caller-saved pool holds a callee-saved register";
  check
    (disjoint A.registers R.[ R10; R11; Rsp; Rbp ])
    "the pool holds a reserved register"

(* A debug build keeps the named variables live until the function leaves, so a
   pointer dead before a call is still a root there, its slot never cleared.
   Only the IR says so: preparation is the same for both builds. *)
let () =
  let named_dead_before_call : L.Func.t =
    {
      name = "debug_roots";
      params = [ ("this", L.TPtr); ("p", L.TPtr) ];
      locals = [ ("q", L.TPtr) ];
      temps = [];
      generator = None;
      ret = L.TVoid;
      source =
        Some
          {
            name = "debug_roots";
            line = Liveoak_support.Loc.of_line 1;
            ret = None;
            vars =
              List.map
                (fun name : L.Source.var ->
                  { name; ty = Ref "C"; line = Liveoak_support.Loc.of_line 1 })
                [ "this"; "p"; "q" ];
          };
      blocks =
        [
          block "entry"
            [
              L.Instr.Copy { dest = "q"; src = L.Operand.Null };
              L.Instr.Call { dest = None; callee = "lo_gc_collect"; args = [] };
            ]
            (L.Terminator.Ret None);
        ];
    }
  in
  let roots prepared =
    List.map
      (fun (v : N.Mir.Vreg.t) -> v.name)
      (N.Frame.rooted
         (N.Prepared_function.func prepared)
         (N.Prepared_function.liveness prepared))
  in
  check (roots (prepare named_dead_before_call) = []) "dead pointer rooted";
  let kept = prepare (Liveoak_ir.Loir_keep_named.func named_dead_before_call) in
  check
    (List.sort compare (roots kept) = [ "p"; "q"; "this" ])
    "named pointer not rooted in a debug build";
  ignore (emit kept (A.spill_everything (N.Prepared_function.func kept)))
