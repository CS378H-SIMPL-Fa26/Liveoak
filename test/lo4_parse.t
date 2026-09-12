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
