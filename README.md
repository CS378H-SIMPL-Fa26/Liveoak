# LiveOak

Group 1: Ravi Tej Guntuku, Arnav Jain, Emily Liang, Abhinav Peri, Oleg Pittman, Noah Schell

P5 adds stackless generators and coroutines to LiveOak, on the interpreter and
both backends (x86-64 Linux, WebAssembly). The [LO-5 FSD](lo5-fsd.md)
specifies the language and maps each rule to its tests.

## Run with Docker

- **Course grading image** (`lo-testing/docker`): use
  [`p5-lo5-grading-contract.sh`](p5-lo5-grading-contract.sh).
  [`p5-grading-contract.sh`](p5-grading-contract.sh) is the autograder's
  regression contract and compiles as LO-4.
- **All bundled LO-5 tests in one command**: build
  [`docker/Dockerfile`](docker/Dockerfile).

Each file's header gives the commands.

## Build without Docker

Requirements: x86-64 Linux, plus

- OCaml 5.4.0, opam, and the packages in `liveoak.opam`
- Rust/Cargo, plus `rustup target add wasm32-unknown-unknown`
- Native: `cc`
- Wasm: `clang` with wasm32 support, and `wasm-ld`

In a Git checkout, run `git submodule update --init runtime`. The Gradescope
archive already includes `runtime/`.

From the repository root, build the compiler, both runtime archives, and
`wasmrun`:

```sh
eval "$(opam env)"
opam install . --deps-only
dune build --profile release -p liveoak @install

cargo build --locked --release --lib --manifest-path runtime/rust/Cargo.toml
cargo build --locked --release --lib --target wasm32-unknown-unknown \
  --manifest-path runtime/rust/Cargo.toml
cargo build --locked --release --manifest-path runtime/tools/wasmrun/Cargo.toml

export PATH="$PWD/_build/install/default/bin:$PWD/runtime/tools/wasmrun/target/release:$PATH"
export LO_NATIVE_RUNTIME_LIB="$PWD/runtime/rust/target/release/liblo_runtime.a"
export LO_RUNTIME_LIB="$PWD/runtime/rust/target/wasm32-unknown-unknown/release/liblo_runtime.a"
```

## Compile and run a program

Run these in the shell from [Build without Docker](#build-without-docker), or
in `docker run --rm -it liveoak-course:p5 bash`.

Example: `test_16_dining_philosophers.lo` with its input file. Expected
output: a deadlock report for left-fork-first, then each meal under
lower-fork-first, ending with `Everyone ate`. Exit status 0.

```sh
src=test/programs/LO-5/ValidPrograms/test_16_dining_philosophers.lo
input="${src%.lo}.input.txt"
out=/tmp/liveoak-example
mkdir -p "$out"
```

**Interpreter**

```sh
liveoakc interpret -lo5 "$src" < "$input"
echo "Exit status: $?"
```

**x86-64 Linux**

```sh
liveoakc native-compile -lo5 "$src" -runtime-lib "$LO_NATIVE_RUNTIME_LIB" \
  -o "$out/dining_philosophers" &&
  "$out/dining_philosophers" < "$input"
echo "Exit status: $?"
```

**WebAssembly**

```sh
liveoakc compile -lo5 "$src" -o "$out/dining_philosophers.o" &&
  wasm-ld --no-entry --export=lo_entry --allow-undefined \
    "$out/dining_philosophers.o" "$LO_RUNTIME_LIB" \
    -o "$out/dining_philosophers.wasm" &&
  wasmrun "$out/dining_philosophers.wasm" < "$input"
echo "Exit status: $?"
```

Exit status:

- Normal completion: `Main.main()`'s return value mod 256.
- Compile error: 1, with an `E_…` code on stderr.
- Null dispatch or generator protocol error: 102–105, with a diagnostic on
  stderr ([FSD table](lo5-fsd.md#5-dynamic-semantics)). Same status on every
  backend (Wasm: bundled `wasmrun` only).

## liveoakc reference

`liveoakc help` lists commands; `liveoakc COMMAND -help` shows a command's
options. Without `-lo5`, `liveoakc` accepts LO-4 only; put the flag after the
subcommand.

| Command | Use |
| --- | --- |
| `check FILE` | Parse and type-check. |
| `interpret FILE` | Run with the interpreter. |
| `loir FILE` | Print LOIR. |
| `native-asm FILE` | Print x86-64 assembly (GNU as, Intel syntax). |
| `native-compile FILE -runtime-lib ARCHIVE -o EXE` | Build an x86-64 executable. |
| `asm FILE` | Print Wasm assembly. |
| `compile FILE -o OBJ` | Build a relocatable Wasm object. |

Every command above accepts `-dump-after PASS` (repeatable; `all` dumps every
pass), `-dump-on-error`, and `-stop-after PASS`. Dumps go to stderr. `-g` on
`native-asm` and `native-compile` emits DWARF. The debugger does not support
generator types or suspended frames.

## Architecture

- `lib/frontend` and `lib/sema` produce a checked AST. `lib/interp`
  implements suspension with OCaml effects. The compiled path lowers through
  `lib/ir`, where the generator pass turns suspensions into heap-resident
  frames and resume functions shared by both backends. See the
  [backend notes](lib/backend/README.md).
- [P2 native design](p2_design.md), [P3 GC design](p3_design.md), and
  [P4 debugger design](p4_design.md) describe the earlier projects.
