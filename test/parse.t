AST s-expression dumps over the valid corpus.

  $ liveoakc parse examples/lo0/minimal.lo
  (program
    (block
      (skip)))

  $ liveoakc parse examples/lo0/decls.lo
  (program
    (decl int a b c)
    (decl bool flag)
    (decl String name)
    (block
      (assign a (int 0))
      (assign flag (bool true))
      (assign name (string "liveoak"))))

  $ liveoakc parse examples/lo0/ternary.lo
  (program
    (decl int x y)
    (block
      (assign x (cond (binary < (var x) (var y)) (var x) (var y)))
      (assign y
        (cond
          (binary = (var x) (int 0))
          (cond (binary > (var y) (int 0)) (int 1) (int 2))
          (cond (binary < (var y) (int 0)) (int 3) (int 4))))))

Grouping parens produce no AST node: `((((x))))` is just a var.

  $ liveoakc parse examples/lo0/grouping.lo
  (program
    (decl int x)
    (block
      (assign x (var x))
      (assign x (binary + (var x) (var x)))))

  $ liveoakc parse examples/lo0/kitchen_sink.lo
  (program
    (decl int i j k)
    (decl bool p q)
    (decl String s t)
    (block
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
      (skip)))
