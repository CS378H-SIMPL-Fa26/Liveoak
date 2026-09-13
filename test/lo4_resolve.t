Resolution records the parent link, numbers a class's own fields after the
ones it inherits, and binds super(...) to the parent's constructor.

  $ cat > hierarchy.lo <<'LO'
  > class Base (int p; bool q;) {}
  > class Mid extends Base (String r;) [
  >     Mid(String s) { super(0, true); r = s; }
  > ] {
  >     int f() { return p; }
  > }
  > class Leaf extends Mid (int t;) [
  >     Leaf() { super("x"); t = p; }
  >     Leaf(int v) { this(); t = v; }
  > ] {}
  > class Main () { int main() { return 0; } }
  > LO
  $ liveoakc check -stop-after resolve -dump-after resolve hierarchy.lo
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
      (class Base
        (fields
          (field 0 p int)
          (field 1 q bool))
        (constructors
          (constructor Base 2
            (formals int bool)
            (scope)))
        (methods))
      (class Mid
        (extends Base)
        (fields
          (field 2 r String))
        (constructors
          (constructor Mid 1
            (formals String)
            (scope (formal 0 s String))
            (delegate Base 2)))
        (methods
          (method Mid f int
            (formals)
            (scope))))
      (class Leaf
        (extends Mid)
        (fields
          (field 3 t int))
        (constructors
          (constructor Leaf 0
            (formals)
            (scope)
            (delegate Mid 1))
          (constructor Leaf 1
            (formals int)
            (scope (formal 0 v int))
            (delegate Leaf 0)))
        (methods))
      (class Main
        (fields)
        (constructors
          (constructor Main 0
            (formals)
            (scope)))
        (methods
          (method Main main int
            (formals)
            (scope)))))
    (globals (in Input) (out Output) (err Output)))

Inherited fields resolve in method bodies like the class's own.

  $ printf 'class A (int x;) {}\nclass B extends A () [ B() { super(0); } ] { int f() { return x; } }\n' | liveoakc check -stop-after resolve -

  $ printf 'class A (int x;) {}\nclass B extends A () [ B() { super(0); } ] { int f() { return y; } }\n' | liveoakc check -stop-after resolve -
  <stdin>:2: error[E_UNKNOWN_VARIABLE]: variable 'y' is not declared
  [1]

A super(...) delegation must match a constructor of the parent, the implicit
one included; the parent's implicit constructor disappears once it declares
any constructor.

  $ printf 'class A (int x;) {}\nclass B extends A () [ B() { super(); } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:2: error[E_DELEGATION_ARITY_MISMATCH]: parent class 'A' of 'B' has no constructor of arity 0
  [1]

  $ printf 'class A (int x;) [ A() { x = 0; } ] {}\nclass B extends A () [ B() { super(1); } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:2: error[E_DELEGATION_ARITY_MISMATCH]: parent class 'A' of 'B' has no constructor of arity 1
  [1]

  $ printf 'class A (int x;) {}\nclass B extends A () [ B() { super(missing); } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:2: error[E_UNKNOWN_VARIABLE]: variable 'missing' is not declared
  [1]

Sibling delegation cycles are still caught with super(...) in the mix.

  $ printf 'class A () {}\nclass B extends A () [ B() { this(1); } B(int x) { this(); } B(int x, int y) { super(); } ] {}\n' | liveoakc check -stop-after resolve -
  <stdin>:2: error[E_DELEGATION_CYCLE]: constructor delegation cycle in class 'B': 0 -> 1 -> 0
  [1]
