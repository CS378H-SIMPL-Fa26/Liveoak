The layout pass follows the entry-point check and turns the checked program
into one record per class: the ancestor chain nearest first, the effective
fields in index order (the parent's first), the vtable in slot order, and the
constructors by arity. Inherited methods keep their slot, an override replaces
the implementation in that slot, and a new method takes the next slot.

  $ liveoakc check -dump-after layout examples/lo4/test_8_vtable_dispatch_polymorphic.lo
  === after layout ===
  (layout
    (class Input
      (ancestors)
      (fields)
      (vtable
        (slot 0 Input read_int)
        (slot 1 Input read_bool)
        (slot 2 Input read_string)
        (slot 3 Input eof))
      (constructors))
    (class Output
      (ancestors)
      (fields)
      (vtable
        (slot 0 Output print_int)
        (slot 1 Output print_bool)
        (slot 2 Output print_string)
        (slot 3 Output println))
      (constructors))
    (class Main
      (ancestors)
      (fields)
      (vtable
        (slot 0 Main main))
      (constructors
        (constructor)))
    (class Animal
      (ancestors)
      (fields)
      (vtable
        (slot 0 Animal speak))
      (constructors
        (constructor)))
    (class Dog
      (ancestors Animal)
      (fields)
      (vtable
        (slot 0 Dog speak))
      (constructors
        (constructor)))
    (class Cat
      (ancestors Animal)
      (fields)
      (vtable
        (slot 0 Cat speak))
      (constructors
        (constructor)))
    (literals
      ("speak")))

A grandchild's fields continue its parent's numbering, and a method inherited
through the middle of the chain keeps the slot its root declared.

  $ printf 'class A (int a;) { int f() { return a; } int g() { return 1; } }\nclass B extends A (String s;) [ B() { super(0); } ] { int h() { return 2; } }\nclass C extends B (A link;) [ C() { super(); } C(int n) { this(); } ] { int g() { return 3; } int k() { return 4; } }\nclass Main () { int main() { return (new C()).g(); } }\n' | liveoakc check -dump-after layout - 2>&1 | sed -n '/(class A/,$p'
    (class A
      (ancestors)
      (fields
        (field 0 A a int))
      (vtable
        (slot 0 A f)
        (slot 1 A g))
      (constructors
        (constructor int)))
    (class B
      (ancestors A)
      (fields
        (field 0 A a int)
        (field 1 B s String))
      (vtable
        (slot 0 A f)
        (slot 1 A g)
        (slot 2 B h))
      (constructors
        (constructor)))
    (class C
      (ancestors B A)
      (fields
        (field 0 A a int)
        (field 1 B s String)
        (field 2 C link A))
      (vtable
        (slot 0 A f)
        (slot 1 C g)
        (slot 2 B h)
        (slot 3 C k))
      (constructors
        (constructor)
        (constructor int)))
    (class Main
      (ancestors)
      (fields)
      (vtable
        (slot 0 Main main))
      (constructors
        (constructor)))
    (literals
      ("g")))

The dump is available with the other pass dumps, and the pass can stop the
pipeline.

  $ liveoakc check -dump-after all examples/lo0/minimal.lo 2>&1 | grep '=== after'
  === after parse ===
  === after wellformed ===
  === after inherit ===
  === after resolve ===
  === after typecheck ===
  === after entrypoint ===
  === after desugar ===
  === after layout ===
  $ liveoakc check -stop-after layout examples/lo4/test_1_self_method_call.lo
