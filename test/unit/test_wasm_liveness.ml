module L = Liveoak_ir.Loir
module Live = Liveoak_backend.Wasm.Liveness
module S = Live.Value_set

let check actual expected message =
  if not (S.equal actual (S.of_list expected)) then failwith message

let block label instrs terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let () =
  let func : L.Func.t =
    {
      name = "live";
      params =
        [ ("keep", TPtr); ("dead", TPtr); ("address", TAddr); ("cond", TBool) ];
      locals = [ ("saved", TPtr) ];
      temps = [ ("result", TPtr) ];
      ret = TPtr;
      line = Liveoak_support.Loc.dummy;
      named = [];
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
        ];
    }
  in
  let live = Live.analyze func in
  check (Live.entry live "entry") [ Var "keep" ]
    "dead parameter or untraced address entered pointer live set";
  check
    (List.nth (Live.before live "entry") 1)
    [ Var "saved" ]
    "call result was live before its definition, or saved value was lost";
  check (Live.entry live "left")
    [ Var "saved"; Temp "result" ]
    "pointer call arguments not live";
  check (Live.entry live "right") [] "overwrite did not kill old pointer";
  check (Live.entry live "loop") [ Var "saved" ]
    "loop fixed point did not preserve pointer returned on exit";
  check
    (Live.before_terminator live "exit")
    [ Var "saved" ] "pointer return operand not live";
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
    (Live.entry (Live.analyze namespaces) "entry")
    [ Var "x" ] "temporary definition killed same-named variable";
  let abort =
    {
      func with
      blocks =
        [ block "entry" [] (Abort { callee = "abort"; args = [ Var "keep" ] }) ];
    }
  in
  check
    (Live.before_terminator (Live.analyze abort) "entry")
    [ Var "keep" ] "abort operands not live at terminal safepoint"
