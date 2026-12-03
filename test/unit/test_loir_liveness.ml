module L = Liveoak_ir.Loir
module Live = Liveoak_ir.Loir_liveness
module S = Live.Value_set

let check actual expected message =
  if not (S.equal actual (S.of_list expected)) then failwith message

let block label instrs terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let analyze f =
  match Liveoak_ir.Loir_cfg.build f with
  | Ok cfg -> Live.analyze cfg
  | Error _ -> failwith "invalid fixture CFG"

let () =
  let func : L.Func.t =
    {
      name = "live";
      params =
        [ ("keep", TPtr); ("dead", TPtr); ("address", TAddr); ("cond", TBool) ];
      locals = [ ("saved", TPtr) ];
      temps = [ ("result", TPtr) ];
      ret = TPtr;
      source = None;
      generator = None;
      blocks =
        [
          block "entry"
            [
              L.Instr.Copy { dest = "saved"; src = Var "keep" };
              L.Instr.Call
                {
                  dest = Some "result";
                  callee = "allocate";
                  args = [ Var "address" ];
                };
            ]
            (Cbr { cond = Var "cond"; if_true = "left"; if_false = "right" });
          block "left"
            [
              L.Instr.Call
                {
                  dest = None;
                  callee = "consume";
                  args = [ Var "saved"; Temp "result" ];
                };
            ]
            (Br "loop");
          block "right"
            [ L.Instr.Copy { dest = "saved"; src = Null } ]
            (Br "loop");
          block "loop"
            [ L.Instr.Call { dest = None; callee = "safepoint"; args = [] } ]
            (Cbr { cond = Var "cond"; if_true = "loop"; if_false = "exit" });
          block "exit" [] (Ret (Some (Var "saved")));
          block "dead" [] (Ret (Some (Var "dead")));
        ];
    }
  in
  let live = analyze func in
  check
    (Live.live_in live "entry")
    [ Var "keep"; Var "address"; Var "cond" ]
    "dead parameter entered the live set, or a used one did not";
  check
    (List.nth (Live.before live "entry") 1)
    [ Var "saved"; Var "address"; Var "cond" ]
    "call result was live before its definition, or saved value was lost";
  check (Live.live_in live "left")
    [ Var "saved"; Temp "result"; Var "cond" ]
    "call arguments not live";
  check
    (Live.live_in live "right")
    [ Var "cond" ] "overwrite did not kill the old value";
  check (Live.live_in live "loop")
    [ Var "saved"; Var "cond" ]
    "loop fixed point did not preserve the value returned on exit";
  check
    (Live.before_terminator live "exit")
    [ Var "saved" ] "return operand not live";
  check (Live.live_in live "dead") [ Var "dead" ]
    "unreachable block has no facts";
  (* Mutable vars and generated temps can have exactly the same spelling. *)
  let namespaces =
    {
      func with
      params = [ ("x", TPtr) ];
      locals = [];
      temps = [ ("x", TPtr) ];
      blocks =
        [
          block "entry"
            [ L.Instr.Call { dest = Some "x"; callee = "allocate"; args = [] } ]
            (Ret (Some (Var "x")));
        ];
    }
  in
  check
    (Live.live_in (analyze namespaces) "entry")
    [ Var "x" ] "temporary definition killed same-named variable";
  let abort =
    {
      func with
      blocks =
        [ block "entry" [] (Abort { callee = "abort"; args = [ Var "keep" ] }) ];
    }
  in
  check
    (Live.before_terminator (analyze abort) "entry")
    [ Var "keep" ] "abort operands not live at terminal safepoint";
  (* A keep-alive's variables are live everywhere, wherever it stands: before
     their definition, across it, and up to the exit. *)
  let kept =
    {
      func with
      blocks =
        [
          block "entry"
            [
              L.Instr.Keep_alive [ "saved"; "keep" ];
              L.Instr.Copy { dest = "saved"; src = Null };
            ]
            (Abort { callee = "abort"; args = [] });
        ];
    }
  in
  let live = analyze kept in
  let both = [ Live.Value.Var "saved"; Var "keep" ] in
  List.iter
    (fun set -> check set both "a kept variable is dead somewhere")
    (Live.live_in live "entry"
    :: Live.before_terminator live "entry"
    :: Live.before live "entry")
