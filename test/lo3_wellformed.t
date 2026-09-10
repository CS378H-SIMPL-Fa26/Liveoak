LO-3 well-formedness checks run independently of resolution and typing.

Duplicate classes.

  $ printf 'class A () {}\nclass A () {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:2: error[E_DUPLICATE_CLASS_NAME]: class 'A' is already declared (line 1)
  [1]

Duplicate fields within one declaration.

  $ printf 'class A (int x, x;) {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_DUPLICATE_FIELD]: field 'x' is already declared (line 1)
  [1]

Duplicate fields across declarations.

  $ printf 'class A (int x;\nbool x;) {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:2: error[E_DUPLICATE_FIELD]: field 'x' is already declared (line 1)
  [1]

Duplicate methods regardless of signature.

  $ printf 'class A () { int f() { return 0; }\nbool f(int x) { return true; } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:2: error[E_DUPLICATE_METHOD]: method 'f' is already declared (line 1)
  [1]

Duplicate constructor arities regardless of types.

  $ printf 'class A () [ A(int x) { ; }\nA(bool x) { ; } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:2: error[E_DUPLICATE_CONSTRUCTOR_ARITY]: constructor 'A' of arity 1 is already declared (line 1)
  [1]

Void field.

  $ printf 'class A (void x;) {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_FIELD_TYPED_VOID]: fields cannot have type void
  [1]

Void method formal.

  $ printf 'class A () { void f(void x) { ; } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_FORMAL_TYPED_VOID]: formal parameter 'x' cannot have type void
  [1]

Void constructor formal.

  $ printf 'class A () [ A(void x) { ; } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_FORMAL_TYPED_VOID]: formal parameter 'x' cannot have type void
  [1]

Nested void local in a method.

  $ printf 'class A () { void f() { if (true) { void x; ; } else { ; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: local variables cannot have type void
  [1]

Nested void local in a constructor.

  $ printf 'class A () [ A() { while (true) { void x; ; } } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: local variables cannot have type void
  [1]

Duplicate method formals.

  $ printf 'class A () { void f(int x, int x) { ; } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: formal parameter 'x' is already declared (line 1)
  [1]

Duplicate constructor formals.

  $ printf 'class A () [ A(int x, int x) { ; } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: formal parameter 'x' is already declared (line 1)
  [1]

Method local shadows formal in a nested block.

  $ printf 'class A () { void f(int x) { if (true) { int x; ; } else { ; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_LOCAL_SHADOWS_FORMAL]: variable 'x' redeclares a formal parameter (line 1)
  [1]

Constructor local shadows formal in a nested block.

  $ printf 'class A () [ A(int x) { while (true) { int x; ; } } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_LOCAL_SHADOWS_FORMAL]: variable 'x' redeclares a formal parameter (line 1)
  [1]

Method locals share scope across branches.

  $ printf 'class A () { void f() { if (true) { int x; ; } else { int x; ; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 1)
  [1]

Constructor locals share scope across branches.

  $ printf 'class A () [ A() { if (true) { int x; ; } else { int x; ; } } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 1)
  [1]

Constructor top-level and nested locals share scope.

  $ printf 'class A () [ A() { int x; while (true) { int x; ; } } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_DUPLICATE_LOCAL]: variable 'x' is already declared in this scope (line 1)
  [1]

Break outside a loop in a method.

  $ printf 'class A () { void f() { if (true) { break; } else { ; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

Break after a loop in a constructor.

  $ printf 'class A () [ A() { while (true) { break; } break; } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_BREAK_OUTSIDE_LOOP]: 'break' has no enclosing 'while' loop
  [1]

Non-void method missing return.

  $ printf 'class A () { int f() { ; } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_MISSING]: method 'f' can reach the end of its body without returning
  [1]

Only one branch returns.

  $ printf 'class A () { int f() { if (true) { return 0; } else { ; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_MISSING]: method 'f' can reach the end of its body without returning
  [1]

A loop alone does not guarantee a return.

  $ printf 'class A () { int f() { while (true) { return 0; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_MISSING]: method 'f' can reach the end of its body without returning
  [1]

Nested return in a void method.

  $ printf 'class A () { void f() { if (true) { return 0; } else { ; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_IN_VOID_METHOD]: return is not allowed in a void method
  [1]

Unreachable return in a void method.

  $ printf 'class A () { void f() { while (true) { break; return 0; } } }\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_IN_VOID_METHOD]: return is not allowed in a void method
  [1]

Nested return in a constructor.

  $ printf 'class A () [ A() { if (true) { return 0; } else { ; } } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_IN_CONSTRUCTOR]: return is not allowed in a constructor
  [1]

Unreachable return in a constructor.

  $ printf 'class A () [ A() { while (true) { break; return 0; } } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_RETURN_IN_CONSTRUCTOR]: return is not allowed in a constructor
  [1]

Empty explicit constructor.

  $ printf 'class A () [ A() {} ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: constructor 'A' must contain a delegation or statement
  [1]

Declarations alone do not make a constructor nonempty.

  $ printf 'class A () [ A() { int x; } ] {}\n' | liveoakc check -stop-after wellformed -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: constructor 'A' must contain a delegation or statement
  [1]

Empty classes and omitted constructors.

  $ printf 'class A () {}\n' | liveoakc check -stop-after wellformed -

Field shadowing and independent class/body namespaces.

  $ printf 'class A (int x;) [ A(int x) { ; } A() { int x; ; } ] { int f(int x) { return x; } void g() { int x; ; } } class B (int x;) { int f() { return 0; } }\n' | liveoakc check -stop-after wellformed -

Delegation-only and skip-only constructors.

  $ printf 'class A () [ A() { this(0); } A(int x) { ; } ] {}\n' | liveoakc check -stop-after wellformed -

Valid nested breaks in methods and constructors.

  $ printf 'class A () [ A() { while (true) { if (true) { break; } else { ; } } } ] { void f() { while (true) { if (true) { break; } else { ; } } } }\n' | liveoakc check -stop-after wellformed -

Both branches return; return after a loop.

  $ printf 'class A () { int f() { if (true) { return 0; } else { return 1; } } int g() { while (true) { break; } return 0; } }\n' | liveoakc check -stop-after wellformed -

Nested locals remain visible after their blocks.

  $ printf 'class A () [ A() { if (true) { int x; ; } else { ; } x = 1; } ] { int f() { if (true) { int x; ; } else { ; } return x; } }\n' | liveoakc check -stop-after wellformed -

Names, reserved names, expressions, and delegation graphs belong to later passes.

  $ printf 'class Input (Missing out;) [ Input() { this(); } ] { Missing f() { unknown.m(); return null; } void g() { out = 3; } }\n' | liveoakc check -stop-after wellformed -

Successful pass leaves the AST unchanged.

  $ printf 'class A () {}\n' | liveoakc check -stop-after wellformed -dump-after wellformed -
  === after wellformed ===
  (program
    (class A
      (fields)
      (constructors)
      (methods)))

Failure dumps its source AST.

  $ printf 'class A () [ A() {} ] {}\n' | liveoakc check -stop-after wellformed -dump-on-error -
  === input of failed pass wellformed ===
  (program
    (class A
      (fields)
      (constructors
        (constructor A
          (formals)
          (body)))
      (methods)))
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: constructor 'A' must contain a delegation or statement
  [1]
