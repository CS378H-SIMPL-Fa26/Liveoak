module L = Liveoak_ir.Loir
module Keep = Liveoak_ir.Loir_keep_named
module Liveness = Liveoak_ir.Loir_liveness
module Native = Liveoak_backend.Native

let check condition message = if not condition then failwith message

let block label instrs terminator : L.Block.t =
  { label; hint = None; instrs; terminator }

let collect = L.Instr.Call { dest = None; callee = "lo_gc_collect"; args = [] }

(* [p] is dead before the call in [entry]; every exit kind appears once. *)
let func : L.Func.t =
  {
    name = "f";
    params = [ ("this", L.TPtr); ("p", L.TPtr); ("flag", L.TBool) ];
    locals = [ ("q", L.TPtr); ("join", L.TPtr) ];
    temps = [];
    ret = L.TVoid;
    line = Liveoak_support.Loc.dummy;
    named = [ "this"; "p"; "flag"; "q" ];
    blocks =
      [
        block "entry"
          [ L.Instr.Copy { dest = "q"; src = L.Operand.Var "p" }; collect ]
          (Cbr { cond = Var "flag"; if_true = "next"; if_false = "fail" });
        block "next" [] (Br "exit");
        block "exit" [] (Ret None);
        block "fail" [] (Abort { callee = "lo_abort"; args = [] });
      ];
  }

let instrs (f : L.Func.t) label =
  (List.find (fun (b : L.Block.t) -> b.label = label) f.blocks).instrs

let () =
  let kept = Keep.func func in
  let keep = L.Instr.Keep_alive func.named in
  check (instrs kept "exit" = [ keep ]) "no keep-alive before a return";
  check (instrs kept "fail" = [ keep ]) "no keep-alive before an abort";
  check (instrs kept "entry" = instrs func "entry") "a branch acquired a use";
  check (instrs kept "next" = []) "a jump acquired a use";
  check
    (Keep.func { func with named = [] } = { func with named = [] })
    "a function without named variables changed";
  (* LOIR liveness, which the Wasm backend roots by, keeps the named variables
     live at calls in a debug build, without knowing it is one. *)
  let live_at_call f =
    let cfg =
      match Liveoak_ir.Loir_cfg.build f with
      | Ok cfg -> cfg
      | Error _ -> failwith "invalid fixture CFG"
    in
    match Liveness.before (Liveness.analyze cfg) "entry" with
    | [ _; at_call ] -> at_call
    | _ -> failwith "unexpected entry block"
  in
  let p = Liveness.Value.Var "p" and join = Liveness.Value.Var "join" in
  check
    (not (Liveness.Value_set.mem p (live_at_call func)))
    "a dead pointer is live in the optimized build";
  check
    (Liveness.Value_set.mem p (live_at_call kept))
    "a named pointer is dead at a call in a debug build";
  check
    (not (Liveness.Value_set.mem join (live_at_call kept)))
    "an unnamed local was kept alive";
  (* Native exits read the kept variables themselves, so they are still live,
     and roots, at an abort's runtime call. *)
  let exit_reads f =
    match Native.Prepared_function.create ~literals:[] f with
    | Error _ -> failwith "preparation failed"
    | Ok prepared ->
        List.filter_map
          (fun (b : Native.Mir.block) ->
            match b.terminator with
            | Ret { keep; _ } | Abort { keep; _ } ->
                Some (List.map (fun (v : Native.Mir.Vreg.t) -> v.name) keep)
            | Jmp _ | Jcc _ -> None)
          (Native.Prepared_function.func prepared).blocks
  in
  check (exit_reads func = [ []; [] ]) "an optimized exit keeps variables";
  check
    (exit_reads kept = [ func.named; func.named ])
    "a debug exit does not read the named variables"
