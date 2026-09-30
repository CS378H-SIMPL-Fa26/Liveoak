Class types are assignment-compatible upward: a value flows into any location
typed as one of its ancestors, whether by assignment, argument, or return.

  $ cat > zoo.lo <<'LO'
  > class Animal (int legs;) [ Animal(int l) { legs = l; } ] {
  >     int legs() { return legs; }
  > }
  > class Dog extends Animal () [ Dog() { super(4); } ] {
  >     int legs() { return 4; }
  >     int fetch() { return 1; }
  > }
  > class Cat extends Animal () [ Cat() { super(4); } ] {}
  > class Main () {
  >     Animal pick(bool dog) { if (dog) { return new Dog(); } else { return new Cat(); } }
  >     int count(Animal a) { return a.legs(); }
  >     int main() {
  >         Animal a;
  >         Dog d;
  >         d = new Dog();
  >         a = d;
  >         a = this.pick(true);
  >         return (this.count(d) + (a.legs() + d.fetch()));
  >     }
  > }
  > LO
  $ liveoakc check zoo.lo

The typed tree keeps the declaring class of every method target, so a call
through a parent-typed receiver names the parent's method; the receiver's
runtime class picks the override.

  $ liveoakc check -dump-after typecheck examples/lo4/test_8_vtable_dispatch_polymorphic.lo
  === after typecheck ===
  (program
    (class Input
      (fields)
      (constructors)
      (methods
        (method int read_int (formals)
          (locals)
          (intrinsic read_int))
        (method bool read_bool (formals)
          (locals)
          (intrinsic read_bool))
        (method String read_string (formals)
          (locals)
          (intrinsic read_string))
        (method bool eof (formals)
          (locals)
          (intrinsic eof))))
    (class Output
      (fields)
      (constructors)
      (methods
        (method void print_int (formals (0 arg0 int))
          (locals)
          (intrinsic print_int))
        (method void print_bool (formals (0 arg0 bool))
          (locals)
          (intrinsic print_bool))
        (method void print_string (formals (0 arg0 String))
          (locals)
          (intrinsic print_string))
        (method void println (formals)
          (locals)
          (intrinsic println))))
    (class Main
      (fields)
      (constructors
        (constructor Main 0
          (formals)
          (locals)
          (body)))
      (methods
        (method int main (formals)
          (locals (0 a1 Animal) (1 a2 Animal))
          (block
            (assign 0 a1 (typed Dog (new (constructor-ref Dog 0 (params)))))
            (assign 1 a2 (typed Cat (new (constructor-ref Cat 0 (params)))))
            (return
              (typed int
                (binary i+
                  (typed int
                    (invoke
                      (typed Animal (var 0 a1))
                      (method-ref Animal speak int (params))))
                  (typed int
                    (invoke
                      (typed Animal (var 1 a2))
                      (method-ref Animal speak int (params)))))))))))
    (class Animal
      (fields)
      (constructors
        (constructor Animal 0
          (formals)
          (locals)
          (body
            (skip))))
      (methods
        (method int speak (formals)
          (locals)
          (block
            (return (typed int (int 1)))))))
    (class Dog
      (extends Animal)
      (fields)
      (constructors
        (constructor Dog 0
          (formals)
          (locals)
          (delegate (constructor-ref Animal 0 (params)))
          (body)))
      (methods
        (method int speak (formals)
          (locals)
          (block
            (return (typed int (int 2)))))))
    (class Cat
      (extends Animal)
      (fields)
      (constructors
        (constructor Cat 0
          (formals)
          (locals)
          (delegate (constructor-ref Animal 0 (params)))
          (body)))
      (methods
        (method int speak (formals)
          (locals)
          (block
            (return (typed int (int 3))))))))

The other direction needs a cast.

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { int main() { A a; B b; a = new B(); b = a; return 0; } }\n' | liveoakc check -
  <stdin>:3: error[E_ASSIGN_TYPE_MISMATCH]: assignment value has type A; expected B
  [1]

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { int f(B b) { return 0; } int main() { return this.f(new A()); } }\n' | liveoakc check -
  <stdin>:3: error[E_ACTUAL_TYPE_MISMATCH]: argument 1 of method 'Main.f' has type A; expected B
  [1]

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { B f() { return new A(); } int main() { return 0; } }\n' | liveoakc check -
  <stdin>:3: error[E_RETURN_TYPE_MISMATCH]: return expression has type A; expected B
  [1]

Siblings are unrelated.

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass C extends A () [ C() { super(); } ] {}\nclass Main () { int main() { B b; b = new C(); return 0; } }\n' | liveoakc check -
  <stdin>:4: error[E_ASSIGN_TYPE_MISMATCH]: assignment value has type C; expected B
  [1]

Reference equality compares related class types only.

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { int main() { A a; B b; a = new B(); b = new B(); return ((a = b) ? 1 : 0); } }\n' | liveoakc check -

  $ printf 'class A () {}\nclass B () {}\nclass Main () { int main() { A a; B b; a = new A(); b = new B(); return ((a = b) ? 1 : 0); } }\n' | liveoakc check -
  <stdin>:3: error[E_BINOP_TYPE_MISMATCH]: operator '=' cannot be applied to A and B
  [1]

Conditional branches of two class types join at their nearest common
ancestor.

  $ printf 'class A () { int f() { return 0; } }\nclass B extends A () [ B() { super(); } ] {}\nclass C extends A () [ C() { super(); } ] {}\nclass Main () { int main() { return (true ? new B() : new C()).f(); } }\n' | liveoakc check -dump-after typecheck - 2>&1 | grep -A2 'invoke'
                (invoke
                  (typed A
                    (cond

  $ printf 'class A () {}\nclass B () {}\nclass Main () { int main() { A x; x = (true ? new A() : new B()); return 0; } }\n' | liveoakc check -
  <stdin>:3: error[E_CONDITIONAL_TYPE_MISMATCH]: conditional branches have incompatible types: A and B
  [1]

A subclass value calls inherited methods, and the corpus programs that need
only subtyping now check.

  $ printf 'class A () { int f() { return 1; } }\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { int main() { B b; b = new B(); return b.f(); } }\n' | liveoakc check -

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { int main() { B b; b = new B(); return b.f(); } }\n' | liveoakc check -
  <stdin>:3: error[E_UNKNOWN_METHOD]: class 'B' has no method 'f'
  [1]

  $ liveoakc check examples/lo4/test_8_vtable_dispatch_polymorphic.lo

super.m(...) is a direct call on this: the target is the nearest declaration
of m above the enclosing class, so an ancestor without its own override is
walked past.

  $ liveoakc check examples/lo4/test_2_super_method_basic.lo
  $ liveoakc check examples/lo4/test_4_super_method_walks_chain.lo
  $ liveoakc check -dump-after typecheck examples/lo4/test_4_super_method_walks_chain.lo 2>&1 | grep -B1 -A3 'invoke-direct'
                  (typed int
                    (invoke-direct
                      (typed Triangle (this))
                      (method-ref Shape shape_id int (params))))
                  (typed int (int 23))))))))))

The statement and expression rules apply to super calls too.

  $ printf 'class A () { void f() { ; } int g() { return 1; } }\nclass B extends A () [ B() { super(); super.f(); } ] { int g() { super.f(); return super.g(); } }\nclass Main () { int main() { return (new B()).g(); } }\n' | liveoakc check -

  $ printf 'class A () { void f() { ; } }\nclass B extends A () [ B() { super(); } ] { int g() { return super.f(); } }\n' | liveoakc check -
  <stdin>:2: error[E_VOID_CALL_IN_EXPRESSION]: void method 'A.f' cannot be used as a value
  [1]

  $ printf 'class A () { int f() { return 0; } }\nclass B extends A () [ B() { super(); } ] { int g() { super.f(); return 0; } }\n' | liveoakc check -
  <stdin>:2: error[E_NONVOID_CALL_AS_STATEMENT]: non-void method 'A.f' cannot be used as a statement
  [1]

  $ printf 'class A () { int f(int x) { return x; } }\nclass B extends A () [ B() { super(); } ] { int f(int x) { return super.f(x, x); } }\n' | liveoakc check -
  <stdin>:2: error[E_ARITY_MISMATCH]: method 'A.f' expects 1 arguments but received 2
  [1]

  $ printf 'class A () { int f(int x) { return x; } }\nclass B extends A () [ B() { super(); } ] { int f(int x) { return super.f(true); } }\n' | liveoakc check -
  <stdin>:2: error[E_ACTUAL_TYPE_MISMATCH]: argument 1 of method 'A.f' has type bool; expected int
  [1]

A cast moves between related class types: upward it is the identity, downward
it checks the runtime class. A null operand is an upcast to any class.

  $ liveoakc check examples/lo4/test_5_cast_null_passes.lo
  $ liveoakc check examples/lo4/test_1_cast_failure.lo

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass Main () { int main() { A a; B b; a = ((A) new B()); b = ((B) a); a = ((A) null); return 0; } }\n' | liveoakc check -dump-after typecheck - 2>&1 | grep -A1 'assign'
            (assign 0 a
              (typed A (upcast (typed B (new (constructor-ref B 0 (params)))))))
            (assign 1 b (typed B (downcast (typed A (var 0 a)))))
            (assign 0 a (typed A (upcast (typed null (null)))))
            (return (typed int (int 0))))))))

A cast result can be a receiver.

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] { int f() { return 1; } }\nclass Main () { int main() { A a; a = new B(); return (((B) a)).f(); } }\n' | liveoakc check -

Crossing the hierarchy takes two casts.

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass C extends A () [ C() { super(); } ] {}\nclass Main () { int main() { B b; C c; b = new B(); c = ((C) ((A) b)); return 0; } }\n' | liveoakc check -

  $ printf 'class A () {}\nclass B extends A () [ B() { super(); } ] {}\nclass C extends A () [ C() { super(); } ] {}\nclass Main () { int main() { B b; C c; b = new B(); c = ((C) b); return 0; } }\n' | liveoakc check -
  <stdin>:4: error[E_CAST_UNRELATED_TYPES]: cannot cast B to C: neither class extends the other
  [1]

Both sides of a cast must be class types, and the classes must exist.

  $ printf 'class Main () { int main() { return ((int) "s"); } }\n' | liveoakc check -
  <stdin>:1: error[E_CAST_TARGET_NOT_CLASS]: cast target int is not a class type
  [1]

  $ printf 'class Main () { int main() { Main m; m = ((Main) 1); return 0; } }\n' | liveoakc check -
  <stdin>:1: error[E_CAST_SOURCE_NOT_CLASS]: cast operand has type int; expected a class type
  [1]

  $ printf 'class Main () { int main() { Main m; m = ((Missing) m); return 0; } }\n' | liveoakc check -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]

instanceof accepts any pair of class types, null included, and yields bool.

  $ liveoakc check examples/lo4/test_10_instanceof_unrelated_classes.lo

  $ printf 'class A () {}\nclass B () {}\nclass Main () { int main() { A a; a = new A(); return (((a instanceof B) | (null instanceof A)) ? 1 : 0); } }\n' | liveoakc check -dump-after typecheck - 2>&1 | grep -B1 -A2 'instanceof'
                    (cond
                      (typed bool (instanceof (typed A (var 0 a)) B))
                      (typed bool (bool true))
                      (typed bool (instanceof (typed null (null)) A))))
                  (typed int (int 1))
                  (typed int (int 0))))))))))

  $ printf 'class Main () { int main() { return ((1 instanceof Main) ? 1 : 0); } }\n' | liveoakc check -
  <stdin>:1: error[E_INSTANCEOF_SOURCE_NOT_CLASS]: instanceof operand has type int; expected a class type
  [1]

  $ printf 'class Main () { int main() { return ((this instanceof Missing) ? 1 : 0); } }\n' | liveoakc check -
  <stdin>:1: error[E_UNKNOWN_CLASS]: class 'Missing' is not declared
  [1]
