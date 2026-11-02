LO-5 adds generators under -lo5: the type `gen T`, the coroutine type
`gen (S) T`, the statement `yield e;`, and the receiving statement
`x = yield e;`.

  $ cat > gens.lo <<'LO'
  > class Gens (gen int field; gen (Gens) gen int nested;) {
  >     gen int range(int lo, int hi) {
  >         while ((lo < hi)) { yield lo; lo = (lo + 1); }
  >     }
  >     gen (int) int acc() {
  >         int total, x;
  >         while (true) { x = yield total; total = (total + x); }
  >     }
  >     int first(Gens o) { return ((gen int) o).next(); }
  > }
  > LO

  $ liveoakc parse -lo5 gens.lo
  (program
    (class Gens
      (fields
        (decl gen int field)
        (decl gen (Gens) gen int nested))
      (constructors)
      (methods
        (method gen int range (formals (int lo) (int hi))
          (block
            (while
              (binary < (var lo) (var hi))
              (block
                (yield (var lo))
                (assign lo (binary + (var lo) (int 1)))))))
        (method gen (int) int acc (formals)
          (block
            (decl int total x)
            (while
              (bool true)
              (block
                (receive x (var total))
                (assign total (binary + (var total) (var x)))))))
        (method int first (formals (Gens o))
          (block
            (return (invoke (cast gen int (var o)) next)))))))

  $ liveoakc print -lo5 gens.lo
  class Gens (
      gen int field;
      gen (Gens) gen int nested;
  ) {
      gen int range(int lo, int hi) {
          while ((lo < hi)) {
              yield lo;
              lo = (lo + 1);
          }
      }
      gen (int) int acc() {
          int total, x;
          while (true) {
              x = yield total;
              total = (total + x);
          }
      }
      int first(Gens o) {
          return (((gen int) o)).next();
      }
  }

  $ liveoakc roundtrip -lo5 gens.lo

  $ for f in examples/lo5/*.lo; do liveoakc roundtrip -lo5 "$f" || echo "FAIL: $f"; done

Without -lo5 the same words are identifiers, so the program does not parse.

  $ liveoakc parse gens.lo
  gens.lo:1: error[E_PARSE_PHASE_OTHER]: expected ')' but found identifier 'gen'
  [1]

At LO-5 they are reserved.

  $ printf 'class A () { int m() { int gen; return 0; } }\n' | liveoakc parse -lo5 -
  <stdin>:1: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'gen' cannot be used as an identifier
  [1]

  $ printf 'class A () { int yield() { return 0; } }\n' | liveoakc parse -lo5 -
  <stdin>:1: error[E_RESERVED_KEYWORD_AS_IDENTIFIER]: reserved keyword 'yield' cannot be used as an identifier
  [1]

`yield` is a statement, never an expression.

  $ printf 'class A () { gen int m() { int x; x = (1 + yield 2); } }\n' | liveoakc parse -lo5 -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected an expression but found keyword 'yield'
  [1]

  $ printf 'class A () { gen int m() { this.f(yield 1); } }\n' | liveoakc parse -lo5 -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected an expression but found keyword 'yield'
  [1]

  $ printf 'class A () { gen int m() { yield; } }\n' | liveoakc parse -lo5 -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected an expression but found ';'
  [1]

A coroutine type still needs its output type.

  $ printf 'class A () { gen (int) m() { yield 1; } }\n' | liveoakc parse -lo5 -
  <stdin>:1: error[E_PARSE_PHASE_OTHER]: expected an identifier but found '('
  [1]

The remaining generator rules belong to semantic analysis, so these parse.

  $ printf 'class A () [ A() { yield 1; } ] { gen void m() { yield 1; } int n() { yield 1; return 0; } }\n' | liveoakc parse -lo5 - > /dev/null

No pass after parsing implements generators yet: well-formedness rejects the
first `gen` type or `yield` it meets.

  $ liveoakc check -lo5 gens.lo
  gens.lo:1: error[E_WELL_FORMEDNESS_OTHER]: type 'gen int': generators are not supported yet
  [1]

  $ printf 'class Main () { int main() { yield 1; return 0; } }\n' | liveoakc check -lo5 -
  <stdin>:1: error[E_WELL_FORMEDNESS_OTHER]: 'yield': generators are not supported yet
  [1]
