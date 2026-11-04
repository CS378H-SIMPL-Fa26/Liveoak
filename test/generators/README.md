# WASM generator tests

Run from the repository root in an environment with OCaml 5, Dune, Python 3,
Clang's WASM target, `wasm-ld`, and Rust's `wasm32-unknown-unknown` target:

```sh
cargo build --release --manifest-path runtime/tools/wasmrun/Cargo.toml
cargo build --release --lib --target wasm32-unknown-unknown \
  --manifest-path runtime/rust/Cargo.toml --features gc-verify
dune runtest
python3 test/generators/check_wasm.py \
  --wasmrun runtime/tools/wasmrun/target/release/wasmrun
```

The unit-test executable exports its valid and aborting LO-5 programs when
`LO_GENERATOR_CASES_DIR` is set. The driver compiles and links each program,
then compares its exit status and stdout with the interpreter. It also requires
a diagnostic on both targets for abort cases; diagnostic wording is not compared.
All examples under `test/examples/lo5` are included. Each subprocess has a timeout.

For repeated collections with heap validation and poisoning, rebuild with the
4 KiB stress heap and rerun:

```sh
cargo build --release --lib --target wasm32-unknown-unknown \
  --manifest-path runtime/rust/Cargo.toml --features gc-stress
python3 test/generators/check_wasm.py --small-heap \
  --wasmrun runtime/tools/wasmrun/target/release/wasmrun
```

The small-heap run skips the case that intentionally retains a 10 KB string.
`gc_retained.lo` keeps two generators suspended while allocating thousands of
objects, then checks captured strings and objects after `send` arguments cause
collections. The suite also covers lazy bodies, eager arguments, field receives,
default values, nested loops and breaks, virtual/super dispatch, variance,
nested generators, reentry, exhaustion, and long resumption sequences.

The runtime and host changes live in the `runtime` submodule and must accompany
the compiler changes when publishing them.
