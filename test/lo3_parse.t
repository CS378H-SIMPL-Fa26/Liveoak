LO-3 class declarations contain separate field, constructor, and method
sections. Expressions include object creation, this, null, and receiver calls;
void calls may be statements.

  $ liveoakc parse examples/lo3/classes.lo
  (program
    (class Greeter
      (fields
        (decl String prefix))
      (constructors
        (constructor Greeter
          (formals)
          (delegate (string "Hello, "))
          (body))
        (constructor Greeter
          (formals (String value))
          (body
            (assign prefix (var value)))))
      (methods
        (method String hello (formals (String name))
          (block
            (return (binary + (var prefix) (var name)))))
        (method void print (formals (String name))
          (block
            (invoke-stmt
              (var out)
              print_string
              (invoke (this) hello (var name)))))))
    (class Main
      (fields
        (decl Greeter greeter))
      (constructors
        (constructor Main
          (formals)
          (body
            (assign greeter (null)))))
      (methods
        (method int main (formals)
          (block
            (decl Greeter local)
            (assign local (new Greeter))
            (assign greeter (null))
            (invoke-stmt (var local) print (string "LiveOak"))
            (invoke-stmt (new Greeter (string "Hi, ")) print (string "LO-3"))
            (return (int 0)))))))

Classes may omit the constructor section. Their implicit constructor follows
the field list, and both empty fields and empty method sections are legal.
The parenthesized receiver form permits explicitly parenthesized call chains.

  $ liveoakc roundtrip examples/lo3/implicit_constructor.lo
  $ printf 'class Empty () {}\n' | liveoakc roundtrip -

A class is ( fields ) [ constructors ]? { methods }. A missing, misordered,
or empty section is E_MALFORMED_CLASS_DECL; a constructor not named after
its class is E_MALFORMED_CONSTRUCTOR.

  $ printf 'class Empty () [] {}\n' | liveoakc parse -
  <stdin>:1: error[E_MALFORMED_CLASS_DECL]: the constructor section of class 'Empty' must declare at least one constructor
  [1]
  $ printf 'class A { int main() { return 0; } }\n' | liveoakc parse -
  <stdin>:1: error[E_MALFORMED_CLASS_DECL]: class 'A' must open its field section with '(' but found '{'
  [1]
  $ printf 'class A () [ A() { ; } ]\n' | liveoakc parse -
  <stdin>:2: error[E_MALFORMED_CLASS_DECL]: class 'A' must open its method section with '{' but found end of input
  [1]
  $ printf 'class A () { } [ A() { ; } ]\n' | liveoakc parse -
  <stdin>:1: error[E_MALFORMED_CLASS_DECL]: unexpected '[': class sections must appear in the order ( fields ) [ constructors ] { methods }
  [1]
  $ printf 'class A () [ B() { ; } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_MALFORMED_CONSTRUCTOR]: constructor 'B' must be named after its class 'A'
  [1]

LO-4 syntax remains rejected by the LO-3 parser.

  $ printf 'class Child extends Parent () {}\n' | liveoakc parse -
  <stdin>:1: error[E_MALFORMED_CLASS_DECL]: class 'Child' must open its field section with '(' but found keyword 'extends'
  [1]

  $ printf 'class Main () { int main() { return super; } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected an expression but found keyword 'super'
  [1]

Receiverless LO-2 calls are removed in LO-3.

  $ printf 'class Main () { int helper() { return 0; } int main() { return helper(); } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: LO-3 method calls require an object receiver
  [1]

Calls may be chained only by parenthesizing the intermediate call.

  $ printf 'class Main () { Main self() { return this; } int main() { return this.self().main(); } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected ';' but found '.'
  [1]

The grammar's Type includes void, so void fields and formals parse; the
well-formedness phase rejects them (E_FIELD_TYPED_VOID, E_FORMAL_TYPED_VOID).

  $ printf 'class Bad ( void field; ) {}\n' | liveoakc parse -
  (program
    (class Bad
      (fields
        (decl void field))
      (constructors)
      (methods)))

  $ printf 'class Bad () { void use(void value) { ; } }\n' | liveoakc parse -
  (program
    (class Bad
      (fields)
      (constructors)
      (methods
        (method void use (formals (void value))
          (block
            (skip))))))

A constructor body is an optional this(...) delegation, then declarations,
then statements, and may be empty. A delegation anywhere else is
E_DELEGATION_NOT_FIRST_STATEMENT.

  $ printf 'class A (int x;) [ A() { } A(int v) { this(); int y; y = v; x = y; } ] {}\n' | liveoakc parse -
  (program
    (class A
      (fields
        (decl int x))
      (constructors
        (constructor A
          (formals)
          (body))
        (constructor A
          (formals (int v))
          (delegate)
          (body
            (decl int y)
            (assign y (var v))
            (assign x (var y)))))
      (methods)))
  $ printf 'class Main () { int main() { this(); return 0; } }\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a this(...) delegation may only be the first statement of a constructor
  [1]
  $ printf 'class A (int x;) [ A() { x = 1; this(1); } A(int v) { x = v; } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a this(...) delegation may only be the first statement of a constructor
  [1]
  $ printf 'class A () [ A() { if (true) { this(1); } else { ; } } A(int v) { ; } ] {}\n' | liveoakc parse -
  <stdin>:1: error[E_DELEGATION_NOT_FIRST_STATEMENT]: a this(...) delegation may only be the first statement of a constructor
  [1]

The literal null is accepted as a receiver so the type checker can report
E_NULL_LITERAL_RECEIVER; only a call may follow a parenthesized statement.

  $ printf 'class Main () { int main() { return null.value(); } }\n' | liveoakc parse -
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (invoke (null) value)))))))
  $ printf 'class Main () { int main() { (main); return 0; } }\n' | liveoakc parse -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected '.' but found ';'
  [1]
