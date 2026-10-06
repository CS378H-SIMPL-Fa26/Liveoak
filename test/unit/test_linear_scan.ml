(* Tests of Linear_scan.allocate, grouped in the order below.

   Hand-built regression cases (not copied from the lecture):
   - CFG preparation removes dead blocks/cycles and stale predecessor edges,
     preserves reachable loops and declarations, and rejects malformed CFGs
     before pruning. Repeated preparation leaves the function unchanged.
   - Returned functions support liveness analysis; dead instructions are absent,
     return operands remain live, and unknown reachable variables produce errors.
   - Six parameters compete for five registers without sharing at entry;
     temporary registers are reused deterministically. Live booleans can use
     registers, along with pointers; addresses and unused values stay on the stack.
     An emission smoke test checks that the returned allocation is consumable.

   Cases based on Lecture 11 (L11.pdf, "Register Allocation I"):
   - Slides 3 and 8: a last read hands its register to the same instruction's
     result; a final unused write holds its register until the next position.
   - Slide 4 supplies the nineteen Main.main interval bounds. from_ranges builds
     scalar stand-ins with those bounds, not the original program or its holes.
   - Slides 6-7: with [rbx; r12], s and n spill and every other assignment matches
     the trace. Slide 21: four registers suffice without spills.
   - Slide 8: synthetic equal-end cases spill the earlier start, both between
     active candidates and between an active and an incoming interval.

   API edge cases cover an empty pool, invalid/duplicate registers, conflicting
   declarations, and printable errors. Safepoints are covered in
   test_gc_safepoints.ml; interval splitting is not implemented. *)

module Prepared = Liveoak_backend.Native.Prepared_function
module Scan = Liveoak_backend.Native.Linear_scan
module L = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Live = Liveoak_ir.Loir_liveness

let block label terminator : L.Block.t =
  { label; hint = Some label; instrs = []; terminator }

let func blocks : L.Func.t =
  {
    name = "test";
    params = [ ("condition", L.TBool) ];
    locals = [ ("unused", L.TInt) ];
    temps = [];
    ret = L.TVoid;
    blocks;
  }

let prepare ?registers f =
  match Scan.allocate ?registers f with
  | Ok allocated -> allocated
  | Error error -> failwith (Format.asprintf "%a" Scan.pp_error error)

let cfg (allocated : Scan.allocated) =
  match Cfg.build allocated.func with
  | Ok cfg -> cfg
  | Error _ -> failwith "invalid returned function"

let liveness allocated =
  match Live.analyze allocated.Scan.func (cfg allocated) with
  | Ok liveness -> liveness
  | Error _ -> failwith "returned function rejected by liveness"

let check condition message = if not condition then failwith message

let () =
  let original =
    func
      [
        block "entry" (L.Terminator.Br "loop");
        block "dead" (L.Terminator.Br "exit");
        block "exit" (L.Terminator.Ret None);
        block "loop"
          (L.Terminator.Cbr
             {
               cond = L.Operand.Var "condition";
               if_true = "loop";
               if_false = "exit";
             });
        block "dead_cycle" (L.Terminator.Br "dead_cycle");
      ]
  in
  let prepared = prepare original in
  check
    (Cfg.labels (cfg prepared) = [ "entry"; "exit"; "loop" ])
    "surviving order changed";
  check
    (List.map (fun (b : L.Block.t) -> b.label) prepared.func.blocks
    = Cfg.labels (cfg prepared))
    "function and CFG disagree";
  check (Cfg.entry (cfg prepared) = "entry") "entry changed";
  check (List.length original.blocks = 5) "input mutated";
  check
    (prepared.func.params = original.params
    && prepared.func.locals = original.locals)
    "declarations changed";
  check (Cfg.find_node (cfg prepared) "dead" = None) "dead node retained";
  check
    (List.map
       (fun (edge : Cfg.edge) -> edge.source)
       (Cfg.predecessors (cfg prepared) "exit")
    = [ "loop" ])
    "stale predecessor";
  check (List.length (Cfg.back_edges (cfg prepared)) = 1) "reachable loop lost";
  check
    (List.for_all
       (fun label -> Cfg.Label_set.mem label (Cfg.reachable (cfg prepared)))
       (Cfg.labels (cfg prepared)))
    "unreachable node retained";
  (match Live.analyze prepared.func (cfg prepared) with
  | Ok _ -> ()
  | Error _ -> failwith "prepared CFG rejected by liveness");
  check
    ((prepare prepared.func).func = prepared.func)
    "preparation is not idempotent";
  let single = func [ block "entry" (L.Terminator.Ret None) ] in
  check ((prepare single).func = single) "reachable function changed";
  (match Scan.allocate (func []) with
  | Error
      (Scan.Preparation_error
         (Prepared.Cfg_errors [ Cfg.Empty_function "test" ])) ->
      ()
  | _ -> failwith "empty function accepted");
  (match
     Scan.allocate
       (func
          [
            block "entry" (L.Terminator.Ret None);
            block "entry" (L.Terminator.Ret None);
          ])
   with
  | Error
      (Scan.Preparation_error
         (Prepared.Cfg_errors [ Cfg.Duplicate_label "entry" ])) ->
      ()
  | _ -> failwith "duplicate label accepted");
  (* Validation must precede pruning, even for malformed dead blocks. *)
  match
    Scan.allocate
      (func
         [
           block "entry" (L.Terminator.Ret None);
           block "dead" (L.Terminator.Br "missing");
         ])
  with
  | Error
      (Scan.Preparation_error
         (Prepared.Cfg_errors
            [ Cfg.Missing_target { source = "dead"; target = "missing" } ])) ->
      ()
  | _ -> failwith "malformed unreachable block hidden by pruning"

let () =
  let entry =
    {
      (block "entry" (L.Terminator.Ret (Some (L.Operand.Temp "sum")))) with
      instrs =
        [
          L.Instr.Binary
            {
              dest = "sum";
              op = L.Instr.Iadd;
              lhs = L.Operand.Var "a";
              rhs = L.Operand.Var "b";
            };
        ];
    }
  in
  let dead =
    {
      (block "dead" (L.Terminator.Ret None)) with
      instrs =
        [ L.Instr.Copy { dest = "unreachable"; src = L.Operand.Var "unknown" } ];
    }
  in
  let original =
    {
      (func [ entry; dead ]) with
      params = [ ("a", L.TInt); ("b", L.TInt) ];
      temps = [ ("sum", L.TInt) ];
      ret = L.TInt;
    }
  in
  let prepared = prepare original in
  let intervals = Live.Vreg_map.bindings (Live.intervals (liveness prepared)) in
  check
    (List.length intervals = 3)
    "unused or unreachable value acquired an interval";
  let direct =
    match Live.analyze prepared.func (cfg prepared) with
    | Ok analysis -> analysis
    | Error _ -> failwith "unexpected liveness error"
  in
  List.iter
    (fun (vreg, interval) ->
      check (Live.live_interval direct vreg = Some interval) "interval changed")
    intervals;
  check
    (List.map fst intervals
    = List.sort Live.Vreg.compare
        [ Live.Vreg.Var "a"; Live.Vreg.Var "b"; Live.Vreg.Temp "sum" ])
    "equal-start intervals are not deterministic";
  check
    (List.for_all
       (fun (_, (interval : Live.live_interval)) -> interval.first = 1)
       intervals)
    "incorrect start position";
  check
    ((Option.get
        (Live.live_interval (liveness prepared) (Live.Vreg.Temp "sum")))
       .last = 2)
    "return use missing from interval";
  check
    (List.length (Live.instructions (liveness prepared)) = 2)
    "dead instructions analyzed";
  let unused = prepare (func [ block "entry" (L.Terminator.Ret None) ]) in
  check
    (Live.Vreg_map.bindings (Live.intervals (liveness unused)) = [])
    "unused declarations should have no intervals";
  let bad =
    {
      entry with
      instrs =
        [ L.Instr.Copy { dest = "unused"; src = L.Operand.Var "unknown" } ];
      terminator = L.Terminator.Ret None;
    }
  in
  match Scan.allocate (func [ bad ]) with
  | Error
      (Scan.Preparation_error
         (Prepared.Liveness_error (Live.Unknown_vreg (Live.Vreg.Var "unknown"))))
    ->
      ()
  | _ -> failwith "reachable liveness error not propagated"

let allocation_of func = (prepare func).allocation

let pressure order =
  let params =
    List.map (fun name -> (name, L.TInt)) [ "a"; "b"; "c"; "d"; "e"; "f" ]
  in
  let entry =
    {
      (block "entry" (L.Terminator.Ret None)) with
      instrs =
        List.map
          (fun name ->
            L.Instr.Call
              { dest = None; callee = "consume"; args = [ L.Operand.Var name ] })
          order;
    }
  in
  { (func [ entry ]) with params }

let () =
  let module A = Liveoak_backend.Native.Allocation in
  let sequential = pressure [ "a"; "b"; "c"; "d"; "e"; "f" ] in
  let allocation = allocation_of sequential in
  check
    (A.location allocation (Live.Vreg.Var "f") = A.Stack)
    "latest-ending current interval was not spilled";
  let assigned =
    List.filter_map
      (fun name ->
        match A.location allocation (Live.Vreg.Var name) with
        | A.Register reg -> Some reg
        | A.Stack -> None)
      [ "a"; "b"; "c"; "d"; "e" ]
  in
  check
    (List.length (List.sort_uniq compare assigned) = 5)
    "parameters shared entry registers";
  let eviction = allocation_of (pressure [ "f"; "a"; "b"; "c"; "d"; "e" ]) in
  check
    (A.location eviction (Live.Vreg.Var "e") = A.Stack)
    "latest-ending active interval was not evicted";
  check
    (A.location eviction (Live.Vreg.Var "f") <> A.Stack)
    "short interval did not receive victim register";
  let entry =
    {
      (block "entry" (L.Terminator.Ret None)) with
      instrs =
        [
          L.Instr.Unary
            { dest = "x"; op = L.Instr.Ineg; operand = L.Operand.Int 1l };
          L.Instr.Unary
            { dest = "y"; op = L.Instr.Ineg; operand = L.Operand.Temp "x" };
          L.Instr.Unary
            { dest = "z"; op = L.Instr.Ineg; operand = L.Operand.Int 2l };
        ];
    }
  in
  let sample =
    {
      (func [ entry ]) with
      params = [ ("pointer", L.TPtr); ("address", L.TAddr) ];
      temps =
        [ ("x", L.TInt); ("y", L.TInt); ("z", L.TInt); ("unused_temp", L.TInt) ];
    }
  in
  let result = allocation_of sample in
  let x = A.location result (Live.Vreg.Temp "x") in
  check (x <> A.Stack) "scalar not allocated";
  check
    (x = A.location result (Live.Vreg.Temp "y"))
    "last read did not hand its register to the result";
  check
    (x = A.location result (Live.Vreg.Temp "z"))
    "expired register not reused";
  List.iter
    (fun vreg ->
      check (A.location result vreg = A.Stack) "noncandidate allocated")
    Live.Vreg.[ Var "pointer"; Var "address"; Var "unused"; Temp "unused_temp" ];
  List.iter
    (fun (vreg, _) ->
      check
        (A.location result vreg = A.location (allocation_of sample) vreg)
        "nondeterministic allocation")
    (A.virtual_registers result)

let () =
  let module A = Liveoak_backend.Native.Allocation in
  let entry =
    {
      (block "entry" (L.Terminator.Br "loop")) with
      instrs =
        [
          L.Instr.Call
            {
              dest = None;
              callee = "consume";
              args = [ L.Operand.Var "pointer"; L.Operand.Var "address" ];
            };
        ];
    }
  in
  let original =
    {
      (func
         [
           entry;
           block "loop"
             (L.Terminator.Cbr
                {
                  cond = L.Operand.Var "condition";
                  if_true = "loop";
                  if_false = "exit";
                });
           block "exit" (L.Terminator.Ret None);
         ])
      with
      params =
        [ ("pointer", L.TPtr); ("address", L.TAddr); ("condition", L.TBool) ];
    }
  in
  let prepared = prepare original in
  let allocation = prepared.allocation in
  check
    (A.location allocation (Live.Vreg.Var "condition") <> A.Stack)
    "live boolean not allocated";
  check
    (A.location allocation (Live.Vreg.Var "pointer") <> A.Stack)
    "live GC pointer not allocated";
  check
    (A.location allocation (Live.Vreg.Var "address") = A.Stack)
    "live address allocated";
  let b = Buffer.create 128 in
  let emission = Result.get_ok (Prepared.create prepared.func) in
  Liveoak_backend.Native.Emit.emit_function b [] [] 0 emission ~allocation;
  check (Buffer.length b > 0) "allocation cannot be emitted"

(* Scalar stand-ins with the nineteen interval bounds from L11, slide 4. *)
let from_ranges ranges =
  let last =
    List.fold_left (fun last (_, _, finish) -> max last finish) 0 ranges
  in
  let instrs =
    List.init last (fun i ->
        let position = i + 1 in
        let dest =
          List.find_opt (fun (_, first, _) -> first = position) ranges
          |> Option.map (fun (name, _, _) -> name)
        in
        let args =
          List.filter_map
            (fun (name, first, finish) ->
              if finish = position && first <> finish then
                Some (L.Operand.Temp name)
              else None)
            ranges
        in
        L.Instr.Call { dest; callee = "step"; args })
  in
  {
    (func [ { (block "entry" (L.Terminator.Ret None)) with instrs } ]) with
    params = [];
    locals = [];
    temps = List.map (fun (name, _, _) -> (name, L.TInt)) ranges;
  }

let () =
  let module A = Liveoak_backend.Native.Allocation in
  let module R = Liveoak_backend.Native.Register in
  let ranges =
    [
      ("t0", 1, 3);
      ("s", 3, 41);
      ("t1", 4, 5);
      ("n", 5, 36);
      ("t2", 8, 9);
      ("t3", 10, 11);
      ("t4", 11, 12);
      ("t6", 13, 16);
      ("a", 16, 31);
      ("t5", 18, 21);
      ("t7", 25, 26);
      ("t8", 26, 27);
      ("t9", 29, 30);
      ("t10", 30, 31);
      ("t11", 31, 32);
      ("t12", 34, 35);
      ("t13", 39, 40);
      ("t14", 40, 41);
      ("t15", 41, 42);
    ]
  in
  let prepared = prepare (from_ranges ranges) in
  List.iter
    (fun (name, first, last) ->
      let interval =
        Option.get
          (Live.live_interval (liveness prepared) (Live.Vreg.Temp name))
      in
      check
        (interval.first = first && interval.last = last)
        "lecture fixture interval mismatch")
    ranges;
  let allocation =
    (prepare ~registers:R.[ Rbx; R12 ] prepared.func).allocation
  in
  List.iter
    (fun name ->
      check
        (A.location allocation (Live.Vreg.Temp name) = A.Stack)
        "lecture spill mismatch")
    [ "s"; "n" ];
  List.iter
    (fun name ->
      check
        (A.location allocation (Live.Vreg.Temp name) = A.Register R.Rbx)
        "lecture rbx assignment mismatch")
    [ "t0"; "t2"; "t3"; "t4"; "t6"; "a"; "t11"; "t12"; "t13"; "t14"; "t15" ];
  List.iter
    (fun name ->
      check
        (A.location allocation (Live.Vreg.Temp name) = A.Register R.R12)
        "lecture r12 assignment mismatch")
    [ "t1"; "t5"; "t7"; "t8"; "t9"; "t10" ];
  let four =
    (prepare ~registers:R.[ Rbx; R12; R13; R14 ] prepared.func).allocation
  in
  check
    (List.for_all
       (fun (vreg, _) -> A.location four vreg <> A.Stack)
       (A.virtual_registers four))
    "lecture k=4 should not spill";
  let tie =
    prepare
      (from_ranges [ ("earlier", 1, 5); ("later", 2, 5); ("short", 3, 4) ])
  in
  let result = (prepare ~registers:R.[ Rbx; R12 ] tie.func).allocation in
  check
    (A.location result (Live.Vreg.Temp "earlier") = A.Stack)
    "equal ends must spill earlier start";
  check
    (A.location result (Live.Vreg.Temp "later") <> A.Stack)
    "equal ends spilled later start";
  let tie = prepare (from_ranges [ ("old", 1, 4); ("new", 2, 4) ]) in
  let result = (prepare ~registers:R.[ Rbx ] tie.func).allocation in
  check
    (A.location result (Live.Vreg.Temp "old") = A.Stack)
    "incoming equal-end interval must evict earlier start";
  let write =
    prepare
      (from_ranges [ ("live", 1, 4); ("dead_write", 2, 2); ("next", 3, 3) ])
  in
  let result = (prepare ~registers:R.[ Rbx ] write.func).allocation in
  check
    (A.location result (Live.Vreg.Temp "live") = A.Stack)
    "dead write still requires a held register";
  check
    (A.location result (Live.Vreg.Temp "dead_write") = A.Register R.Rbx)
    "dead write not allocated";
  check
    (A.location result (Live.Vreg.Temp "next") = A.Register R.Rbx)
    "dead write did not expire at last+1";
  let all_spilled = (prepare ~registers:[] prepared.func).allocation in
  check
    (List.for_all
       (fun (vreg, _) -> A.location all_spilled vreg = A.Stack)
       (A.virtual_registers all_spilled))
    "empty pool must spill all"

let () =
  let module R = Liveoak_backend.Native.Register in
  let sample = func [ block "entry" (L.Terminator.Ret None) ] in
  List.iter
    (fun registers ->
      match Scan.allocate ~registers sample with
      | Error Scan.Invalid_register_pool -> ()
      | _ -> failwith "invalid register pool did not return Error")
    R.[ [ Rbx; Rbx ]; [ Rax ]; [ Rsp ] ];
  (match Scan.allocate { sample with locals = [ ("condition", L.TInt) ] } with
  | Error (Scan.Invalid_declarations _) -> ()
  | _ -> failwith "conflicting declarations did not return Error");
  List.iter
    (fun error ->
      check
        (String.length (Format.asprintf "%a" Scan.pp_error error) > 0)
        "empty error diagnostic")
    [
      Scan.Invalid_register_pool;
      Scan.Invalid_declarations "conflicting types";
      Scan.Preparation_error (Prepared.Cfg_errors [ Cfg.Empty_function "test" ]);
      Scan.Preparation_error
        (Prepared.Liveness_error (Live.Unknown_vreg (Live.Vreg.Var "missing")));
    ]
