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
    generator = None;
    ret = L.TVoid;
    source =
      Some
        {
          name = "f";
          line = Liveoak_support.Loc.of_line 1;
          ret = None;
          vars =
            List.map
              (fun (name, ty) : L.Source.var ->
                { name; ty; line = Liveoak_support.Loc.of_line 1 })
              [
                ("this", L.Source.Ref "C");
                ("p", Ref "C");
                ("flag", Bool);
                ("q", Ref "C");
              ];
        };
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
  let named = [ "this"; "p"; "flag"; "q" ] in
  check
    (instrs kept "entry" = L.Instr.Keep_alive named :: instrs func "entry")
    "no keep-alive at the entry";
  List.iter
    (fun label ->
      check (instrs kept label = instrs func label) "a later block changed")
    [ "next"; "exit"; "fail" ];
  check
    (Keep.func { func with source = None } = { func with source = None })
    "a function the compiler made up changed";
  (* LOIR liveness, which the Wasm backend roots by, keeps the named variables
     live everywhere in a debug build, without knowing it is one: at the call,
     where [p] is otherwise dead, and before [q]'s assignment, where its old
     value is otherwise dead. *)
  let live_in_entry f =
    let cfg =
      match Liveoak_ir.Loir_cfg.build f with
      | Ok cfg -> cfg
      | Error _ -> failwith "invalid fixture CFG"
    in
    let live = Liveness.analyze cfg in
    match List.rev (Liveness.before live "entry") with
    | at_call :: at_copy :: _ -> (at_copy, at_call)
    | _ -> failwith "unexpected entry block"
  in
  let mem name set = Liveness.Value_set.mem (Liveness.Value.Var name) set in
  let at_copy, at_call = live_in_entry func in
  check (not (mem "p" at_call)) "a dead pointer is live in the optimized build";
  check
    (not (mem "q" at_copy))
    "an overwritten value is live in the optimized build";
  let at_copy, at_call = live_in_entry kept in
  check (mem "p" at_call) "a named pointer is dead at a call in a debug build";
  check (mem "q" at_copy) "a named pointer is dead before its assignment";
  check (not (mem "join" at_call)) "an unnamed local was kept alive";
  (* Native liveness keeps them too, so no slot of theirs is ever cleared. *)
  let native_kept f =
    match Native.Prepared_function.create ~literals:[] f with
    | Error _ -> failwith "preparation failed"
    | Ok prepared ->
        let mir = Native.Prepared_function.func prepared in
        let live = Native.Prepared_function.liveness prepared in
        let kept = mir.kept in
        List.iter
          (fun (facts : Native.Mir_liveness.instruction_facts) ->
            check
              (Native.Mir.Vreg_set.subset kept facts.before
              && Native.Mir.Vreg_set.subset kept facts.after)
              "a kept register is dead somewhere")
          (Native.Mir_liveness.instructions live);
        List.sort compare
          (List.map
             (fun (v : Native.Mir.Vreg.t) -> v.name)
             (Native.Mir.Vreg_set.elements kept))
  in
  check (native_kept func = []) "an optimized function keeps variables";
  check
    (native_kept kept = List.sort compare named)
    "a debug function does not keep the named variables"
