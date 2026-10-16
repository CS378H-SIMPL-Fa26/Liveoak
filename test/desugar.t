The desugar pass follows the entry-point check and rewrites the typed tree
into the one every later stage reads. String operators and comparisons, casts
and instanceof become runtime primitives (a comparison checks the runtime's
order against zero), & and | become conditionals, an upcast disappears into the
type of its operand, and a call on a pre-bound object is direct.

  $ liveoakc check -dump-after desugar examples/desugar/rewrites.lo 2>&1 | sed -n '/(method int main/,/(class A$/p'
        (method int main (formals)
          (locals (0 s String) (1 a A) (2 b B))
          (block
            (assign 0 s
              (typed String
                (prim string-repeat
                  (typed String
                    (prim string-concat
                      (typed String (string "ab"))
                      (typed String (string "c"))))
                  (typed int (int 2)))))
            (assign 0 s
              (typed String (prim string-reverse (typed String (var 0 s)))))
            (if
              (typed bool
                (cond
                  (typed bool
                    (cond
                      (typed bool
                        (binary i<
                          (typed int
                            (prim string-compare
                              (typed String (var 0 s))
                              (typed String (string "x"))))
                          (typed int (int 0))))
                      (typed bool (bool true))
                      (typed bool
                        (binary i>
                          (typed int
                            (prim string-compare
                              (typed String (var 0 s))
                              (typed String (string "y"))))
                          (typed int (int 0))))))
                  (typed bool
                    (unary !
                      (typed bool
                        (binary i=
                          (typed int
                            (prim string-compare
                              (typed String (var 0 s))
                              (typed String (string "z"))))
                          (typed int (int 0))))))
                  (typed bool (bool false))))
              (block
                (invoke-stmt-direct
                  (typed Output (var global out))
                  (method-ref Output print_string void (params String))
                  (typed String (var 0 s))))
              (block
                (skip)))
            (assign 1 a (typed A (new (constructor-ref B 0 (params)))))
            (assign 2 b (typed B (prim cast-check B (typed A (var 1 a)))))
            (if
              (typed bool (prim instance-of B (typed A (var 1 a))))
              (block
                (invoke-stmt-direct
                  (typed Output (var global out))
                  (method-ref Output println void (params))))
              (block
                (skip)))
            (return (typed int (int 0)))))))
    (class A

The rewritten program still runs as written.

  $ liveoakc interpret examples/desugar/rewrites.lo
  cbacba
