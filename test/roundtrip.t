Round-trip property over the whole valid corpus: parse, pretty-print,
re-parse, compare ASTs modulo locations. Silent success; any output is a
failure. Adding a corpus file automatically extends this test.

  $ for f in examples/lo0/*.lo examples/lo1/*.lo; do liveoakc roundtrip "$f" || echo "FAIL: $f"; done
