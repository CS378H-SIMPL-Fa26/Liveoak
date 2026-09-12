LO-4 class declarations may name a parent class.

  $ printf 'class Animal (int age;) {}\nclass Dog extends Animal () [ Dog(int a) { age = a; } ] {}\n' | liveoakc parse -
  (program
    (class Animal
      (fields
        (decl int age))
      (constructors)
      (methods))
    (class Dog
      (extends Animal)
      (fields)
      (constructors
        (constructor Dog
          (formals (int a))
          (body
            (assign age (var a)))))
      (methods)))

  $ printf 'class Animal (int age;) {}\nclass Dog extends Animal () [ Dog(int a) { age = a; } ] {}\n' | liveoakc print -
  class Animal (
      int age;
  ) {
  }
  
  class Dog extends Animal () [
      Dog(int a) {
          age = a;
      }
  ] {
  }

  $ printf 'class Animal (int age;) {}\nclass Dog extends Animal () [ Dog(int a) { age = a; } ] {}\n' | liveoakc roundtrip -

The parent must be a class name: the type keywords are reserved.

  $ printf 'class Fancy extends String () {}\n' | liveoakc parse -
  <stdin>:1: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'String' cannot be used as an identifier
  [1]

  $ printf 'class A extends () {}\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected an identifier but found '('
  [1]

A constructor may delegate to the parent's constructor instead of a sibling.

  $ printf 'class Dog extends Animal () [ Dog(int a) { super(a); } Dog() { this(1); } ] {}\n' | liveoakc parse -
  (program
    (class Dog
      (extends Animal)
      (fields)
      (constructors
        (constructor Dog
          (formals (int a))
          (super-delegate (var a))
          (body))
        (constructor Dog
          (formals)
          (delegate (int 1))
          (body)))
      (methods)))

  $ printf 'class Dog extends Animal () [ Dog(int a) { super(a); } Dog() { this(1); } ] {}\n' | liveoakc print -
  class Dog extends Animal () [
      Dog(int a) {
          super(a);
      }
      Dog() {
          this(1);
      }
  ] {
  }

  $ printf 'class Dog extends Animal () [ Dog(int a) { super(a); } Dog() { this(1); } ] {}\n' | liveoakc roundtrip -

The grammar admits one delegation, as the prefix; mixing the two kinds gets
its own code.

  $ printf 'class Dog extends Animal () [ Dog(int a) { super(a); this(); } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_BOTH_SUPER_AND_THIS]: constructor 'Dog' delegates with both super(...) and this(...)
  [1]

  $ printf 'class Dog extends Animal () [ Dog(int a) { this(); int t; super(a); } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_BOTH_SUPER_AND_THIS]: constructor 'Dog' delegates with both super(...) and this(...)
  [1]

  $ printf 'class Dog extends Animal () [ Dog(int a) { super(a); super(); } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a super(...) delegation may only be the first statement of a constructor
  [1]

  $ printf 'class Dog extends Animal () [ Dog(int a) { int t; super(a); } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a super(...) delegation may only be the first statement of a constructor
  [1]

  $ printf 'class Dog extends Animal () { void m() { super(1); } }\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a super(...) delegation may only be the first statement of a constructor
  [1]

'super' is a receiver form: it takes a method call and nothing else.

  $ printf 'class Dog extends Animal () { int age() { super.tick(); return (super.age() * 7); } }\n' | liveoakc parse -
  (program
    (class Dog
      (extends Animal)
      (fields)
      (constructors)
      (methods
        (method int age (formals)
          (block
            (super-invoke-stmt tick)
            (return (binary * (super-invoke age) (int 7))))))))

  $ printf 'class Dog extends Animal () { int age() { super.tick(); return (super.age() * 7); } }\n' | liveoakc print -
  class Dog extends Animal () {
      int age() {
          super.tick();
          return (super.age() * 7);
      }
  }

  $ printf 'class Dog extends Animal () { int age() { super.tick(); return (super.age() * 7); } }\n' | liveoakc roundtrip -

  $ printf 'class Dog extends Animal () { Animal me() { return super; } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected '.' after 'super' but found ';'
  [1]

  $ printf 'class Dog extends Animal () { Animal me() { return (super).self(); } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected '.' after 'super' but found ')'
  [1]

  $ printf 'class Dog extends Animal () { void m() { super = 1; } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected '(' or '.' but found '='
  [1]

Casts and instanceof tests are parenthesized expressions. Any Type parses as a
cast target; the type checker restricts it to classes.

  $ printf 'class Main () { int main() { Animal a; Cat c; c = ((Cat) a); return ((int) ((Cat) new Cat(a))); } }\n' | liveoakc parse -
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl Animal a)
            (decl Cat c)
            (assign c (cast Cat (var a)))
            (return (cast int (cast Cat (new Cat (var a))))))))))

  $ printf 'class Main () { bool main() { Animal a; return ((a instanceof Cat) & (new Cat() instanceof Animal)); } }\n' | liveoakc parse -
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method bool main (formals)
          (block
            (decl Animal a)
            (return
              (binary & (instanceof (var a) Cat) (instanceof (new Cat) Animal))))))))

A grouped variable and a class-typed cast share their first three tokens; the
token after the inner ')' tells them apart.

  $ printf 'class Main () { int main() { int x; return (((x) + 1) * ((x))); } }\n' | liveoakc parse -
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int x)
            (return (binary * (binary + (var x) (int 1)) (var x))))))))

  $ printf 'class Main () { int main() { Cat c; return ((c).lives() + (((Cat) c)).lives() + ((Cat) c.self()).lives()); } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected ')' but found '+'
  [1]

  $ printf 'class Main () { int main() { Cat c; return ((c).lives() + (((Cat) c)).lives()); } }\n' | liveoakc parse -
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl Cat c)
            (return
              (binary +
                (invoke (var c) lives)
                (invoke (cast Cat (var c)) lives))))))))

  $ printf 'class Dog extends Animal () { Cat m() { return ((Cat) super.mate()); } }\n' | liveoakc parse -
  (program
    (class Dog
      (extends Animal)
      (fields)
      (constructors)
      (methods
        (method Cat m (formals)
          (block
            (return (cast Cat (super-invoke mate))))))))

  $ printf 'class Main () { int main() { Cat c; Animal a; c = ((Cat) (a)); a = ((Animal) null); return 0; } }\n' | liveoakc print -
  class Main () {
      int main() {
          Cat c;
          Animal a;
          c = ((Cat) a);
          a = ((Animal) null);
          return 0;
      }
  }

  $ printf 'class Main () { int main() { Cat c; Animal a; c = ((Cat) (a)); a = ((Animal) null); if ((a instanceof Cat)) { (((Cat) a)).purr(); } else { ; } return 0; } }\n' | liveoakc roundtrip -

  $ printf 'class Main () { bool main() { Animal a; return (a instanceof int); } }\n' | liveoakc parse -
  <stdin>:1: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'int' cannot be used as an identifier
  [1]

The lo-testing LO-4 corpus: inheritance, super calls, casts, and instanceof.

  $ liveoakc parse examples/lo4/test_2_super_method_basic.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl Dog d)
            (assign d (new Dog (int 5)))
            (return (invoke (var d) compute_age))))))
    (class Animal
      (fields
        (decl int age))
      (constructors
        (constructor Animal
          (formals (int a))
          (body
            (assign age (var a)))))
      (methods
        (method int compute_age (formals)
          (block
            (return (var age))))))
    (class Dog
      (extends Animal)
      (fields)
      (constructors
        (constructor Dog
          (formals (int a))
          (super-delegate (var a))
          (body)))
      (methods
        (method int compute_age (formals)
          (block
            (return (binary * (super-invoke compute_age) (int 7))))))))

  $ liveoakc parse examples/lo4/test_5_cast_null_passes.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl Animal a)
            (decl Dog d)
            (assign a (null))
            (assign d (cast Dog (var a)))
            (if
              (binary = (var d) (null))
              (block
                (return (int 1)))
              (block
                (return (int 0))))))))
    (class Animal
      (fields)
      (constructors
        (constructor Animal
          (formals)
          (body
            (skip))))
      (methods
        (method int who (formals)
          (block
            (return (int 1))))))
    (class Dog
      (extends Animal)
      (fields)
      (constructors
        (constructor Dog
          (formals)
          (super-delegate)
          (body)))
      (methods
        (method int bark (formals)
          (block
            (return (int 2)))))))

  $ liveoakc print examples/lo4/test_4_super_method_walks_chain.lo
  class Main () {
      int main() {
          Triangle t;
          t = new Triangle();
          return t.shape_id();
      }
  }
  
  class Shape () [
      Shape() {
          ;
      }
  ] {
      int shape_id() {
          return 100;
      }
  }
  
  class Polygon extends Shape (
      int sides;
  ) [
      Polygon(int s) {
          super();
          sides = s;
      }
  ] {
      int getSides() {
          return sides;
      }
  }
  
  class Triangle extends Polygon () [
      Triangle() {
          super(3);
      }
  ] {
      int shape_id() {
          return (super.shape_id() + 23);
      }
  }

  $ liveoakc print examples/lo4/test_10_instanceof_unrelated_classes.lo
  class Main () {
      int main() {
          Animal a;
          a = new Dog();
          if ((a instanceof Cat)) {
              return 0;
          } else {
              return 99;
          }
      }
  }
  
  class Animal () [
      Animal() {
          ;
      }
  ] {
      int type() {
          return 1;
      }
  }
  
  class Dog extends Animal () [
      Dog() {
          super();
      }
  ] {
      int bark() {
          return 1;
      }
  }
  
  class Cat extends Animal () [
      Cat() {
          super();
      }
  ] {
      int meow() {
          return 1;
      }
  }

The corpus programs that fail in the parser.

  $ liveoakc parse examples/lo4-errors/test_2_extends_string.lo
  examples/lo4-errors/test_2_extends_string.lo:6: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'String' cannot be used as an identifier
  [1]

  $ liveoakc parse examples/lo4-errors/test_3_both_super_and_this.lo
  examples/lo4-errors/test_3_both_super_and_this.lo:14: error[E_DELEGATION_BOTH_SUPER_AND_THIS]: constructor 'Child' delegates with both super(...) and this(...)
  [1]
