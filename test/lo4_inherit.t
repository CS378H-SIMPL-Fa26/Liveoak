The inheritance check reads declarations only: it runs before name resolution
and expression typing, and returns its input unchanged.

  $ cat > hierarchy.lo <<'LO'
  > class Animal (String name; int age;) [ Animal(String n, int a) { name = n; age = a; } ] {
  >     String describe() { return name; }
  >     int years() { return age; }
  > }
  > class Dog extends Animal (String breed;) [
  >     Dog(String n, int a, String b) { super(n, a); breed = b; }
  >     Dog(String n) { this(n, 1, "mutt"); }
  > ] {
  >     String describe() { return ((super.describe() + " the ") + breed); }
  >     int dogYears() { return (super.years() * 7); }
  > }
  > class Puppy extends Dog () [ Puppy(String n) { super(n); } ] {
  >     int dogYears() { return super.dogYears(); }
  > }
  > class Main () { int main() { return 0; } }
  > LO
  $ liveoakc check -stop-after inherit hierarchy.lo

The parent must be a declared, user-defined class other than Main.

  $ printf 'class Dog extends Animal () [ Dog() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Dog' extends undeclared class 'Animal'
  [1]

  $ printf 'class Main extends Base () { int main() { return 0; } }\nclass Base () {}\n' | liveoakc check -stop-after inherit -
  <stdin>:1: error[E_MAIN_CLASS_EXTENDS]: the entry-point class 'Main' cannot extend 'Base'
  [1]

  $ printf 'class Main () { int main() { return 0; } }\nclass Sub extends Main () [ Sub() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:2: error[E_ENTRY_POINT_OTHER]: class 'Sub' cannot extend the entry-point class 'Main'
  [1]

  $ printf 'class Printer extends Output () [ Printer() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:1: error[E_INHERITANCE_CHECK_OTHER]: class 'Printer' cannot extend the preamble class 'Output'
  [1]

Inheritance cycles are reported at the cycle's first class in source order.

  $ printf 'class A extends A () [ A() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:1: error[E_INHERITANCE_CYCLE]: inheritance cycle: A -> A
  [1]

  $ printf 'class Root () {}\nclass A extends B () [ A() { super(); } ] {}\nclass B extends C () [ B() { super(); } ] {}\nclass C extends B () [ C() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:3: error[E_INHERITANCE_CYCLE]: inheritance cycle: B -> C -> B
  [1]

Fields may not be shadowed anywhere below their declaration.

  $ printf 'class A (int x;) {}\nclass B extends A () [ B() { super(0); } ] {}\nclass C extends B (int y, x;) [ C() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:3: error[E_FIELD_SHADOWING]: field 'x' of class 'C' shadows the field declared by class 'A'
  [1]

Overrides are invariant in parameter types and return type.

  $ printf 'class A () { int f(int x) { return x; } }\nclass B extends A () [ B() { super(); } ] { int f(bool x) { return 0; } }\n' | liveoakc check -stop-after inherit -
  <stdin>:2: error[E_OVERRIDE_SIGNATURE_MISMATCH]: method 'B.f' overrides 'A.f' with a different signature
  [1]

  $ printf 'class A () { int f() { return 0; } }\nclass B extends A () [ B() { super(); } ] {}\nclass C extends B () [ C() { super(); } ] { bool f() { return true; } }\n' | liveoakc check -stop-after inherit -
  <stdin>:3: error[E_OVERRIDE_SIGNATURE_MISMATCH]: method 'C.f' overrides 'A.f' with a different signature
  [1]

Same-name methods in unrelated classes are independent.

  $ printf 'class A () { int f() { return 0; } }\nclass B () { bool f() { return true; } }\n' | liveoakc check -stop-after inherit -

An inheriting class has no implicit constructor.

  $ printf 'class A () {}\nclass B extends A (int x;) {}\n' | liveoakc check -stop-after inherit -
  <stdin>:2: error[E_MISSING_CONSTRUCTOR_IN_INHERITING_CLASS]: class 'B' extends 'A' but declares no constructor section
  [1]

Every constructor of an inheriting class begins with a `this(...)` or
`super(...)` delegation.

  $ printf 'class A () [ A() { ; } ] {}\nclass B extends A () [ B() { ; } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:2: error[E_INHERITANCE_CHECK_OTHER]: constructor 'B' of inheriting class 'B' must begin with super(...) or this(...)
  [1]

Every super form needs a parent, and super.m(...) an ancestor declaring m.

  $ printf 'class A () [ A() { super(); } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:1: error[E_SUPER_IN_ROOT_CLASS]: constructor 'A' delegates to super(...) but class 'A' has no parent
  [1]

  $ printf 'class A () { int f() { return super.f(); } }\n' | liveoakc check -stop-after inherit -
  <stdin>:1: error[E_SUPER_METHOD_IN_ROOT_CLASS]: super.f(...) in class 'A', which has no parent
  [1]

  $ printf 'class A () { int f() { return 0; } }\nclass B extends A () [ B() { super(); } ] { int f() { return super.g(); } }\n' | liveoakc check -stop-after inherit -
  <stdin>:2: error[E_SUPER_METHOD_UNRESOLVED]: super.g(...) in class 'B': no ancestor declares method 'g'
  [1]

  $ printf 'class A () { int f() { return 0; } }\nclass B extends A () [ B() { super(); if (true) { super.g(); } else { ; } } ] {}\n' | liveoakc check -stop-after inherit -
  <stdin>:2: error[E_SUPER_METHOD_UNRESOLVED]: super.g(...) in class 'B': no ancestor declares method 'g'
  [1]

The check does not resolve names or types, so a super call to an inherited
but not overridden method, and to a method of the class itself, both pass.

  $ printf 'class A () { int f() { return 0; } }\nclass B extends A () [ B() { super(); } ] {}\nclass C extends B () [ C() { super(); } ] { int f() { return super.f(); } }\n' | liveoakc check -stop-after inherit -
