open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_ir
open Loir
module L = Loir_liveness

let block ?(instrs = []) label terminator : Block.t =
  { label; hint = None; instrs; terminator }

let func ?(params = []) ?(locals = []) ?(temps = []) ?(ret = TVoid) name blocks :
    Func.t =
  { name; params; locals; temps; ret; blocks }

let set values =
  List.fold_left (fun set value -> L.Vreg_set.add value set) L.Vreg_set.empty values

let positions values =
  List.fold_left
    (fun set position -> L.Position_set.add position set)
    L.Position_set.empty values

let assert_set expected actual = assert (L.Vreg_set.equal (set expected) actual)

let cfg_exn func =
  match Loir_cfg.build func with Ok cfg -> cfg | Error _ -> assert false

let analyze_exn func =
  match L.analyze func (cfg_exn func) with
  | Ok analysis -> analysis
  | Error error -> failwith (Format.asprintf "%a" L.pp_error error)

let dispatch : virtual_dispatch =
  {
    receiver_class = "A";
    method_owner = "A";
    method_name = "m";
    slot = 0;
  }

let assert_use_def expected_use expected_def ({ use; def } : L.use_def) =
  assert_set expected_use use;
  assert_set expected_def def

let test_instruction_use_def () =
  let open L.Vreg in
  assert_use_def [ Var "x"; Temp "r" ] [ Temp "d" ]
    (L.use_def_of_instruction
       (Instr.Binary
          {
            dest = "d";
            op = Instr.Iadd;
            lhs = Operand.Var "x";
            rhs = Operand.Temp "r";
          }));
  assert_use_def [ Temp "x" ] [ Temp "d" ]
    (L.use_def_of_instruction
       (Instr.Unary { dest = "d"; op = Instr.Ineg; operand = Operand.Temp "x" }));
  assert_use_def [ Var "x" ] [ Var "x" ]
    (L.use_def_of_instruction
       (Instr.Copy { dest = "x"; src = Operand.Var "x" }));
  assert_use_def [ Var "base" ] [ Temp "d" ]
    (L.use_def_of_instruction
       (Instr.Load
          { dest = "d"; base = Operand.Var "base"; offset = Offset.Field 0 }));
  assert_use_def [ Var "base"; Temp "value" ] []
    (L.use_def_of_instruction
       (Instr.Store
          {
            base = Operand.Var "base";
            offset = Offset.Field 0;
            value = Operand.Temp "value";
          }));
  assert_use_def [ Var "base"; Temp "value" ] []
    (L.use_def_of_instruction
       (Instr.Gc_write_barrier
          {
            base = Operand.Var "base";
            offset = Offset.Field 0;
            value = Operand.Temp "value";
          }));
  assert_use_def [ Var "x" ] [ Temp "d" ]
    (L.use_def_of_instruction
       (Instr.Call
          { dest = Some "d"; callee = "f"; args = [ Operand.Var "x" ] }));
  assert_use_def [ Temp "callee"; Var "x" ] [ Temp "d" ]
    (L.use_def_of_instruction
       (Instr.Call_indirect
          {
            dest = Some "d";
            callee = Operand.Temp "callee";
            args = [ Operand.Var "x" ];
            dispatch;
          }));
  assert_use_def [ Var "x" ] []
    (L.use_def_of_instruction
       (Instr.Nullcheck { ptr = Operand.Var "x"; method_name = "m" }));
  assert_use_def [] [] (L.use_def_of_terminator (Terminator.Br "next"));
  assert_use_def [ Var "c" ] []
    (L.use_def_of_terminator
       (Terminator.Cbr { cond = Operand.Var "c"; if_true = "t"; if_false = "f" }));
  assert_use_def [ Temp "r" ] []
    (L.use_def_of_terminator (Terminator.Ret (Some (Operand.Temp "r"))));
  assert_use_def [ Var "x" ] []
    (L.use_def_of_terminator
       (Terminator.Abort { callee = "abort"; args = [ Operand.Var "x" ] }))

let test_block_use_def () =
  let fblock =
    block
      ~instrs:
        [
          Instr.Binary
            {
              dest = "t0";
              op = Instr.Iadd;
              lhs = Operand.Var "x";
              rhs = Operand.Int 1l;
            };
          Instr.Copy { dest = "x"; src = Operand.Temp "t0" };
          Instr.Binary
            {
              dest = "t1";
              op = Instr.Iadd;
              lhs = Operand.Var "x";
              rhs = Operand.Var "y";
            };
        ]
      "entry" (Terminator.Ret (Some (Operand.Temp "t1")))
  in
  assert_use_def
    L.Vreg.[ Var "x"; Var "y" ]
    L.Vreg.[ Temp "t0"; Var "x"; Temp "t1" ]
    (L.use_def_of_block fblock)

let test_branch_range_interval_and_holes () =
  let f =
    func
      ~params:[ ("c", TBool); ("p", TInt) ]
      ~locals:[ ("a", TInt); ("unused", TInt) ]
      ~temps:[ ("t0", TInt); ("t1", TInt) ] ~ret:TInt "diamond"
      [
        block "entry"
          (Terminator.Cbr
             {
               cond = Operand.Var "c";
               if_true = "yes";
               if_false = "no";
             });
        block
          ~instrs:
            [
              Instr.Unary
                { dest = "t0"; op = Instr.Ineg; operand = Operand.Var "p" };
              Instr.Unary
                { dest = "t1"; op = Instr.Ineg; operand = Operand.Temp "t0" };
              Instr.Copy { dest = "a"; src = Operand.Int 2l };
            ]
          "yes" (Terminator.Br "join");
        block ~instrs:[ Instr.Copy { dest = "a"; src = Operand.Int 1l } ] "no"
          (Terminator.Br "join");
        block "join" (Terminator.Ret (Some (Operand.Var "a")));
      ]
  in
  let cfg = cfg_exn f in
  assert (Loir_cfg.reverse_postorder cfg = [ "entry"; "no"; "yes"; "join" ]);
  let analysis =
    match L.analyze f cfg with Ok analysis -> analysis | Error _ -> assert false
  in
  let facts label = Option.get (L.block_facts analysis label) in
  assert_set L.Vreg.[ Var "c"; Var "p" ] (facts "entry").live_in;
  assert_set L.Vreg.[ Var "p" ] (facts "yes").live_in;
  assert_set [] (facts "no").live_in;
  assert_set L.Vreg.[ Var "a" ] (facts "join").live_in;
  assert
    (List.map (fun (facts : L.instruction_facts) -> facts.position)
       (L.instructions analysis)
    = [ 1; 2; 3; 4; 5; 6; 7; 8 ]);
  let a = L.Vreg.Var "a" in
  assert
    (L.Position_set.equal (L.live_range analysis a)
       (positions [ 2; 3; 6; 7; 8 ]));
  (match L.live_interval analysis a with
  | Some interval ->
      assert (interval.first = 2);
      assert (interval.last = 8);
      assert (L.Position_set.equal interval.holes (positions [ 4; 5 ]))
  | None -> assert false);
  assert
    (L.Position_set.is_empty (L.live_range analysis (L.Vreg.Var "unused")));
  assert (L.live_interval analysis (L.Vreg.Var "unused") = None);
  let a_def = Option.get (L.facts_at_position analysis 2) in
  assert_set [] a_def.before;
  assert_set L.Vreg.[ Var "a" ] a_def.after;
  let hole = Option.get (L.facts_at_position analysis 4) in
  assert (not (L.Vreg_set.mem a hole.before));
  assert (not (L.Vreg_set.mem a hole.after))

let test_loop_fixed_point_and_interval () =
  let f =
    func ~params:[ ("c", TBool); ("n", TInt) ] ~temps:[ ("t", TInt) ] ~ret:TInt
      "loop"
      [
        block "entry" (Terminator.Br "header");
        block "header"
          (Terminator.Cbr
             {
               cond = Operand.Var "c";
               if_true = "body";
               if_false = "exit";
             });
        block
          ~instrs:
            [
              Instr.Binary
                {
                  dest = "t";
                  op = Instr.Iadd;
                  lhs = Operand.Var "n";
                  rhs = Operand.Int 1l;
                };
              Instr.Copy { dest = "n"; src = Operand.Temp "t" };
            ]
          "body" (Terminator.Br "header");
        block "exit" (Terminator.Ret (Some (Operand.Var "n")));
      ]
  in
  let analysis = analyze_exn f in
  let header = Option.get (L.block_facts analysis "header") in
  let body = Option.get (L.block_facts analysis "body") in
  assert_set L.Vreg.[ Var "c"; Var "n" ] header.live_in;
  assert_set L.Vreg.[ Var "c"; Var "n" ] body.live_out;
  let range = L.live_range analysis (L.Vreg.Var "n") in
  assert (L.Position_set.equal range (positions [ 1; 2; 3; 4; 5; 6 ]));
  (match L.live_interval analysis (L.Vreg.Var "n") with
  | Some interval ->
      assert (interval.first = 1 && interval.last = 6);
      assert (L.Position_set.is_empty interval.holes)
  | None -> assert false)

let test_safepoint_roots () =
  let f =
    func
      ~params:[ ("p", TPtr); ("raw", TAddr) ]
      ~locals:[ ("dead", TPtr) ] ~temps:[ ("r", TPtr) ] ~ret:TPtr "roots"
      [
        block
          ~instrs:
            [
              Instr.Call
                {
                  dest = Some "r";
                  callee = "make";
                  args = [ Operand.Var "p" ];
                };
              Instr.Call_indirect
                {
                  dest = None;
                  callee = Operand.Var "raw";
                  args = [ Operand.Temp "r" ];
                  dispatch;
                };
            ]
          "roots" (Terminator.Ret (Some (Operand.Temp "r")));
      ]
  in
  let analysis = analyze_exn f in
  assert_set L.Vreg.[ Var "p" ]
    (L.roots_before analysis { block = "roots"; instruction_index = 0 });
  assert_set L.Vreg.[ Temp "r" ]
    (L.roots_before analysis { block = "roots"; instruction_index = 1 });
  let second =
    Option.get
      (L.instruction_facts analysis
         { block = "roots"; instruction_index = 1 })
  in
  assert (L.Vreg_set.mem (L.Vreg.Var "raw") second.before);
  assert
    (not
       (L.Vreg_set.mem (L.Vreg.Var "raw")
          (L.roots_before analysis { block = "roots"; instruction_index = 1 })));
  assert
    (L.Position_set.is_empty
       (L.live_range analysis (L.Vreg.Var "dead")))

let test_validation () =
  let unreachable =
    func "unreachable"
      [
        block "entry" (Terminator.Ret None);
        block "dead" (Terminator.Ret None);
      ]
  in
  (match L.analyze unreachable (cfg_exn unreachable) with
  | Error (L.Unreachable_blocks [ "dead" ]) -> ()
  | _ -> assert false);
  let unknown =
    func "unknown"
      [ block "unknown" (Terminator.Ret (Some (Operand.Var "missing"))) ]
  in
  (match L.analyze unknown (cfg_exn unknown) with
  | Error (L.Unknown_vreg (L.Vreg.Var "missing")) -> ()
  | _ -> assert false)

let lower_source source =
  let ctx = Pass.default_ctx in
  let program, layout =
    Lexer.of_string source |> Pass.apply ctx Parser.pass
    |> Pass.apply ctx Wellformed.pass
    |> Pass.apply ctx Inherit.pass
    |> Pass.apply ctx Resolve.pass
    |> Pass.apply ctx Typecheck.pass
    |> Pass.apply ctx Entrypoint.pass
    |> Pass.apply ctx Desugar.pass
    |> Pass.apply ctx Layout.pass
  in
  match Loir_lower.lower program layout with Ok program -> program | Error _ -> assert false

let test_lowered_program () =
  let program =
    lower_source
      {|
class Main () {
  int main() {
    int n;
    n = 0;
    while ((n < 3)) { n = (n + 1); }
    return n;
  }
}
|}
  in
  List.iter
    (fun (function_ : Func.t) ->
      let cfg = cfg_exn function_ in
      match L.analyze function_ cfg with Ok _ -> () | Error _ -> assert false)
    program.functions

let () =
  test_instruction_use_def ();
  test_block_use_def ();
  test_branch_range_interval_and_holes ();
  test_loop_fixed_point_and_interval ();
  test_safepoint_roots ();
  test_validation ();
  test_lowered_program ();
  print_endline "test_liveness: all assertions passed"
