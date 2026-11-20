(* Tests of preparation and Linear_scan.allocate over selected machine code,
   grouped in the order below.

   - Preparation removes dead blocks and cycles and stale predecessor edges,
     keeps reachable loops, and rejects malformed graphs before pruning.
   - The prepared code's liveness: dead instructions are absent, return
     operands and parameters have their ranges, and unused values have none.
   - Every allocation is checked: a register holds one value at a time,
     nothing crosses a call in a caller-saved one, and neither rax nor rdx
     holds a value across a division or its divisor.
   - Six parameters compete for the five callee-saved registers; a last read
     hands its register on; what crosses a call is callee-saved.
   - The register goes to the value read soonest: one read on every step
     keeps it, one read last waits in its home and is reloaded before its read.
   - A value in a hole leaves its register to another; a cut leaves a loop for
     the block boundary in front of it.
   - Under a pool of rax and rdx alone, a division's dividend that lives on
     and its divisor stay home, while its quotient takes a register.
   - An empty pool keeps everything home. Invalid pools are rejected.
     Safepoints are covered in test_gc_safepoints.ml. *)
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
    line = Liveoak_support.Loc.dummy;
    named = [];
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

let ranges prepared name =
  Live.ranges (Prepared.liveness prepared) (vreg prepared name)

let locations prepared allocation name =
  List.map
    (fun (piece : A.piece) -> piece.location)
    (A.pieces allocation (vreg prepared name))

(* The one location of a value that is never split. *)
let only prepared allocation name =
  match locations prepared allocation name with
  | [ location ] -> location
  | _ -> failwith (name ^ " was split")

let at prepared allocation name point =
  A.location_at allocation (vreg prepared name) point

let labels prepared =
  List.map (fun (b : Mir.block) -> b.label) (Prepared.func prepared).blocks

(* Wherever a value is live or written it has a place; no machine register
   holds two values at one sub-point; a value live across a call is in a
   callee-saved register or at home there; and neither a value live across a
   division nor its divisor is in rax or rdx there. *)
let valid prepared allocation =
  let f = Prepared.func prepared in
  let liveness = Prepared.liveness prepared in
  let last = 2 * (List.length (Live.instructions liveness) + 1) in
  for point = 0 to last do
    let held =
      List.filter_map
        (fun v ->
          if
            List.exists
              (fun { Live.from; until } -> from <= point && point < until)
              (Live.ranges liveness v)
          then
            match A.location_at allocation v point with
            | Some (A.Register r) -> Some r
            | Some A.Stack -> None
            | None -> failwith "a live value is nowhere"
          else None)
        f.vregs
    in
    check
      (List.length (List.sort_uniq compare held) = List.length held)
      "a register holds two values at once"
  done;
  List.iter
    (fun (facts : Live.instruction_facts) ->
      match facts.operation with
      | Instruction (Mir.Call _) ->
          Mir.Vreg_set.iter
            (fun v ->
              match A.location_at allocation v (Live.input facts.position) with
              | Some (A.Register r) ->
                  check
                    (List.mem r A.callee_saved)
                    "a caller-saved register crosses a call"
              | _ -> ())
            (Mir.Vreg_set.diff
               (Mir.Vreg_set.inter facts.before facts.after)
               facts.def)
      | Instruction (Mir.Div { rhs; _ }) ->
          Mir.Vreg_set.iter
            (fun v ->
              match A.location_at allocation v (Live.input facts.position) with
              | Some (A.Register r) ->
                  check
                    (not (List.mem r R.[ Rax; Rdx ]))
                    "rax or rdx holds a value across a division or its divisor"
              | _ -> ())
            (Mir.Vreg_set.add rhs
               (Mir.Vreg_set.diff
                  (Mir.Vreg_set.inter facts.before facts.after)
                  facts.def))
      | _ -> ())
    (Live.instructions liveness)

let allocate ?caller_saved ?callee_saved prepared =
  let allocation =
    Scan.allocate ?caller_saved ?callee_saved (Prepared.func prepared)
      (Prepared.liveness prepared)
  in
  valid prepared allocation;
  allocation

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
        line = Liveoak_support.Loc.dummy;
        named = [];
      }
  in
  let liveness = Prepared.liveness prepared in
  let f = Prepared.func prepared in
  (* [sum] folds into its one reader, the return. *)
  check
    (List.length (List.filter (fun v -> Live.ranges liveness v <> []) f.vregs)
    = 3)
    "unused or unreachable value acquired a range";
  check
    (List.length (Live.instructions liveness) = 2)
    "dead instructions analyzed";
  let result =
    match (List.hd f.blocks).terminator with
    | Ret { value = Some (Reg v); _ } -> v
    | _ -> failwith "return operand lost"
  in
  (* Written by the addition at 1, read by the return at 2. *)
  check
    (Live.ranges liveness result
    = [ { from = Live.output 1; until = Live.input 2 + 1 } ])
    "return use missing from the range";
  (* The prologue writes both parameters; the addition reads them. *)
  check
    (ranges prepared "a" = [ { from = 1; until = Live.input 1 + 1 } ])
    "parameter range does not start at the prologue";
  check
    (Live.blocks liveness = [ { label = "entry"; first = 1; last = 2 } ])
    "block span mismatch";
  let unused = prepare (func [ block "entry" (L.Terminator.Ret None) ]) in
  check
    (List.for_all
       (fun v -> Live.ranges (Prepared.liveness unused) v = [])
       (Prepared.func unused).vregs)
    "unused declarations should have no ranges";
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

(* Each parameter but [a] crosses a call before its own, so needs a
   callee-saved register; [a] dies at its call and takes a caller-saved one.
   Without caller-saved registers, one of the six waits at home: a call's
   operand needs no register. *)
let () =
  let prepared = prepare (pressure [ "a"; "b"; "c"; "d"; "e"; "f" ]) in
  let names = [ "a"; "b"; "c"; "d"; "e"; "f" ] in
  let registers allocation names =
    List.map
      (fun name ->
        match only prepared allocation name with
        | A.Register r -> r
        | A.Stack -> failwith (name ^ " waits at home"))
      names
  in
  let allocation = allocate prepared in
  check
    (List.for_all
       (fun r -> List.mem r A.caller_saved)
       (registers allocation [ "a" ]))
    "a value that crosses no call took a callee-saved register";
  let crossing = registers allocation [ "b"; "c"; "d"; "e"; "f" ] in
  check
    (List.sort compare crossing = List.sort compare A.callee_saved)
    "crossing parameters did not fill the callee-saved registers";
  let allocation = allocate ~caller_saved:[] prepared in
  let home, held =
    List.partition
      (fun name -> locations prepared allocation name = [ A.Stack ])
      names
  in
  check (List.length home = 1) "not exactly one parameter waits at home";
  check
    (List.length (List.sort_uniq compare (registers allocation held)) = 5)
    "parameters shared registers"

(* Hand-on and reuse, without calls: each local a copy of the one before,
   whose last read hands its register on. *)
let () =
  let copy dest operand = L.Instr.Copy { dest; src = L.Operand.Var operand } in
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
        line = Liveoak_support.Loc.dummy;
        named = [];
      }
  in
  let allocation = allocate prepared in
  let a = only prepared allocation "a" in
  check (a <> A.Stack) "scalar not allocated";
  check
    (a = only prepared allocation "b" && a = only prepared allocation "c")
    "last read did not hand its register to the result";
  (match a with
  | A.Register r -> check (List.mem r A.caller_saved) "callee-saved preferred"
  | A.Stack -> ());
  check (allocation = allocate prepared) "nondeterministic allocation"

(* A value live across a call keeps a callee-saved register; a raw address
   and a boolean may hold registers too. A pointer read by a call makes the
   prologue push a shadow frame, which every parameter crosses. *)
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
      match only prepared allocation name with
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

(* [dest = lhs op rhs] into a local, through a temporary that folds into the
   copy. *)
let assign ?(op = L.Instr.Iadd) dest lhs rhs =
  [
    L.Instr.Binary { dest = dest ^ "'"; op; lhs; rhs };
    L.Instr.Copy { dest; src = L.Operand.Temp (dest ^ "'") };
  ]

let sum dest lhs rhs = assign dest (L.Operand.Var lhs) (L.Operand.Var rhs)
let temps names = List.map (fun name -> (name ^ "'", L.TInt)) names

(* With two registers, [hot] is read by every addition and [cold] only by the
   last: [cold] makes way at the first addition, waits at home, and comes back
   just before its read. *)
let () =
  let names = [ "t1"; "t2"; "t3"; "t4" ] in
  let entry =
    block "entry"
      ~instrs:
        (List.concat
           [
             sum "t1" "hot" "hot";
             sum "t2" "hot" "t1";
             sum "t3" "hot" "t2";
             sum "t4" "hot" "t3";
             sum "r" "cold" "t4";
           ])
      (L.Terminator.Ret (Some (L.Operand.Var "r")))
  in
  let prepared =
    prepare
      {
        (func [ entry ]) with
        params = [ ("hot", L.TInt); ("cold", L.TInt) ];
        locals = List.map (fun name -> (name, L.TInt)) ("r" :: names);
        temps = temps ("r" :: names);
        ret = L.TInt;
        line = Liveoak_support.Loc.dummy;
        named = [];
      }
  in
  let allocation =
    allocate ~caller_saved:[] ~callee_saved:R.[ Rbx; R12 ] prepared
  in
  (match only prepared allocation "hot" with
  | A.Register _ -> ()
  | A.Stack -> failwith "the value read on every step lost its register");
  check
    (match locations prepared allocation "cold" with
    | [ A.Register _; A.Stack; A.Register _ ] -> true
    | _ -> false)
    "the value read last was not cut and reloaded";
  (* Cut before the first addition, reloaded before the last. *)
  check
    (at prepared allocation "cold" (Live.input 1) = Some A.Stack)
    "cut after the first addition";
  check
    (at prepared allocation "cold" (Live.input 5) <> Some A.Stack)
    "not reloaded for its read"

(* With only rax and rdx, which a division overwrites: [a], read again after
   the division, and the divisor [b] wait at home across it, while the
   quotient [q] takes a register. *)
let () =
  let entry =
    block "entry"
      ~instrs:
        (List.concat
           [
             assign ~op:L.Instr.Idiv "q" (L.Operand.Var "a") (L.Operand.Var "b");
             sum "r" "q" "a";
           ])
      (L.Terminator.Ret (Some (L.Operand.Var "r")))
  in
  let prepared =
    prepare
      {
        (func [ entry ]) with
        params = [ ("a", L.TInt); ("b", L.TInt) ];
        locals = [ ("q", L.TInt); ("r", L.TInt) ];
        temps = temps [ "q"; "r" ];
        ret = L.TInt;
        line = Liveoak_support.Loc.dummy;
        named = [];
      }
  in
  let allocation =
    allocate ~caller_saved:R.[ Rdx; Rax ] ~callee_saved:[] prepared
  in
  let division =
    List.find
      (fun (facts : Live.instruction_facts) ->
        match facts.operation with
        | Instruction (Mir.Div _) -> true
        | _ -> false)
      (Live.instructions (Prepared.liveness prepared))
  in
  List.iter
    (fun name ->
      check
        (at prepared allocation name (Live.input division.position)
        = Some A.Stack)
        (name ^ " kept rax or rdx across the division"))
    [ "a"; "b" ];
  (match at prepared allocation "q" (Live.output division.position) with
  | Some (A.Register _) -> ()
  | _ -> failwith "the quotient did not take a register");
  let b = Buffer.create 128 in
  N.Emit.function_ b ~method_names:[] ~ordinal:0 (Prepared.func prepared)
    (Prepared.liveness prepared)
    allocation;
  check (Buffer.length b > 0) "allocation cannot be emitted"

(* [x] is dead between its read and its second write; [y] lives only there
   and takes [x]'s register without either being cut. *)
let () =
  let entry =
    block "entry"
      ~instrs:
        (L.Instr.Copy { dest = "x"; src = L.Operand.Int 1l }
        :: (assign "y" (L.Operand.Var "x") (L.Operand.Int 2l)
           @ assign "x" (L.Operand.Var "y") (L.Operand.Int 3l)))
      (L.Terminator.Ret (Some (L.Operand.Var "x")))
  in
  let prepared =
    prepare
      {
        (func [ entry ]) with
        params = [];
        locals = [ ("x", L.TInt); ("y", L.TInt) ];
        temps = temps [ "x"; "y" ];
        ret = L.TInt;
        line = Liveoak_support.Loc.dummy;
        named = [];
      }
  in
  check (List.length (ranges prepared "x") = 2) "x has no hole";
  let allocation = allocate ~caller_saved:[] ~callee_saved:R.[ Rbx ] prepared in
  check
    (only prepared allocation "x" = A.Register R.Rbx
    && only prepared allocation "y" = A.Register R.Rbx)
    "the hole was not lent"

(* [far] is written before a loop and read after it; inside the loop, [i] and
   [n] need both registers. [far] leaves its register at the boundary in front
   of the loop, not inside it, and nothing moves on the back edge. *)
let () =
  let loop_body = assign "i" (L.Operand.Var "i") (L.Operand.Int 1l) in
  let prepared =
    prepare
      {
        (func
           [
             block "entry"
               ~instrs:
                 [
                   L.Instr.Copy { dest = "i"; src = L.Operand.Int 0l };
                   L.Instr.Copy { dest = "far"; src = L.Operand.Int 7l };
                 ]
               (L.Terminator.Br "head");
             block "head"
               ~instrs:
                 [
                   L.Instr.Binary
                     {
                       dest = "c";
                       op = L.Instr.Ilt;
                       lhs = L.Operand.Var "i";
                       rhs = L.Operand.Var "n";
                     };
                 ]
               (L.Terminator.Cbr
                  {
                    cond = L.Operand.Temp "c";
                    if_true = "body";
                    if_false = "exit";
                  });
             block "body" ~instrs:loop_body (L.Terminator.Br "head");
             block "exit" ~instrs:(sum "r" "far" "i")
               (L.Terminator.Ret (Some (L.Operand.Var "r")));
           ])
        with
        params = [ ("n", L.TInt) ];
        locals = [ ("i", L.TInt); ("far", L.TInt); ("r", L.TInt) ];
        temps = ("c", L.TBool) :: temps [ "i"; "r" ];
        ret = L.TInt;
        line = Liveoak_support.Loc.dummy;
        named = [];
      }
  in
  let allocation =
    allocate ~caller_saved:[] ~callee_saved:R.[ Rbx; R12 ] prepared
  in
  let spans = Live.blocks (Prepared.liveness prepared) in
  let span label =
    List.find (fun (s : Live.block_span) -> s.label = label) spans
  in
  let head = span "head" and body = span "body" in
  check
    (at prepared allocation "far" (Live.input head.first) = Some A.Stack)
    "far still holds a register on entering the loop";
  List.iter
    (fun name ->
      check
        (at prepared allocation name (Live.output body.last)
        = at prepared allocation name (Live.input head.first))
        (name ^ " moves on the back edge"))
    [ "i"; "n"; "far" ]

(* An empty pool keeps everything home. *)
let () =
  let prepared = prepare (pressure [ "a"; "b"; "c"; "d"; "e"; "f" ]) in
  let none = allocate ~caller_saved:[] ~callee_saved:[] prepared in
  List.iter
    (fun name ->
      check
        (locations prepared none name = [ A.Stack ])
        "an empty pool must keep all home")
    [ "a"; "b"; "c"; "d"; "e"; "f" ]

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
