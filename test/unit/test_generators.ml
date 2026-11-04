open Liveoak_support
open Liveoak_frontend
open Liveoak_sema
open Liveoak_ir

let checked source =
  let apply pass = Pass.apply Pass.default_ctx pass in
  Lexer.of_string ~level:Level.Lo5 source
  |> apply Parser.pass |> apply Wellformed.pass |> apply Inherit.pass
  |> apply Resolve.pass |> apply Typecheck.pass |> apply Entrypoint.pass
  |> apply Desugar.pass |> apply Layout.pass

(* The optional export lets the WASM integration suite exercise these exact
   programs and expected statuses, without maintaining a second copy. *)
let export_case name expected source =
  match Sys.getenv_opt "LO_GENERATOR_CASES_DIR" with
  | None -> ()
  | Some dir ->
      let filename = Digest.to_hex (Digest.string name) ^ ".lo" in
      let out = open_out (Filename.concat dir filename) in
      output_string out source;
      close_out out;
      let manifest =
        open_out_gen
          [ Open_wronly; Open_creat; Open_append; Open_text ]
          0o644
          (Filename.concat dir "cases.tsv")
      in
      Printf.fprintf manifest "%s\t%d\t%s\n" filename expected name;
      close_out manifest

let run name expected source =
  export_case name expected source;
  let _, layout =
    try checked source
    with Diag.Error error ->
      failwith (Format.asprintf "%s: %a" name (Diag.pp ~file:"test") error)
  in
  match Liveoak_interp.Interpreter.run layout with
  | Ok result when result = Int32.of_int expected -> ()
  | Ok result ->
      failwith (Printf.sprintf "%s: expected %d, got %ld" name expected result)
  | Error error ->
      failwith
        (Printf.sprintf "%s: abort %d: %s" name error.exit_code error.message)

let abort name code source =
  export_case name code source;
  let _, layout =
    try checked source
    with Diag.Error error ->
      failwith (Format.asprintf "%s: %a" name (Diag.pp ~file:"test") error)
  in
  match Liveoak_interp.Interpreter.run layout with
  | Error error when error.exit_code = code -> ()
  | Error error ->
      failwith
        (Printf.sprintf "%s: expected abort %d, got %d" name code
           error.exit_code)
  | Ok value ->
      failwith (Printf.sprintf "%s: expected abort, got %ld" name value)

let reject code source =
  match checked source with
  | _ -> failwith ("accepted invalid program: " ^ source)
  | exception Diag.Error error when Diag.code error = code -> ()
  | exception Diag.Error error ->
      failwith (Format.asprintf "%s\n%a" source (Diag.pp ~file:"test") error)

let main methods body =
  "class Main () { " ^ methods ^ " int main() { " ^ body ^ " } }"

let () =
  run "independent frames and aliases" 42
    (main "gen int count(int i) { while (true) { yield i; i = (i + 1); } }"
       {| gen int a, b, alias; int x;
       a = this.count(1); b = this.count(10); alias = a;
       if ((a = b)) { return 1; } else { ; }
       if ((!(a = alias))) { return 2; } else { ; }
       if ((a = null)) { return 3; } else { ; }
       x = a.next(); if ((!(x = 1))) { return 4; } else { ; }
       x = b.next(); if ((!(x = 10))) { return 5; } else { ; }
       x = alias.next(); if ((!(x = 2))) { return 6; } else { ; }
       x = b.next(); if ((!(x = 11))) { return 7; } else { ; }
       return 42; |});
  run "lazy body, eager actuals, live field reads" 42
    {|
    class Main (int log;) [ Main() { ; } ] {
      int arg(int n) { log = ((log * 10) + n); return n; }
      gen int values(int a, int b) {
        log = ((log * 10) + 3); yield ((a * 10) + b); yield log;
      }
      int main() {
        gen int g; int x;
        g = this.values(this.arg(1), this.arg(2));
        if ((!(log = 12))) { return 1; } else { ; }
        if (g.done()) { return 2; } else { ; }
        if ((!(log = 12))) { return 3; } else { ; }
        x = g.next();
        if ((!((x = 12) & (log = 123)))) { return 4; } else { ; }
        log = 42; x = g.next();
        if (g.done()) { return 5; } else { ; }
        return x;
      }
    } |};
  run "nested loops, branch suspension and break" 12
    (main
       {| gen int values() {
         int i, j;
         while ((i < 3)) {
           j = 0;
           while (true) {
             if ((j = 2)) { break; } else { yield (i + j); }
             j = (j + 1);
           }
           i = (i + 1); yield 1;
         }
       } |}
       {| gen int g; int x, sum; g = this.values(); x = g.next();
       while ((!g.done())) { sum = (sum + x); x = g.next(); }
       if ((!(x = 0))) { return 99; } else { ; }
       return sum; |});
  run "receive field, default send, ignored send" 42
    {|
    class Main (int received;) [ Main() { ; } ] {
      gen (int) int values() { received = yield 1; yield received; received = yield 3; yield received; }
      int main() {
        gen (int) int g; int x; g = this.values();
        x = g.next(); if ((!(received = 0))) { return 1; } else { ; }
        x = g.send(42); if ((!(x = 42))) { return 2; } else { ; }
        x = g.send(99); if ((!(x = 3))) { return 3; } else { ; }
        x = g.next(); if ((!(received = 0))) { return 4; } else { ; }
        x = g.send(123); if ((!g.done())) { return 5; } else { ; }
        if ((!(x = 0))) { return 6; } else { ; }
        return 42;
      }
    } |};
  run "completion and input defaults" 42
    (main
       {| gen bool bools() { yield true; }
       gen String strings() { yield "x"; }
       gen Main objects() { yield this; }
       gen gen int generators() { yield this.empty(); }
       gen int empty() { ; }
       gen (bool) bool bool_input() { bool b; b = yield true; yield b; }
       gen (String) String string_input() { String s; s = yield "x"; yield s; }
       gen (Main) Main object_input() { Main o; o = yield this; yield o; }
       gen (gen int) gen int gen_input() { gen int g; g = yield this.empty(); yield g; } |}
       {| gen bool b; gen String s; gen Main o; gen gen int g; gen int inner;
       gen (bool) bool bi; gen (String) String si; gen (Main) Main oi;
       gen (gen int) gen int gi; bool bv; String sv; Main ov;
       b = this.bools(); bv = b.next(); bv = b.next();
       if ((bv | (!b.done()))) { return 1; } else { ; }
       s = this.strings(); sv = s.next(); sv = s.next();
       if ((!((sv = "") & s.done()))) { return 2; } else { ; }
       o = this.objects(); ov = o.next(); ov = o.next();
       if ((!((ov = null) & o.done()))) { return 3; } else { ; }
       g = this.generators(); inner = g.next(); inner = g.next();
       if ((!((inner = null) & g.done()))) { return 4; } else { ; }
       inner = this.empty(); if (inner.done()) { return 5; } else { ; }
       if ((!(inner.next() = 0))) { return 6; } else { ; }
       if ((!inner.done())) { return 7; } else { ; }
       bi = this.bool_input(); bv = bi.next(); bv = bi.next();
       si = this.string_input(); sv = si.next(); sv = si.next();
       oi = this.object_input(); ov = oi.next(); ov = oi.next();
       gi = this.gen_input(); inner = gi.next(); inner = gi.next();
       if ((bv | (!(sv = "")))) { return 8; } else { ; }
       if (((!(ov = null)) | (!(inner = null)))) { return 9; } else { ; }
       return 42; |});
  run "retained object and string over 10000 yields" 1
    {|
    class Box (String text;) { String get() { return text; } }
    class Main () {
      gen String grow() {
        Box keep; String s; int i; keep = new Box("a");
        while ((i < 10000)) { s = (s + keep.get()); yield s; i = (i + 1); }
      }
      int main() {
        gen String g; String s, last; g = this.grow(); s = g.next();
        while ((!g.done())) { last = s; s = g.next(); }
        if ((last = ("a" * 10000))) { return 1; } else { return 0; }
      }
    } |};
  run "long resumption sequence" 100000
    (main "gen int count() { int n; while (true) { yield n; n = (n + 1); } }"
       {| gen int g; int i, x; g = this.count();
       while ((i < 100001)) { x = g.next(); i = (i + 1); }
       return x; |});
  run "running done query" 42
    {|
    class Main (gen int g;) [ Main() { ; } ] {
      gen int body() { if (g.done()) { yield 1; } else { yield 42; } }
      int main() { g = this.body(); return g.next(); }
    } |};
  List.iter
    (fun operation ->
      abort ("null " ^ operation) 102
        (main ""
           ("gen (int) int g; if ("
           ^ (if operation = "done()" then "g.done()"
              else "(g." ^ operation ^ " = 0)")
           ^ ") { return 0; } else { return 1; }")))
    [ "next()"; "send(1)"; "done()" ];
  abort "fresh send" 105
    (main "gen (int) int f() { yield 1; }"
       "gen (int) int g; g = this.f(); return g.send(1);");
  List.iter
    (fun operation ->
      abort ("exhausted " ^ operation) 103
        (main "gen (int) int f() { ; }"
           ("gen (int) int g; int x; g = this.f(); x = g.next(); return g."
          ^ operation ^ ";")))
    [ "next()"; "send(1)" ];
  List.iter
    (fun operation ->
      abort ("reentry " ^ operation) 104
        ("class Main (gen (int) int g;) [Main() { ; }] { gen (int) int f() { \
          int x; x = g." ^ operation
       ^ "; yield x; } int main() { g = this.f(); return g.next(); } }"))
    [ "next()"; "send(1)" ];
  (* Dynamic dispatch and variance retain the original generator frame/type. *)
  run "variance, joins, nested outputs and super dispatch" 42
    {|
    class Animal () [ Animal() { ; } ] { int legs() { return 4; } }
    class Dog extends Animal () [ Dog() { super(); } ] { }
    class Cat extends Animal () [ Cat() { super(); } ] { }
    class Parent () [ Parent() { ; } ] { gen int items() { yield 40; } }
    class Child extends Parent () [ Child() { super(); } ] {
      gen int items() { gen int g; g = super.items(); yield (g.next() + 2); }
    }
    class Main () {
      gen Dog dogs() { yield new Dog(); }
      gen Cat cats() { yield new Cat(); }
      gen gen Dog nested() { yield this.dogs(); }
      gen (Animal) int accept() { Animal a; int n; while (true) { a = yield n; n = (n + a.legs()); } }
      int main() {
        gen Animal animals; gen gen Animal nested; gen (Dog) int input;
        Animal a; int x; Parent p;
        animals = (false ? this.dogs() : this.cats()); a = animals.next();
        if ((!(a.legs() = 4))) { return 1; } else { ; }
        nested = this.nested(); animals = nested.next(); a = animals.next();
        input = this.accept(); x = input.next(); x = input.send(new Dog()); x = input.send(new Dog());
        if ((!(x = 8))) { return 2; } else { ; }
        p = new Child(); return (p.items()).next();
      }
    } |};
  run "send actuals run before state validation" 42
    {|
    class Main (gen (int) int g;) [Main() { ; }] {
      gen (int) int body() {int n; n = yield 0; yield n;}
      int start() {int x; x = g.next(); return 42;}
      int main() {g = this.body(); return g.send(this.start());}
    } |};
  run "input meet and output join" 42
    {|
    class Animal () [Animal() {;}] {int value() {return 42;}}
    class Dog extends Animal () [Dog() {super();}] { }
    class Cat extends Animal () [Cat() {super();}] { }
    class Main () {
      gen (Animal) Dog dogs() {yield new Dog();}
      gen (Dog) Cat cats() {yield new Cat();}
      int main() {gen (Dog) Animal g; Animal a;
        g = (false ? this.dogs() : this.cats()); a = g.next(); return a.value();}
    } |};
  let rejects =
    [
      (Error_code.E_GEN_OF_VOID, main "gen void f() { ; }" "return 0;");
      (E_GEN_OF_VOID, main "gen (void) int f() { ; }" "return 0;");
      (E_GEN_OF_VOID, main "" "gen gen void x; return 0;");
      (E_YIELD_OUTSIDE_GENERATOR, main "" "yield 1; return 0;");
      ( E_YIELD_OUTSIDE_GENERATOR,
        "class Main () [Main() {yield 1;}] {int main() {return 0;}}" );
      (E_YIELD_TYPE_MISMATCH, main "gen int f() {yield \"s\";}" "return 0;");
      ( E_RECEIVE_WITHOUT_INPUT,
        main "gen int f() {int x; x = yield 1;}" "return 0;" );
      ( E_RETURN_IN_GENERATOR,
        main "gen int f() {if (true) {return 1;} else {yield 1;}}" "return 0;"
      );
      ( E_ASSIGN_TYPE_MISMATCH,
        main "gen (String) int f() {int x; x = yield 1;}" "return 0;" );
      ( E_ACTUAL_TYPE_MISMATCH,
        main "gen (int) int f() {yield 1;}"
          "gen (int) int g; g = this.f(); return g.send(true);" );
      ( E_UNKNOWN_METHOD,
        main "gen int f() {yield 1;}"
          "gen int g; g = this.f(); return g.send(1);" );
      ( E_UNKNOWN_METHOD,
        main "gen int f() {yield 1;}"
          "gen int g; g = this.f(); return g.other();" );
      ( E_ARITY_MISMATCH,
        main "gen int f() {yield 1;}"
          "gen int g; g = this.f(); return g.next(1);" );
      ( E_NONVOID_CALL_AS_STATEMENT,
        main "gen int f() {yield 1;}" "this.f(); return 0;" );
      ( E_NONVOID_CALL_AS_STATEMENT,
        main "gen int f() {yield 1;}"
          "gen int g; g = this.f(); g.next(); return 0;" );
      ( E_NONVOID_CALL_AS_STATEMENT,
        main "gen (int) int f() {yield 1;}"
          "gen (int) int g; g = this.f(); g.send(1); return 0;" );
      ( E_CAST_TARGET_NOT_CLASS,
        main "" "Main m; m = ((gen int) this); return 0;" );
      ( E_CAST_SOURCE_NOT_CLASS,
        main "" "gen int g; Main m; m = ((Main) g); return 0;" );
      ( E_INSTANCEOF_SOURCE_NOT_CLASS,
        main ""
          "gen int g; if ((g instanceof Main)) {return 1;} else {return 0;}" );
      ( E_CONDITIONAL_TYPE_MISMATCH,
        main "gen int a() {;} gen (int) int b() {;}"
          "gen int g; g = (true ? this.a() : this.b()); return 0;" );
    ]
  in
  let hierarchy =
    "class Animal () [Animal() {;}] {} class Dog extends Animal () [Dog() \
     {super();}] {} class Cat extends Animal () [Cat() {super();}] {} "
  in
  List.iter
    (fun (code, program) -> reject code (hierarchy ^ program))
    [
      ( Error_code.E_ASSIGN_TYPE_MISMATCH,
        main "gen Animal f() {yield new Animal();}"
          "gen Dog g; g = this.f(); return 0;" );
      ( E_ASSIGN_TYPE_MISMATCH,
        main "gen (Dog) int f() {yield 1;}"
          "gen (Animal) int g; g = this.f(); return 0;" );
      ( E_CONDITIONAL_TYPE_MISMATCH,
        main "gen (Dog) int a() {;} gen (Cat) int b() {;}"
          "gen (Dog) int g; g = (true ? this.a() : this.b()); return 0;" );
      ( E_BINOP_TYPE_MISMATCH,
        main "gen Dog a() {;} gen Cat b() {;}"
          "if ((this.a() = this.b())) {return 1;} else {return 0;}" );
      ( E_OVERRIDE_SIGNATURE_MISMATCH,
        "class Base () [Base() {;}] {gen Animal f() {;}} class Derived extends \
         Base () [Derived() {super();}] {gen Dog f() {;}} "
        ^ main "" "return 0;" );
    ];
  List.iter (fun (code, source) -> reject code source) rejects;
  print_endline "test_generators: all assertions passed"

(* ABI guarantees that execution alone cannot prove: factory allocation count,
   allocation-free suspension, and tracing of captured references. *)
let () =
  let module W = Liveoak_backend.Wasm in
  let program =
    checked
      (main
         "gen (String) String values(String initial) { String s; s = yield \
          initial; yield s; }"
         "return 0;")
  in
  let assembly = W.Emit.program program in
  let find symbol =
    List.find
      (fun (f : W.Assembly.Func.t) -> f.symbol = symbol)
      assembly.functions
  in
  let allocations f =
    List.length (List.filter (( = ) "call lo_alloc") f.W.Assembly.Func.body)
  in
  assert (allocations (find "lo.user.Main.values") = 1);
  assert (allocations (find "lo.user.__gen.Main.values.resume") = 0);
  let pointers =
    List.find
      (fun (d : W.Assembly.Data.t) -> d.symbol = "lo.ptrs.__gen.Main.values")
      assembly.data
  in
  assert (pointers.contents = [ W.Assembly.Data.Int32 20; Int32 24; Int32 28 ])
