open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_ir
open Loir

let block ?(instrs = []) label terminator : Block.t =
  { label; hint = None; instrs; terminator }

let func ?(params = []) ?(locals = []) ?(temps = []) ?(ret = TVoid) name blocks
    : Func.t =
  { name; params; locals; temps; ret; blocks; source = None; generator = None }

let return_block name = block name (Terminator.Ret None)

let cfg_exn func =
  match Loir_cfg.build func with
  | Ok cfg -> cfg
  | Error errors ->
      failwith
        (String.concat "; "
           (List.map (Format.asprintf "%a" Loir_cfg.pp_error) errors))

let program_graph_exn program =
  match Loir_program_graph.build program with
  | Ok graph -> graph
  | Error errors ->
      failwith
        (String.concat "; "
           (List.map (Format.asprintf "%a" Loir_program_graph.pp_error) errors))

let targets_of_kind kind sites =
  match
    List.find_opt
      (fun (site : Loir_call_graph.callsite) -> site.kind = kind)
      sites
  with
  | Some site -> site.targets
  | None -> failwith "missing expected callsite kind"

let test_cfg_shape () =
  let open Terminator in
  let f =
    func "f"
      [
        block "entry" (Br "cond");
        block "cond"
          (Cbr { cond = Operand.Bool true; if_true = "body"; if_false = "exit" });
        block "body" (Br "cond");
        block "exit" (Ret None);
        block "dead" (Ret None);
      ]
  in
  let cfg = cfg_exn f in
  assert (Loir_cfg.function_name cfg = "f");
  assert (Loir_cfg.entry cfg = "entry");
  assert (Loir_cfg.labels cfg = [ "entry"; "cond"; "body"; "exit"; "dead" ]);
  assert (Loir_cfg.preorder cfg = [ "entry"; "cond"; "body"; "exit" ]);
  assert (Loir_cfg.postorder cfg = [ "body"; "exit"; "cond"; "entry" ]);
  assert (Loir_cfg.reverse_postorder cfg = [ "entry"; "cond"; "exit"; "body" ]);
  assert (Loir_cfg.layout cfg = [ "entry"; "cond"; "exit"; "body"; "dead" ]);
  assert (
    Loir_cfg.Label_set.elements (Loir_cfg.reachable cfg)
    = [ "body"; "cond"; "entry"; "exit" ]);
  (match Loir_cfg.back_edges cfg with
  | [ edge ] -> assert (edge.source = "body" && edge.target = "cond")
  | _ -> assert false);
  assert (
    List.map
      (fun (edge : Loir_cfg.edge) -> edge.source)
      (Loir_cfg.predecessors cfg "cond")
    = [ "entry"; "body" ]);
  assert (
    List.map
      (fun (edge : Loir_cfg.edge) -> edge.target)
      (Loir_cfg.successors cfg "cond")
    = [ "body"; "exit" ]);
  assert (
    Format.asprintf "%a" Loir_cfg.pp cfg
    = "cfg f entry entry\n\
      \  entry -> cond\n\
      \  cond -> true:body, false:exit\n\
      \  body -> cond\n\
      \  exit -> \n\
      \  dead ->  [unreachable]\n")

let test_cfg_validation () =
  (match Loir_cfg.build (func "empty" []) with
  | Error [ Loir_cfg.Empty_function "empty" ] -> ()
  | _ -> assert false);
  let invalid =
    func "invalid"
      [
        block "entry" (Terminator.Br "missing");
        block "entry" (Terminator.Ret None);
      ]
  in
  (match Loir_cfg.build invalid with
  | Error errors ->
      assert (
        List.exists
          (function Loir_cfg.Duplicate_label "entry" -> true | _ -> false)
          errors);
      assert (
        List.exists
          (function
            | Loir_cfg.Missing_target { source = "entry"; target = "missing" }
              ->
                true
            | _ -> false)
          errors)
  | Ok _ -> assert false);
  let same_target =
    cfg_exn
      (func "same"
         [
           block "entry"
             (Terminator.Cbr
                {
                  cond = Operand.Bool true;
                  if_true = "join";
                  if_false = "join";
                });
           return_block "join";
         ])
  in
  assert (List.length (Loir_cfg.successors same_target "entry") = 2);
  assert (List.length (Loir_cfg.predecessors same_target "join") = 2)

let call_graph_program () =
  let method_ owner name : Method_ref.t = { owner; name } in
  let animal = method_ "Animal" "speak" in
  let cat = method_ "Cat" "speak" in
  let other = method_ "Other" "close" in
  let classes : Class.t list =
    [
      { name = "Animal"; parent = None; fields = []; vtable = [ animal ] };
      { name = "Cat"; parent = Some "Animal"; fields = []; vtable = [ cat ] };
      { name = "Dog"; parent = Some "Animal"; fields = []; vtable = [ animal ] };
      { name = "Other"; parent = None; fields = []; vtable = [ other ] };
    ]
  in
  let dispatch : virtual_dispatch =
    {
      receiver_class = "Animal";
      method_owner = "Animal";
      method_name = "speak";
      slot = 0;
    }
  in
  let main_instrs =
    Instr.
      [
        Call
          {
            dest = None;
            callee = "lo.user.Animal.speak";
            args = [ Operand.Var "a" ];
          };
        Call_indirect
          {
            dest = None;
            callee = Operand.Temp "callee";
            args = [ Operand.Var "a" ];
            dispatch = Some dispatch;
          };
        Call { dest = Some "object"; callee = "lo_alloc"; args = [] };
        Gc_write_barrier
          {
            base = Operand.Var "a";
            offset = Offset.Field 0;
            value = Operand.Null;
          };
        Nullcheck { ptr = Operand.Var "a"; method_name = "speak" };
      ]
  in
  let functions =
    [
      func "lo.start"
        [
          block
            ~instrs:
              Instr.
                [
                  Call { dest = None; callee = "lo.user.Main.main"; args = [] };
                ]
            "lo.start" (Terminator.Ret None);
        ];
      func "lo.user.Main.main"
        [
          block ~instrs:main_instrs "lo.user.Main.main"
            (Terminator.Abort { callee = "lo_abort_test"; args = [] });
        ];
      func "lo.user.Animal.speak" [ return_block "lo.user.Animal.speak" ];
      func "lo.user.Cat.speak" [ return_block "lo.user.Cat.speak" ];
      func "lo.user.Other.close" [ return_block "lo.user.Other.close" ];
      func "unreachable" [ return_block "unreachable" ];
    ]
  in
  { classes; literals = []; functions }

let test_call_graph () =
  let program = call_graph_program () in
  let graph = Loir_call_graph.build program in
  assert (Loir_call_graph.entry graph = Some "lo.start");
  let sites = Loir_call_graph.callsites_from graph "lo.user.Main.main" in
  assert (List.length sites = 6);
  assert (
    List.for_all (fun (site : Loir_call_graph.callsite) -> site.may_gc) sites);
  let virtual_targets = targets_of_kind Loir_call_graph.Virtual sites in
  assert (
    Loir_call_graph.Target_set.mem
      (Loir_call_graph.Internal "lo.user.Animal.speak") virtual_targets);
  assert (
    Loir_call_graph.Target_set.mem
      (Loir_call_graph.Internal "lo.user.Cat.speak") virtual_targets);
  assert (
    not
      (Loir_call_graph.Target_set.mem
         (Loir_call_graph.Internal "lo.user.Other.close") virtual_targets));
  assert (Loir_call_graph.Target_set.cardinal virtual_targets = 2);
  assert (
    Loir_call_graph.Function_set.elements
      (Loir_call_graph.successors graph "lo.user.Main.main")
    = [ "lo.user.Animal.speak"; "lo.user.Cat.speak" ]);
  assert (
    Loir_call_graph.Function_set.elements
      (Loir_call_graph.reachable_functions graph)
    = [
        "lo.start";
        "lo.user.Animal.speak";
        "lo.user.Cat.speak";
        "lo.user.Main.main";
      ]);
  let barrier_targets = targets_of_kind Loir_call_graph.Write_barrier sites in
  assert (
    Loir_call_graph.Target_set.mem
      (Loir_call_graph.Runtime "lo_gc_write_barrier") barrier_targets);
  let abort =
    List.find
      (fun (site : Loir_call_graph.callsite) ->
        site.kind = Loir_call_graph.Abort_call)
      sites
  in
  assert (not abort.returns);
  assert (abort.point.instruction_index = 5);
  assert (String.length (Format.asprintf "%a" Loir_call_graph.pp graph) > 0)

let lower_source ?level source =
  let ctx = Pass.default_ctx in
  let program, layout =
    Lexer.of_string ?level source
    |> Pass.apply ctx Parser.pass
    |> Pass.apply ctx Wellformed.pass
    |> Pass.apply ctx Inherit.pass
    |> Pass.apply ctx Resolve.pass
    |> Pass.apply ctx Typecheck.pass
    |> Pass.apply ctx Entrypoint.pass
    |> Pass.apply ctx Desugar.pass
    |> Pass.apply ctx Layout.pass
  in
  match Loir_lower.lower program layout with
  | Ok program -> program
  | Error _ -> assert false

let test_lowered_virtual_metadata () =
  let program =
    lower_source
      {|
class Main () {
  int main() {
    Animal a;
    a = new Cat();
    return a.speak();
  }
}
class Animal () [ Animal() { ; } ] {
  int speak() { return 1; }
}
class Cat extends Animal () [ Cat() { super(); } ] {
  int speak() { return 2; }
}
|}
  in
  let dispatches =
    List.concat_map
      (fun (func : Func.t) ->
        List.concat_map
          (fun (block : Block.t) ->
            List.filter_map
              (function
                | Instr.Call_indirect { dispatch; _ } -> Some dispatch
                | _ -> None)
              block.instrs)
          func.blocks)
      program.functions
  in
  (match dispatches with
  | [ Some dispatch ] ->
      assert (dispatch.receiver_class = "Animal");
      assert (dispatch.method_owner = "Animal");
      assert (dispatch.method_name = "speak");
      assert (dispatch.slot = 0)
  | _ -> assert false);
  let graph = program_graph_exn program in
  assert (
    Loir_program_graph.Function_map.cardinal (Loir_program_graph.cfgs graph)
    = List.length program.functions);
  let call_graph = Loir_program_graph.call_graph graph in
  let main_sites =
    Loir_call_graph.callsites_from call_graph "lo.user.Main.main"
  in
  let targets = targets_of_kind Loir_call_graph.Virtual main_sites in
  assert (
    Loir_call_graph.Target_set.mem
      (Loir_call_graph.Internal "lo.user.Animal.speak") targets);
  assert (
    Loir_call_graph.Target_set.mem
      (Loir_call_graph.Internal "lo.user.Cat.speak") targets)

(* A resume goes through the address the generator carries, not a vtable, so
   its targets are the functions whose address the program takes: the resume
   function the factory stores. *)
let test_indirect_resume_targets () =
  let program =
    lower_source ~level:Level.Lo5
      {|
class Main () {
  int main() {
    gen int g;
    g = this.one();
    return g.next();
  }
  gen int one() { yield 1; }
}
|}
    |> Pass.apply Pass.default_ctx Loir_generators.pass
  in
  let call_graph = Loir_program_graph.call_graph (program_graph_exn program) in
  let resume = Loir_call_graph.Internal "lo.gen.Main.one.resume" in
  let targets =
    targets_of_kind Loir_call_graph.Indirect
      (Loir_call_graph.callsites_from call_graph "lo.user.Main.main")
  in
  assert (Loir_call_graph.Target_set.elements targets = [ resume ]);
  assert (
    Loir_call_graph.Function_set.mem "lo.gen.Main.one.resume"
      (Loir_call_graph.reachable_functions call_graph))

let test_program_validation () =
  let no_entry : Loir.t =
    {
      classes = [];
      literals = [];
      functions = [ func "f" [ return_block "f" ] ];
    }
  in
  (match Loir_program_graph.build no_entry with
  | Error errors ->
      assert (
        List.exists
          (function
            | Loir_program_graph.Missing_entry "lo.start" -> true | _ -> false)
          errors)
  | Ok _ -> assert false);
  let duplicate = func "lo.start" [ return_block "lo.start" ] in
  let malformed : Loir.t =
    { classes = []; literals = []; functions = [ duplicate; duplicate ] }
  in
  match Loir_program_graph.build malformed with
  | Error errors ->
      assert (
        List.exists
          (function
            | Loir_program_graph.Duplicate_function "lo.start" -> true
            | _ -> false)
          errors)
  | Ok _ -> assert false

let () =
  test_cfg_shape ();
  test_cfg_validation ();
  test_call_graph ();
  test_lowered_virtual_metadata ();
  test_indirect_resume_targets ();
  test_program_validation ();
  print_endline "test_cfg: all assertions passed"
