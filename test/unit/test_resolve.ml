open Liveoak_support
open Liveoak_frontend
open Liveoak_sema

let resolve source =
  let ast = Parser.parse_classes (Lexer.of_string source) in
  let ast = Pass.apply Pass.default_ctx Wellformed.pass ast in
  let returned, st = Pass.apply Pass.default_ctx Resolve.pass ast in
  assert (returned == ast);
  st

let get = Option.get

let () =
  let st =
    resolve
      {|
class A (int x, y; B b;) [
  A(int x) { this(); }
  A() { int y; if (true) { int z; ; } else { ; } }
] {
  int same(int x) { int y; if (true) { int z; ; } else { ; } return x; }
}
class B (A a;) { int same(bool x) { return 0; } }
class Empty () {}
|}
  in
  let a = get (Symtab.get_class st ~name:"A") in
  let b = get (Symtab.get_class st ~name:"B") in
  assert (
    List.map
      (fun (name, (f : Symtab.Field.t)) -> (name, f.index, f.ty))
      (Symtab.Class_scope.get_fields a)
    = [ ("x", 0, Ty.Int); ("y", 1, Ty.Int); ("b", 2, Ty.Class "B") ]);
  let method_scope = get (Symtab.Class_scope.get_method_scope a ~name:"same") in
  assert (
    List.map
      (fun (name, (v : Symtab.Binding.t)) -> (name, v.kind, v.slot))
      (Symtab.Method_scope.get_all method_scope)
    = Symtab.Binding.[ ("x", Formal, 0); ("y", Local, 1); ("z", Local, 2) ]);
  let lookup name =
    get (Symtab.lookup_instance st ~owner:"A" ~scope:method_scope ~name)
  in
  (match lookup "x" with
  | Frame v -> assert (v.kind = Formal && v.slot = 0)
  | _ -> assert false);
  (match lookup "y" with
  | Frame v -> assert (v.kind = Local && v.slot = 1)
  | _ -> assert false);
  (match lookup "b" with
  | Field (owner, f) -> assert (owner = "A" && f.index = 2)
  | _ -> assert false);
  List.iter
    (fun (name, expected) ->
      match lookup name with
      | Global g -> assert (g = expected)
      | _ -> assert false)
    Symtab.Global.[ ("in", In); ("out", Out); ("err", Err) ];
  assert (
    Symtab.lookup_instance st ~owner:"A" ~scope:method_scope ~name:"missing"
    = None);
  let b_scope = get (Symtab.Class_scope.get_method_scope b ~name:"same") in
  assert (
    (get (Symtab.Method_scope.get_binding b_scope ~var_name:"x")).ty = Ty.Bool);
  let ctor_scope = get (Symtab.Class_scope.get_constructor_scope a ~arity:0) in
  assert (List.map fst (Symtab.Method_scope.get_all ctor_scope) = [ "y"; "z" ]);
  (match
     get (Symtab.lookup_instance st ~owner:"A" ~scope:ctor_scope ~name:"x")
   with
  | Field (_, f) -> assert (f.index = 0)
  | _ -> assert false);
  assert (
    Symtab.Class_scope.get_delegation a ~arity:1
    = Some (Symtab.Delegation.Sibling 0));
  assert (Symtab.Class_scope.get_delegation a ~arity:0 = None);
  assert (Symtab.Class_scope.get_constructor_sig a ~arity:3 = None);
  assert (
    (get (Symtab.Class_scope.get_constructor_sig b ~arity:1)).formals
    = [ Ty.Class "A" ]);
  assert (Symtab.Class_scope.get_constructor_sig b ~arity:0 = None);
  let empty = get (Symtab.get_class st ~name:"Empty") in
  assert (
    (get (Symtab.Class_scope.get_constructor_sig empty ~arity:0)).formals = []);
  let input = get (Symtab.get_class st ~name:"Input") in
  let output = get (Symtab.get_class st ~name:"Output") in
  assert (Symtab.Class_scope.get_constructors input = []);
  assert (Symtab.Class_scope.get_constructors output = []);
  List.iter
    (fun (name, formals, ret) ->
      let sg = get (Symtab.Class_scope.get_method_sig input ~name) in
      assert (sg.owner = "Input" && sg.formals = formals && sg.ret = ret))
    Ast.
      [
        ("read_int", [], Ty.Int);
        ("read_bool", [], Ty.Bool);
        ("read_string", [], Ty.String);
        ("eof", [], Ty.Bool);
      ];
  List.iter
    (fun (name, formals, ret) ->
      let sg = get (Symtab.Class_scope.get_method_sig output ~name) in
      assert (sg.owner = "Output" && sg.formals = formals && sg.ret = ret))
    Ast.
      [
        ("print_int", [ Ty.Int ], Ty.Void);
        ("print_bool", [ Ty.Bool ], Ty.Void);
        ("print_string", [ Ty.String ], Ty.Void);
        ("println", [], Ty.Void);
      ];
  assert (
    List.map (fun (name, _, _) -> name) (Symtab.get_classes st)
    = [ "Input"; "Output"; "A"; "B"; "Empty" ]);
  (* Empty programs still expose the preamble, without a fabricated source class. *)
  let empty_program = resolve "" in
  assert (
    List.map (fun (name, _, _) -> name) (Symtab.get_classes empty_program)
    = [ "Input"; "Output" ]);
  (* Same arity in a different class selects a distinct constructor scope. *)
  let separate =
    resolve "class C () [ C(int x) { ; } ] {} class D () [ D(bool y) { ; } ] {}"
  in
  let d = get (Symtab.get_class separate ~name:"D") in
  let d_scope = get (Symtab.Class_scope.get_constructor_scope d ~arity:1) in
  assert (Symtab.Method_scope.get_binding d_scope ~var_name:"x" = None);
  assert (
    (get (Symtab.Method_scope.get_binding d_scope ~var_name:"y")).ty = Ty.Bool);
  (* Scope replacement must not duplicate or reorder declarations. *)
  let sg = get (Symtab.Class_scope.get_method_sig a ~name:"same") in
  let replaced =
    Symtab.Class_scope.add_method a ~name:"same" ~signature:sg
      ~scope:method_scope
  in
  assert (List.length (Symtab.Class_scope.get_methods replaced) = 1);
  (* Inheritance: own fields index after the inherited ones, name lookup
     walks the chain and names the declaring class, and a super(...)
     delegation targets the parent's constructor, implicit ones included. *)
  let hierarchy =
    resolve
      {|
class Base (int p; bool q;) {}
class Mid extends Base (String r;) [ Mid(String s) { super(0, true); r = s; } ] {
  int f() { return 0; }
}
class Leaf extends Mid (int t;) [ Leaf() { super("x"); t = p; } ] {}
|}
  in
  let leaf = get (Symtab.get_class hierarchy ~name:"Leaf") in
  assert (Symtab.Class_scope.get_parent leaf = Some "Mid");
  assert (Symtab.ancestors hierarchy ~name:"Leaf" = [ "Mid"; "Base" ]);
  assert (Symtab.ancestors hierarchy ~name:"Base" = []);
  assert (
    List.map
      (fun (name, (f : Symtab.Field.t)) -> (name, f.index))
      (Symtab.Class_scope.get_fields leaf)
    = [ ("t", 3) ]);
  let leaf_ctor =
    get (Symtab.Class_scope.get_constructor_scope leaf ~arity:0)
  in
  (match
     get
       (Symtab.lookup_instance hierarchy ~owner:"Leaf" ~scope:leaf_ctor
          ~name:"p")
   with
  | Field (owner, f) -> assert (owner = "Base" && f.index = 0)
  | _ -> assert false);
  assert (
    Symtab.Class_scope.get_delegation leaf ~arity:0
    = Some (Symtab.Delegation.Parent 1));
  let mid = get (Symtab.get_class hierarchy ~name:"Mid") in
  assert (
    Symtab.Class_scope.get_delegation mid ~arity:1
    = Some (Symtab.Delegation.Parent 2));
  assert (
    (get (Symtab.lookup_method hierarchy ~owner:"Leaf" ~name:"f")).owner = "Mid");
  assert (Symtab.lookup_method hierarchy ~owner:"Base" ~name:"f" = None);
  print_endline "test_resolve: all assertions passed"
