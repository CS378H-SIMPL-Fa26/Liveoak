Round-trip property over the whole valid corpus: parse, pretty-print,
re-parse, compare ASTs modulo locations. Silent success; any output is a
failure. Adding a corpus file automatically extends this test.

  $ for f in examples/lo0/*.lo examples/lo1/*.lo; do liveoakc roundtrip "$f" || echo "FAIL: $f"; done

The programs ported from the LO-2 conformance corpus round-trip too.

  $ for f in examples/lo2/*.lo; do liveoakc roundtrip "$f" || echo "FAIL: $f"; done

The LO-3 parsing corpus round-trips too.

  $ for f in examples/lo3/*.lo; do liveoakc roundtrip "$f" || echo "FAIL: $f"; done

The LO-4 corpus round-trips too.

  $ for f in examples/lo4/*.lo examples/lo4-errors/test_1_field_shadowing.lo examples/lo4-errors/test_5_cast_target_not_class_type.lo; do liveoakc roundtrip "$f" || echo "FAIL: $f"; done
