AST s-expression dumps over the valid corpus.

  $ liveoakc parse examples/lo0/minimal.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (int 0)))))))

  $ liveoakc parse examples/lo0/decls.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int a b c)
            (decl bool flag)
            (decl String name)
            (assign a (int 0))
            (assign flag (bool true))
            (assign name (string "liveoak"))
            (return (int 0)))))))

  $ liveoakc parse examples/lo0/ternary.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int x y)
            (assign x (cond (binary < (var x) (var y)) (var x) (var y)))
            (assign y
              (cond
                (binary = (var x) (int 0))
                (cond (binary > (var y) (int 0)) (int 1) (int 2))
                (cond (binary < (var y) (int 0)) (int 3) (int 4))))
            (return (int 0)))))))

LO-1 structured control flow: if/else, while, break, nested block decls.

  $ liveoakc parse examples/lo1/control_flow.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int i n)
            (decl bool done)
            (decl int total)
            (assign i (int 0))
            (assign n (int 10))
            (assign total (int 0))
            (assign done (bool false))
            (while
              (binary < (var i) (var n))
              (block
                (decl int step)
                (assign step (int 1))
                (assign total (binary + (var total) (var i)))
                (if
                  (binary > (var total) (int 100))
                  (block
                    (assign done (bool true))
                    (break))
                  (block
                    (skip)))
                (assign i (binary + (var i) (var step)))))
            (if
              (var done)
              (block
                (assign total (int 0)))
              (block
                (assign total (binary + (var total) (int 1)))))
            (return (int 0)))))))

  $ liveoakc parse examples/lo1/nested_loops.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int i j)
            (assign i (int 0))
            (while
              (bool true)
              (block
                (decl int limit)
                (assign limit (int 3))
                (assign j (int 0))
                (while
                  (binary < (var j) (var limit))
                  (block
                    (assign j (binary + (var j) (int 1)))
                    (break)))
                (assign i (binary + (var i) (int 1)))
                (if
                  (binary > (var i) (var limit))
                  (block
                    (break))
                  (block
                    (skip)))))
            (assign i (var limit))
            (return (int 0)))))))

Grouping parens produce no AST node: `((((x))))` is just a var.

  $ liveoakc parse examples/lo0/grouping.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int x)
            (assign x (var x))
            (assign x (binary + (var x) (var x)))
            (return (int 0)))))))

  $ liveoakc parse examples/lo0/kitchen_sink.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (decl int i j k)
            (decl bool p q)
            (decl String s t)
            (decl int local)
            (decl String u)
            (skip)
            (assign local
              (binary *
                (binary + (var i) (var j))
                (binary - (var k) (unary ~ (int 1)))))
            (assign p
              (binary &
                (binary < (var i) (var j))
                (binary | (binary > (var j) (var k)) (unary ! (var q)))))
            (assign q
              (cond
                (binary = (var s) (var t))
                (binary = (binary % (var local) (int 2)) (int 0))
                (bool false)))
            (assign u
              (binary +
                (binary + (var s) (binary * (string "-") (int 3)))
                (unary ~ (var t))))
            (assign s (string "done\n"))
            (skip)
            (return (int 0)))))))

LO-2 methods: a program is method declarations; calls are expressions and
return carries a value. From the conformance corpus.

  $ liveoakc parse examples/lo2/test_30.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int main (formals)
          (block
            (return (invoke (this) fact (int 5)))))
        (method int fact (formals (int a))
          (block
            (decl int b)
            (if
              (binary = (var a) (int 0))
              (block
                (assign b (int 1)))
              (block
                (assign b
                  (binary *
                    (var a)
                    (invoke (this) fact (binary - (var a) (int 1)))))))
            (return (var b)))))))

  $ liveoakc parse examples/lo2/test_35.lo
  (program
    (class Main
      (fields)
      (constructors)
      (methods
        (method int foo (formals)
          (block
            (return (int 10))))
        (method int bar (formals (int a))
          (block
            (return (binary + (var a) (int 20)))))
        (method int main (formals)
          (block
            (return (invoke (this) bar (invoke (this) foo))))))))

The grammar admits a program with no methods; requiring an `int main()`
is the entry-point phase's job.

  $ printf '' | liveoakc parse -
  (program)
