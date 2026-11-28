module L = Liveoak_ir.Loir
module Cfg = Liveoak_ir.Loir_cfg
module Dom = Liveoak_ir.Loir_dominators
module Repair = Liveoak_ir.Loir_reducible
module Flow = Liveoak_backend.Wasm.Control_flow
module S = Cfg.Label_set

let check condition message = if not condition then failwith message

let block ?(instrs = []) label terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let func ?(params = []) ?(locals = []) ?(temps = []) name blocks : L.Func.t =
  {
    name;
    params;
    locals;
    temps;
    ret = TInt;
    blocks;
    source = None;
    generator = None;
  }

let cfg_exn f =
  match Cfg.build f with
  | Ok cfg -> cfg
  | Error _ -> failwith "invalid fixture CFG"

let repair_exn f =
  match Repair.func f with
  | Ok f -> f
  | Error _ -> failwith "repair rejected fixture"

let flow_exn cfg =
  match Flow.of_cfg cfg with
  | Ok body -> body
  | Error _ -> failwith "CFG is irreducible"

(* A small scalar LOIR evaluator and an independent interpreter of the
   structured tree compare execution traces as well as returned values. *)
exception Returned of int32
exception Branch of string

type machine = {
  vars : (string, int32) Hashtbl.t;
  temps : (string, int32) Hashtbl.t;
  mutable fuel : int;
  mutable trace : string list;
}

let machine params =
  {
    vars = Hashtbl.of_seq (List.to_seq params);
    temps = Hashtbl.create 16;
    fuel = 10000;
    trace = [];
  }

let get table name = Option.value ~default:0l (Hashtbl.find_opt table name)

let operand m : L.Operand.t -> int32 = function
  | Var name -> get m.vars name
  | Temp name -> get m.temps name
  | Int n -> n
  | Bool b -> if b then 1l else 0l
  | Null -> 0l
  | Global _ | Str _ -> failwith "non-scalar fixture"

let instruction m : L.Instr.t -> unit = function
  | Copy { dest; src } -> Hashtbl.replace m.vars dest (operand m src)
  | Binary { dest; op; lhs; rhs } ->
      let a = operand m lhs and b = operand m rhs in
      let bool b = if b then 1l else 0l in
      let result =
        match op with
        | Iadd -> Int32.add a b
        | Isub -> Int32.sub a b
        | Imul -> Int32.mul a b
        | Ilt -> bool (a < b)
        | Igt -> bool (a > b)
        | Ieq | Req -> bool (a = b)
        | Idiv | Imod -> failwith "division not used by fixture"
      in
      Hashtbl.replace m.temps dest result
  | _ -> failwith "unsupported fixture instruction"

(* The label a switch on [value] continues at. *)
let selected m value cases default =
  let index = Int32.to_int (operand m value) in
  if index < 0 then default
  else Option.value ~default (List.nth_opt cases index)

let actions m label instrs =
  m.fuel <- m.fuel - 1;
  if m.fuel < 0 then failwith "fixture did not terminate";
  m.trace <- label :: m.trace;
  List.iter (instruction m) instrs

let run_cfg f params =
  let m = machine params in
  let rec run label =
    let b =
      List.find (fun (b : L.Block.t) -> b.label = label) f.L.Func.blocks
    in
    actions m label b.instrs;
    match b.terminator with
    | Br target -> run target
    | Cbr { cond; if_true; if_false } ->
        run (if operand m cond <> 0l then if_true else if_false)
    | Ret value ->
        raise (Returned (Option.fold ~none:0l ~some:(operand m) value))
    | Abort _ -> failwith "unexpected fixture abort"
    | Suspend _ -> failwith "unexpected fixture suspend"
    | Switch { value; cases; default } -> run (selected m value cases default)
  in
  try run (List.hd f.blocks).label
  with Returned value -> (value, List.rev m.trace)

let run_structured body params =
  let m = machine params in
  let rec run body = List.iter node body
  and node : Flow.t -> unit = function
    | Actions (label, instrs) -> actions m label instrs
    | Block (label, body) -> (
        try run body with Branch target when target = label -> ())
    | Loop (label, body) ->
        let rec again () =
          try run body with Branch target when target = label -> again ()
        in
        again ()
    | If (cond, yes, no) -> run (if operand m cond <> 0l then yes else no)
    | Br target -> raise (Branch target)
    | Switch (value, cases, default) ->
        raise (Branch (selected m value cases default))
    | Ret (_, value) ->
        raise (Returned (Option.fold ~none:0l ~some:(operand m) value))
    | Abort _ -> failwith "unexpected structured abort"
  in
  try
    run body;
    failwith "structured fixture fell through"
  with Returned value -> (value, List.rev m.trace)

let all_actions body =
  let rec collect = function
    | Flow.Actions (label, _) -> [ label ]
    | Block (_, body) | Loop (_, body) -> List.concat_map collect body
    | If (_, yes, no) -> List.concat_map collect (yes @ no)
    | Br _ | Switch _ | Ret _ | Abort _ -> []
  in
  List.concat_map collect body

let verify f inputs =
  let lowered = repair_exn f in
  check (lowered = repair_exn f) "repair is not deterministic";
  check (repair_exn lowered = lowered) "repair is not idempotent";
  let cfg = cfg_exn lowered in
  check
    (Dom.irreducible_edges cfg (Dom.compute cfg) = [])
    "repair left an irreducible backedge";
  let body = flow_exn cfg in
  let labels = all_actions body in
  check
    (List.length labels = S.cardinal (Cfg.reachable cfg))
    "structured code duplicates or drops blocks";
  check
    (S.equal (S.of_list labels) (Cfg.reachable cfg))
    "structured code has the wrong blocks";
  let source_labels =
    S.of_list (List.map (fun (b : L.Block.t) -> b.label) f.blocks)
  in
  List.iter
    (fun (b : L.Block.t) ->
      if S.mem b.label (Cfg.reachable cfg) then
        let rewritten =
          List.find (fun (x : L.Block.t) -> x.label = b.label) lowered.blocks
        in
        check (rewritten.instrs = b.instrs) "repair changed source actions")
    f.blocks;
  List.iter
    (fun params ->
      let expected = run_cfg f params in
      let filter (value, trace) =
        (value, List.filter (fun l -> S.mem l source_labels) trace)
      in
      check
        (filter (run_cfg lowered params) = expected)
        "repair changed execution";
      check
        (filter (run_structured body params) = expected)
        "structured code changed execution")
    inputs;
  lowered

let copy dest src = L.Instr.Copy { dest; src }
let binary dest op lhs rhs = L.Instr.Binary { dest; op; lhs; rhs }
let int n = L.Operand.Int (Int32.of_int n)
let branch cond if_true if_false = L.Terminator.Cbr { cond; if_true; if_false }
let finish = block "exit" (L.Terminator.Ret (Some (Var "score")))

let declarations name blocks =
  func name
    ~params:[ ("flag", TBool); ("limit", TInt) ]
    ~locals:[ ("i", TInt); ("score", TInt); ("$reloop.0", TInt) ]
    ~temps:[ ("next", TInt); ("sum", TInt); ("more", TBool) ]
    blocks

let increment amount =
  [
    binary "next" Iadd (Var "i") (int 1);
    copy "i" (Temp "next");
    binary "sum" Iadd (Var "score") (int amount);
    copy "score" (Temp "sum");
  ]

let inputs =
  List.concat_map
    (fun flag ->
      List.map
        (fun limit ->
          [ ("flag", Int32.of_int flag); ("limit", Int32.of_int limit) ])
        [ 0; 1; 4 ])
    [ 0; 1 ]

let () =
  let diamond =
    declarations "diamond"
      [
        block "entry" (branch (Var "flag") "left" "right");
        block ~instrs:[ copy "score" (int 11) ] "left" (Br "exit");
        block ~instrs:[ copy "score" (int 22) ] "right" (Br "exit");
        finish;
        block "dead" (Br "dead");
      ]
  in
  let cfg = cfg_exn diamond in
  let dom = Dom.compute cfg in
  check (Dom.immediate dom "left" = Some "entry") "wrong diamond dominator";
  check (Dom.immediate dom "exit" = Some "entry") "join dominated by an arm";
  check (Dom.immediate dom "dead" = None) "unreachable node has a dominator";
  check
    (not (Dom.dominates dom "dead" "dead"))
    "unreachable node participates in dominance";
  let lowered = verify diamond inputs in
  check
    (lowered.locals = diamond.locals)
    "reducible diamond acquired a selector";
  let normal_loop =
    declarations "loop"
      [
        block ".L.reloop.1" (Br "header");
        block
          ~instrs:[ binary "more" Ilt (Var "i") (Var "limit") ]
          "header"
          (branch (Temp "more") "body" "exit");
        block ~instrs:(increment 7) "body" (Br "header");
        finish;
      ]
  in
  check (verify normal_loop inputs = normal_loop) "reducible loop was rewritten";
  let resume_loop =
    {
      normal_loop with
      name = "resume";
      blocks =
        block "entry" (branch (Var "flag") "header" "body")
        :: List.tl normal_loop.blocks;
    }
  in
  check
    (match Flow.of_cfg (cfg_exn resume_loop) with
    | Error (_ :: _) -> true
    | _ -> false)
    "structurer accepted irreducible input";
  let repaired = verify resume_loop inputs in
  check
    (List.length repaired.locals = List.length resume_loop.locals + 1)
    "multi-entry loop did not get one selector";
  let nested =
    declarations "nested"
      [
        block "entry" (Br "outer");
        block "outer" (branch (Var "flag") "a" "b");
        block ~instrs:(increment 3) "a" (Br "b");
        block
          ~instrs:(increment 5 @ [ binary "more" Ilt (Var "i") (Var "limit") ])
          "b"
          (branch (Temp "more") "a" "latch");
        block
          ~instrs:[ binary "more" Ilt (Var "i") (int 8) ]
          "latch"
          (branch (Temp "more") "outer" "exit");
        finish;
      ]
  in
  ignore (verify nested inputs);
  let same_edge =
    declarations "same_edge"
      [
        block "entry" (branch (Var "flag") "body" "body");
        block ~instrs:[ copy "score" (int 42) ] "body" (Br "exit");
        finish;
      ]
  in
  ignore (verify same_edge inputs);
  let self_loop =
    declarations "self"
      [
        block "entry" (Br "body");
        block
          ~instrs:(increment 1 @ [ binary "more" Ilt (Var "i") (Var "limit") ])
          "body"
          (branch (Temp "more") "body" "exit");
        finish;
      ]
  in
  check
    (verify self_loop inputs = self_loop)
    "self-loop was treated as irreducible";
  let entry_loop =
    declarations "entry_loop"
      [
        block
          ~instrs:(increment 2 @ [ binary "more" Ilt (Var "i") (Var "limit") ])
          "entry"
          (branch (Temp "more") "entry" "exit");
        finish;
      ]
  in
  check
    (verify entry_loop inputs = entry_loop)
    "function-entry loop was rewritten";
  let triple =
    declarations "three_entries"
      [
        block
          ~instrs:[ binary "more" Ieq (Var "mode") (int 0) ]
          "entry"
          (branch (Temp "more") "a" "split");
        block
          ~instrs:[ binary "more" Ieq (Var "mode") (int 1) ]
          "split"
          (branch (Temp "more") "b" "c");
        block
          ~instrs:(increment 1 @ [ binary "more" Ilt (Var "i") (Var "limit") ])
          "a"
          (branch (Temp "more") "b" "exit");
        block
          ~instrs:(increment 2 @ [ binary "more" Ilt (Var "i") (Var "limit") ])
          "b"
          (branch (Temp "more") "c" "exit");
        block
          ~instrs:(increment 3 @ [ binary "more" Ilt (Var "i") (Var "limit") ])
          "c"
          (branch (Temp "more") "a" "exit");
        finish;
      ]
  in
  let triple =
    { triple with params = [ ("mode", L.TInt); ("limit", L.TInt) ] }
  in
  let cases =
    List.concat_map
      (fun mode ->
        List.map
          (fun limit ->
            [ ("mode", Int32.of_int mode); ("limit", Int32.of_int limit) ])
          [ 0; 1; 4 ])
      [ 0; 1; 2 ]
  in
  let repaired = verify triple cases in
  check
    (List.length repaired.locals = List.length triple.locals + 1)
    "three-entry SCC did not get exactly one selector";
  (* A switch's targets all become enclosing labels, whether it picks a case,
     shares one target between cases or falls to its default, and whether its
     targets join again or continue a loop. Lowering it to a chain of tests
     instead must run the same blocks in the same order. *)
  let switch value cases default =
    L.Terminator.Switch { value; cases; default }
  in
  let flat =
    declarations "flat_switch"
      [
        block "entry" (switch (Var "limit") [ "zero"; "one"; "zero" ] "other");
        block ~instrs:[ copy "score" (int 10) ] "zero" (Br "exit");
        block ~instrs:[ copy "score" (int 20) ] "one" (Br "exit");
        block ~instrs:[ copy "score" (int 30) ] "other" (Br "exit");
        finish;
      ]
  in
  let looped =
    declarations "looped_switch"
      [
        block "entry" (Br "header");
        block
          ~instrs:[ binary "more" Ilt (Var "i") (Var "limit") ]
          "header"
          (branch (Temp "more") "body" "exit");
        block "body" (switch (Var "i") [ "first"; "second" ] "rest");
        block ~instrs:(increment 1) "first" (Br "header");
        block ~instrs:(increment 10) "second" (Br "header");
        block ~instrs:(increment 100) "rest" (Br "header");
        finish;
      ]
  in
  List.iter
    (fun f ->
      ignore (verify f inputs);
      let chained = Liveoak_ir.Loir_switch.func f in
      check
        (List.for_all
           (fun (b : L.Block.t) ->
             match b.terminator with Switch _ -> false | _ -> true)
           chained.blocks)
        "Loir_switch left a switch";
      let labels =
        S.of_list (List.map (fun (b : L.Block.t) -> b.label) f.blocks)
      in
      List.iter
        (fun params ->
          let value, trace = run_cfg chained params in
          check
            ((value, List.filter (fun l -> S.mem l labels) trace)
            = run_cfg f params)
            "Loir_switch changed execution")
        inputs)
    [ flat; looped ];
  (match Repair.func { normal_loop with blocks = [] } with
  | Error [ Cfg.Empty_function _ ] -> ()
  | _ -> failwith "empty CFG was not rejected");
  match
    Repair.func { normal_loop with blocks = [ block "entry" (Br "missing") ] }
  with
  | Error [ Cfg.Missing_target _ ] -> ()
  | _ -> failwith "missing target was not rejected"
