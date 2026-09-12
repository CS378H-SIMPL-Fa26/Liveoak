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
