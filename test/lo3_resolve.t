LO-3 resolution validates names and constructor targets without inferring expression types.

Unknown field type.

  $ printf 'class A (Missing x;) {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Unknown method return type.

  $ printf 'class A () { Missing f() { return null; } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Unknown method formal type.

  $ printf 'class A () { void f(Missing x) { ; } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Unknown constructor formal type.

  $ printf 'class A () [ A(Missing x) { ; } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Unknown nested method local type.

  $ printf 'class A () { void f() { if (true) { Missing x; ; } else { ; } } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Unknown constructor local type.

  $ printf 'class A () [ A() { Missing x; ; } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Unknown class in allocation.

  $ printf 'class A () { A f() { return new Missing(); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

Input is reserved.

  $ printf 'class Input () {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_CLASS_NAME]: class name 'Input' is reserved by the preamble
  [1]

Output is reserved.

  $ printf 'class Output () {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_CLASS_NAME]: class name 'Output' is reserved by the preamble
  [1]

Reserved field name.

  $ printf 'class A (int in;) {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_VARIABLE_NAME]: variable name 'in' is reserved by the preamble
  [1]

Reserved method formal.

  $ printf 'class A () { void f(int out) { ; } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_VARIABLE_NAME]: variable name 'out' is reserved by the preamble
  [1]

Reserved constructor formal.

  $ printf 'class A () [ A(int err) { ; } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_VARIABLE_NAME]: variable name 'err' is reserved by the preamble
  [1]

Reserved nested method local.

  $ printf 'class A () { void f() { while (true) { int in; ; } } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_VARIABLE_NAME]: variable name 'in' is reserved by the preamble
  [1]

Reserved constructor local.

  $ printf 'class A () [ A() { int out; ; } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_RESERVED_VARIABLE_NAME]: variable name 'out' is reserved by the preamble
  [1]

Unknown read.

  $ printf 'class A () { int f() { return missing; } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Unknown assignment target.

  $ printf 'class A () [ A() { missing = 0; } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Unknown receiver.

  $ printf 'class A () { void f() { missing.run(); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Unknown argument in a receiver call.

  $ printf 'class A () { void f() { this.run(missing); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Unknown allocation argument.

  $ printf 'class A (int x;) { A f() { return new A(missing); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Unknown delegation argument.

  $ printf 'class A () [ A() { this(missing); } A(int x) { ; } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Unknown names in unreachable statements.

  $ printf 'class A () { int f() { return 0; missing = 1; } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Class names are not variable receivers.

  $ printf 'class A () { void f() { A.run(); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'A' is not declared
  [1]

Implicit constructor arity.

  $ printf 'class A (int x, y;) { A f() { return new A(); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_ARITY_MISMATCH]: class 'A' has no constructor of arity 0
  [1]

Explicit constructors suppress the implicit signature.

  $ printf 'class A (int x;) [ A() { ; } ] { A f() { return new A(1); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_ARITY_MISMATCH]: class 'A' has no constructor of arity 1
  [1]

Input cannot be allocated by user code.

  $ printf 'class A () { Input f() { return new Input(); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_NAME_RESOLUTION_OTHER]: preamble class 'Input' cannot be instantiated
  [1]

Output cannot be allocated by user code.

  $ printf 'class A () { Output f() { return new Output(); } }\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_NAME_RESOLUTION_OTHER]: preamble class 'Output' cannot be instantiated
  [1]

Missing delegation target.

  $ printf 'class A () [ A() { this(1); } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_DELEGATION_ARITY_MISMATCH]: class 'A' has no delegation target of arity 1
  [1]

Self delegation.

  $ printf 'class A () [ A() { this(); } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:1: error[E_DELEGATION_CYCLE]: constructor delegation cycle in class 'A': 0 -> 0
  [1]

Indirect delegation cycle.

  $ printf 'class A () [\nA() { this(1); }\nA(int x) { this(1, 2); }\nA(int x, int y) { this(); }\n] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:4: error[E_DELEGATION_CYCLE]: constructor delegation cycle in class 'A': 0 -> 1 -> 2 -> 0
  [1]

Forward and mutually recursive class types.

  $ printf 'class A (B b;) { B f(B x) { B local; return new B(this); } } class B (A a;) {}\n' | liveoakc check -stop-after resolve -

Main is permitted; entry shape is checked later.

  $ printf 'class Main (int x;) {}\n' | liveoakc check -stop-after resolve -

Method and constructor scopes are independent across classes.

  $ printf 'class A (int x;) [ A(int x) { ; } A() { int x; ; } ] { int same(int x) { return x; } } class B () { bool same(bool x) { return x; } }\n' | liveoakc check -stop-after resolve -

Preamble names and class types resolve.

  $ printf 'class A (Input source; Output sink;) { Input f(Output destination) { destination.print_int(1); out.println(); err.println(); return in; } }\n' | liveoakc check -stop-after resolve -

Nested locals are hoisted in methods and constructors.

  $ printf 'class A () [ A() { x = 1; if (true) { int x; ; } else { ; } } ] { int f() { x = 1; while (false) { int x; ; } return x; } }\n' | liveoakc check -stop-after resolve -

Forward delegation and multiple chains sharing a target.

  $ printf 'class A () [ A() { this(1, 2); } A(int x) { this(x, x); } A(int x, int y) { ; } ] {}\n' | liveoakc check -stop-after resolve -

Allocation sees later explicit signatures.

  $ printf 'class A () { B f() { return new B(1); } } class B () [ B(int x) { ; } ] {}\n' | liveoakc check -stop-after resolve -

Allocation sees later field-derived signatures.

  $ printf 'class A () { B f() { return new B(1, true); } } class B (int x; bool y;) {}\n' | liveoakc check -stop-after resolve -

Delegation arguments use the flat constructor scope.

  $ printf 'class A () [ A() { this(x); int x; } A(int x) { ; } ] {}\n' | liveoakc check -stop-after resolve -

Argument types and receiver methods are deferred.

  $ printf 'class A () [ A() { this(true); } A(int x) { ; } ] { A f() { this.unknown(); (1).unknown(); (null).unknown(); return new A(false); } }\n' | liveoakc check -stop-after resolve -

Nested receiver expressions are traversed without method lookup.

  $ printf 'class A () { void f() { (this.make()).unknown(in.read_int()); } }\n' | liveoakc check -stop-after resolve -

Conditional and unary expressions resolve names without checking types.

  $ printf 'class A (int x;) { A f() { return ((true & false) ? new A((~x)) : null); } }\n' | liveoakc check -stop-after resolve -

Class and scope dump order is stable.

  $ printf 'class A (int x, y;) [ A() { this(1); } A(int x) { int y; ; } ] { int f(int x) { int y; return x; } }\n' | liveoakc check -stop-after resolve -dump-after resolve -
  === after resolve ===
  (symtab
    (classes
      (class Input
        (fields)
        (constructors)
        (methods
          (method Input read_int int
            (formals)
            (scope))
          (method Input read_bool bool
            (formals)
            (scope))
          (method Input read_string String
            (formals)
            (scope))
          (method Input eof bool
            (formals)
            (scope))))
      (class Output
        (fields)
        (constructors)
        (methods
          (method Output print_int void
            (formals int)
            (scope))
          (method Output print_bool void
            (formals bool)
            (scope))
          (method Output print_string void
            (formals String)
            (scope))
          (method Output println void
            (formals)
            (scope))))
      (class A
        (fields
          (field 0 x int)
          (field 1 y int))
        (constructors
          (constructor A 0
            (formals)
            (scope)
            (delegate A 1))
          (constructor A 1
            (formals int)
            (scope (formal 0 x int) (local 1 y int))))
        (methods
          (method A f int
            (formals int)
            (scope (formal 0 x int) (local 1 y int))))))
    (globals (in Input) (out Output) (err Output)))

Resolution does not synthesize source constructor bodies.

  $ printf 'class A (int x;) {}\n' | liveoakc check -stop-after resolve -dump-after parse -dump-after wellformed -
  === after parse ===
  (program
    (class A
      (fields
        (decl int x))
      (constructors)
      (methods)))
  === after wellformed ===
  (program
    (class A
      (fields
        (decl int x))
      (constructors)
      (methods)))

A failing resolution pass dumps its source AST.

  $ printf 'class A () { int f() { return missing; } }\n' | liveoakc check -stop-after resolve -dump-on-error -
  === input of failed pass resolve ===
  (program
    (class A
      (fields)
      (constructors)
      (methods
        (method int f (formals)
          (block
            (return (var missing)))))))
  <stdin>:1: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]


The pre-bound names may be read and passed but never assigned.

  $ printf 'class Main () { int main() { out = err; return 0; } }\n' | liveoakc check -
  <stdin>:1: error[E_NAME_RESOLUTION_OTHER]: pre-bound name 'out' cannot be assigned
  [1]
  $ printf 'class Main () { int main() { in = null; return 0; } }\n' | liveoakc check -
  <stdin>:1: error[E_NAME_RESOLUTION_OTHER]: pre-bound name 'in' cannot be assigned
  [1]
  $ printf 'class Main () { int main() { err = out; return 0; } }\n' | liveoakc check -
  <stdin>:1: error[E_NAME_RESOLUTION_OTHER]: pre-bound name 'err' cannot be assigned
  [1]
