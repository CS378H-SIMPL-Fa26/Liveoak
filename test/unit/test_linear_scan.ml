(* Tests of preparation and Linear_scan.allocate over selected machine code,
   grouped in the order below.

   - Preparation removes dead blocks and cycles and stale predecessor edges,
     keeps reachable loops, and rejects malformed graphs before pruning.
   - The prepared code's liveness: dead instructions are absent, return
     operands stay live, and unused values have no interval.
   - Six parameters compete for the five callee-saved registers without
     sharing at entry; registers are reused deterministically; a last read
     hands its register to the same instruction's result.
   - Registers across calls: a value live across one takes a callee-saved
     register, one that is not prefers a caller-saved register.
   - Nineteen scalar intervals with fixed bounds: at k = 2 exactly s and n
     spill, with every other assignment fixed; at k = 4 nothing spills.
   - Equal ends spill the earlier start; a final unused write holds its
     register until the next position.
   - Invalid pools are rejected. Safepoints are covered in
     test_gc_safepoints.ml. *)

module N = Liveoak_backend.Native
module Prepared = N.Prepared_function
module Scan = N.Linear_scan
module A = N.Allocation
module R = N.Register
module Mir = N.Mir
module Live = N.Mir_liveness
module L = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg

let check condition message = if not condition then failwith message

let block ?(instrs = []) label terminator : L.Block.t =
  { label; hint = Some label; instrs; terminator }

let func blocks : L.Func.t =
  {
    name = "test";
    params = [ ("condition", L.TBool) ];
    locals = [ ("unused", L.TInt) ];
    temps = [];
    ret = L.TVoid;
    blocks;
  }

let prepare f =
  match Prepared.create ~literals:[] f with
  | Ok prepared -> prepared
  | Error error -> failwith (Format.asprintf "%a" Prepared.pp_error error)

let vreg prepared name =
  match
    List.find_opt
      (fun (v : Mir.Vreg.t) -> String.equal v.name name)
      (Prepared.func prepared).vregs
  with
  | Some v -> v
  | None -> failwith ("no register named " ^ name)

let allocate ?caller_saved ?callee_saved prepared =
  Scan.allocate ?caller_saved ?callee_saved (Prepared.func prepared)
    (Prepared.liveness prepared)

let location prepared allocation name =
  A.location allocation (vreg prepared name)

let labels prepared =
  List.map (fun (b : Mir.block) -> b.label) (Prepared.func prepared).blocks

(* Preparation. *)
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
  let cfg = Prepared.cfg prepared in
  check (Cfg.labels cfg = [ "entry"; "exit"; "loop" ]) "surviving order changed";
  check (labels prepared = Cfg.labels cfg) "code and graph disagree";
  check (List.length original.blocks = 5) "input mutated";
  check (Cfg.find_node cfg "dead" = None) "dead node retained";
  check
    (List.map
       (fun (edge : Cfg.edge) -> edge.source)
       (Cfg.predecessors cfg "exit")
    = [ "loop" ])
    "stale predecessor";
  check (List.length (Cfg.back_edges cfg) = 1) "reachable loop lost";
  let rejects expected f =
    match Prepared.create ~literals:[] f with
    | Error (Prepared.Cfg_errors errors) ->
        check (errors = expected) "wrong error"
    | Ok _ -> failwith "malformed function accepted"
  in
  rejects [ Cfg.Empty_function "test" ] (func []);
  rejects
    [ Cfg.Duplicate_label "entry" ]
    (func
       [
         block "entry" (L.Terminator.Ret None);
         block "entry" (L.Terminator.Ret None);
       ]);
  (* Validation precedes pruning, even for malformed dead blocks. *)
  rejects
    [ Cfg.Missing_target { source = "dead"; target = "missing" } ]
    (func
       [
         block "entry" (L.Terminator.Ret None);
         block "dead" (L.Terminator.Br "missing");
       ]);
  check
    (String.length
       (Format.asprintf "%a" Prepared.pp_error
          (Prepared.Cfg_errors [ Cfg.Empty_function "test" ]))
    > 0)
    "empty error diagnostic"

(* The prepared code's liveness. *)
let () =
  let entry =
    block "entry"
      ~instrs:
        [
          L.Instr.Binary
            {
              dest = "sum";
              op = L.Instr.Iadd;
              lhs = L.Operand.Var "a";
              rhs = L.Operand.Var "b";
            };
        ]
      (L.Terminator.Ret (Some (L.Operand.Temp "sum")))
  in
  let dead =
    block "dead"
      ~instrs:
        [ L.Instr.Copy { dest = "unused"; src = L.Operand.Var "unknown" } ]
      (L.Terminator.Ret None)
  in
  let prepared =
    prepare
      {
        (func [ entry; dead ]) with
        params = [ ("a", L.TInt); ("b", L.TInt) ];
        temps = [ ("sum", L.TInt) ];
        ret = L.TInt;
      }
  in
  let liveness = Prepared.liveness prepared in
  (* [sum] folds into its one reader, the return. *)
  check
    (Mir.Vreg_map.cardinal (Live.intervals liveness) = 3)
    "unused or unreachable value acquired an interval";
  check
    (List.length (Live.instructions liveness) = 2)
    "dead instructions analyzed";
  let result =
    match (List.hd (Prepared.func prepared).blocks).terminator with
    | Ret (Some (Reg v)) -> v
    | _ -> failwith "return operand lost"
  in
  check
    ((Option.get (Live.live_interval liveness result)).last = 2)
    "return use missing from interval";
  let unused = prepare (func [ block "entry" (L.Terminator.Ret None) ]) in
  check
    (Mir.Vreg_map.is_empty (Live.intervals (Prepared.liveness unused)))
    "unused declarations should have no intervals";
  match
    Prepared.create ~literals:[]
      (func
         [
           block "entry"
             ~instrs:
               [
                 L.Instr.Copy { dest = "unused"; src = L.Operand.Var "unknown" };
               ]
             (L.Terminator.Ret None);
         ])
  with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "reachable undeclared variable accepted"

(* Each parameter passed to its own call, in [order]. *)
let pressure order =
  let entry =
    block "entry"
      ~instrs:
        (List.map
           (fun name ->
             L.Instr.Call
               {
                 dest = None;
                 callee = "consume";
                 args = [ L.Operand.Var name ];
               })
           order)
      (L.Terminator.Ret None)
  in
  {
    (func [ entry ]) with
    params =
      List.map (fun name -> (name, L.TInt)) [ "a"; "b"; "c"; "d"; "e"; "f" ];
  }

let () =
  let prepared = prepare (pressure [ "a"; "b"; "c"; "d"; "e"; "f" ]) in
  let allocation = allocate prepared in
  check
    (location prepared allocation "f" = A.Stack)
    "latest-ending current interval was not spilled";
  let assigned =
    List.filter_map
      (fun name ->
        match location prepared allocation name with
        | A.Register r -> Some r
        | A.Stack -> None)
      [ "a"; "b"; "c"; "d"; "e" ]
  in
  check
    (List.length (List.sort_uniq compare assigned) = 5)
    "parameters shared entry registers";
  check
    (List.for_all (fun r -> List.mem r A.callee_saved) assigned)
    "a parameter took a caller-saved register";
  let prepared = prepare (pressure [ "f"; "a"; "b"; "c"; "d"; "e" ]) in
  let eviction = allocate prepared in
  check
    (location prepared eviction "e" = A.Stack)
    "latest-ending active interval was not evicted";
  check
    (location prepared eviction "f" <> A.Stack)
    "short interval did not receive the victim's register"

(* Hand-on and reuse, without calls: each local a copy of the one before,
   whose last read hands its register on. *)
let () =
  let copy dest operand =
    L.Instr.Copy { dest; src = L.Operand.Var operand }
  in
  let entry =
    block "entry"
      ~instrs:
        [
          L.Instr.Unary
            { dest = "t"; op = L.Instr.Ineg; operand = L.Operand.Var "p" };
          L.Instr.Copy { dest = "a"; src = L.Operand.Temp "t" };
          copy "b" "a";
          copy "c" "b";
        ]
      (L.Terminator.Ret (Some (L.Operand.Var "c")))
  in
  let prepared =
    prepare
      {
        (func [ entry ]) with
        params = [ ("p", L.TInt) ];
        locals = [ ("a", L.TInt); ("b", L.TInt); ("c", L.TInt) ];
        temps = [ ("t", L.TInt) ];
        ret = L.TInt;
      }
  in
  let allocation = allocate prepared in
  let a = location prepared allocation "a" in
  check (a <> A.Stack) "scalar not allocated";
  check
    (a = location prepared allocation "b"
    && a = location prepared allocation "c")
    "last read did not hand its register to the result";
  (match a with
  | A.Register r -> check (List.mem r A.caller_saved) "callee-saved preferred"
  | A.Stack -> ());
  check (allocation = allocate prepared) "nondeterministic allocation"

(* A value live across a call keeps a callee-saved register; a raw address
   and a boolean may hold registers too. *)
let () =
  let entry =
    block "entry"
      ~instrs:
        [
          L.Instr.Call
            {
              dest = None;
              callee = "consume";
              args = [ L.Operand.Var "pointer"; L.Operand.Var "address" ];
            };
        ]
      (L.Terminator.Br "loop")
  in
  let prepared =
    prepare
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
  let allocation = allocate prepared in
  List.iter
    (fun name ->
      match location prepared allocation name with
      | A.Register r ->
          check
            (List.mem r A.callee_saved)
            (name ^ " kept a caller-saved register")
      | A.Stack -> failwith (name ^ " not allocated"))
    [ "pointer"; "address"; "condition" ];
  let b = Buffer.create 128 in
  N.Emit.function_ b ~method_names:[] ~ordinal:0 (Prepared.func prepared)
    (Prepared.liveness prepared)
    allocation;
  check (Buffer.length b > 0) "allocation cannot be emitted"

(* Calls with the given intervals' bounds: each call defines the register
   whose interval starts there and reads those whose intervals end there. *)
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
  prepare
    {
      (func [ block "entry" ~instrs (L.Terminator.Ret None) ]) with
      params = [];
      locals = [];
      temps = List.map (fun (name, _, _) -> (name, L.TInt)) ranges;
    }

let () =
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
  let prepared = from_ranges ranges in
  List.iter
    (fun (name, first, last) ->
      let interval =
        Option.get
          (Live.live_interval (Prepared.liveness prepared) (vreg prepared name))
      in
      check
        (interval.first = first && interval.last = last)
        "fixture interval mismatch")
    ranges;
  let allocation =
    allocate ~caller_saved:[] ~callee_saved:R.[ Rbx; R12 ] prepared
  in
  List.iter
    (fun name ->
      check (location prepared allocation name = A.Stack) "spill mismatch")
    [ "s"; "n" ];
  List.iter
    (fun name ->
      check
        (location prepared allocation name = A.Register R.Rbx)
        "rbx assignment mismatch")
    [ "t0"; "t2"; "t3"; "t4"; "t6"; "a"; "t11"; "t12"; "t13"; "t14"; "t15" ];
  List.iter
    (fun name ->
      check
        (location prepared allocation name = A.Register R.R12)
        "r12 assignment mismatch")
    [ "t1"; "t5"; "t7"; "t8"; "t9"; "t10" ];
  let four =
    allocate ~caller_saved:[] ~callee_saved:R.[ Rbx; R12; R13; R14 ] prepared
  in
  List.iter
    (fun (name, _, _) ->
      check (location prepared four name <> A.Stack) "k = 4 should not spill")
    ranges;
  let none = allocate ~caller_saved:[] ~callee_saved:[] prepared in
  List.iter
    (fun (name, _, _) ->
      check
        (location prepared none name = A.Stack)
        "an empty pool must spill all")
    ranges

(* Ties and final writes. *)
let () =
  let pool = R.[ Rbx; R12 ] in
  let tie =
    from_ranges [ ("earlier", 1, 5); ("later", 2, 5); ("short", 3, 4) ]
  in
  let result = allocate ~caller_saved:[] ~callee_saved:pool tie in
  check
    (location tie result "earlier" = A.Stack)
    "equal ends must spill the earlier start";
  check
    (location tie result "later" <> A.Stack)
    "equal ends spilled the later start";
  let tie = from_ranges [ ("old", 1, 4); ("new", 2, 4) ] in
  let result = allocate ~caller_saved:[] ~callee_saved:R.[ Rbx ] tie in
  check
    (location tie result "old" = A.Stack)
    "an incoming equal-end interval must evict the earlier start";
  let write =
    from_ranges [ ("live", 1, 4); ("dead_write", 2, 2); ("next", 3, 3) ]
  in
  let result = allocate ~caller_saved:[] ~callee_saved:R.[ Rbx ] write in
  check
    (location write result "live" = A.Stack)
    "a dead write still needs a register";
  check
    (location write result "dead_write" = A.Register R.Rbx)
    "dead write not allocated";
  check
    (location write result "next" = A.Register R.Rbx)
    "dead write did not expire one past its position"

(* Invalid pools. *)
let () =
  let prepared = prepare (func [ block "entry" (L.Terminator.Ret None) ]) in
  let rejects ?caller_saved ?callee_saved () =
    match allocate ?caller_saved ?callee_saved prepared with
    | exception Invalid_argument _ -> ()
    | _ -> failwith "invalid register pool accepted"
  in
  rejects ~callee_saved:R.[ Rbx; Rbx ] ();
  rejects ~callee_saved:R.[ Rax ] ();
  rejects ~callee_saved:R.[ Rcx ] ();
  rejects ~caller_saved:R.[ Rbx ] ();
  rejects ~caller_saved:R.[ Rsp ] ()
