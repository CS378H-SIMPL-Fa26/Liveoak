open Liveoak_support

let () =
  assert (not (Pass.should_dump No_dump "parse"));
  assert (Pass.should_dump All "parse");
  assert (Pass.should_dump (Only Nonempty.[ "parse" ]) "parse");
  assert (not (Pass.should_dump (Only Nonempty.[ "parse" ]) "check"));
  assert (Pass.should_dump (Only Nonempty.[ "parse"; "check" ]) "check");
  assert (Pass.should_dump (Only Nonempty.[ "all" ]) "all");
  assert (not (Pass.should_dump (Only Nonempty.[ "all" ]) "parse"));

  (* A non-Diag exception escaping a pass is wrapped in the pass's sentinel
     code, so the E_*-on-stderr contract survives crashes. *)
  let crashing =
    Pass.make ~name:"boom" ~sentinel:Error_code.E_WELL_FORMEDNESS_OTHER
      (fun () -> failwith "kaboom")
  in
  let rendered d = Format.asprintf "%a" (Diag.pp ~file:"t") d in
  (match Diag.protect (fun () -> Pass.apply Pass.default_ctx crashing ()) with
  | Error d ->
      assert (
        rendered d
        = "t: error[E_WELL_FORMEDNESS_OTHER]: pass boom crashed: \
           Failure(\"kaboom\")")
  | Ok _ -> assert false);

  (* A Diag.Error raised by the pass itself passes through untouched. *)
  let diagnosing =
    Pass.make ~name:"diag" ~sentinel:Error_code.E_WELL_FORMEDNESS_OTHER
      (fun () ->
        Diag.errorf ~code:Error_code.E_PARSE_PHASE_OTHER ~loc:(Loc.of_line 3)
          "original")
  in
  (match Diag.protect (fun () -> Pass.apply Pass.default_ctx diagnosing ()) with
  | Error d -> assert (rendered d = "t:3: error[E_PARSE_PHASE_OTHER]: original")
  | Ok _ -> assert false);
  print_endline "test_pass: all assertions passed"
