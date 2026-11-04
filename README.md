# LiveOak

Group 1: Ravi Tej Guntuku, Arnav Jain, Emily Liang, Abhinav Peri, Oleg Pittman, Noah Schell

## Install

The course runtime is the `lo-runtime` submodule at `runtime`; clone with
`--recursive`, or run `git submodule update --init` in an existing checkout.
Then run these commands from the repository root in an opam switch using OCaml
5.4.0 (the version required by `dune-project`):

```sh
opam install . --deps-only
eval "$(opam env)"
dune build bin/main.exe
```

The dependency installation uses the selected switch; it does not create a
project switch. To build and use the conformance runner as well, install its
additional dependencies, which are not declared in the package metadata:

```sh
opam install lwt lambda-term zed ppx_sexp_conv ppx_compare ppx_enumerate
dune build
```

Without those dependencies, plain `dune build` can fail with
`liveoak_test_runner ... hidden (optional with unavailable dependencies)`.
The explicit compiler target above does not require the runner.

Alternatively, `nix develop` (or direnv via `.envrc`) provides the development
shell, including the runner dependencies and Wasm tools. Its `lo-runtime`
input uses GitHub SSH and requires access to that repository.

Once the project is building, see `test/conformance/README.md` for a useful 
test runner.

## LO-5 generators

Use `-lo5` to enable `gen` and `yield`:

```sh
dune exec -- liveoakc interpret -lo5 test/examples/lo5/range_sum.lo
# Returns exit code 10 (the sum), as specified by this example.
dune exec -- liveoakc interpret -lo5 test/examples/lo5/running_total.lo
# Returns exit code 8.
dune runtest
```

Calling a `gen T` method creates a lazy generator. `next()` runs until its next
`yield`; `done()` reports completion without running the body. The first resume
that runs off the end returns T's default and sets `done()` to true. Another
resume aborts with exit 103. `gen (S) T` also supports `send(value)` and
`x = yield value;`; `next()` supplies S's default. Sending before the first
`next()` aborts with 105, and resuming a running generator aborts with 104.
Null generator receivers abort with 102.

The interpreter uses OCaml 5 deep effect handlers and one-shot continuations.
A suspended continuation retains its receiver, arguments, locals, and control
position; completion drops it so those references can be collected by OCaml.
Nested generators have separate handlers.

WASM compilation supports the same protocol. `Wasm.Generator` splits the body
into states at yields, branches, and loop edges. The original method becomes a
lazy factory that allocates one object; a separate resume function dispatches
its saved state. The object holds its receiver, arguments, and locals, with
reference fields listed in its GC descriptor. Completion clears those references.
Resuming allocates no managed objects except those required by the source body.
This lowering uses the existing WASM emitter directly. Native generator code
generation remains unsupported and reports a diagnostic.

To compile and run generators, use `liveoakc compile -lo5` with the WASM linking
commands below. Rebuild both the runtime and `wasmrun` from this checkout: the
runtime exports generator abort helpers and the host maps their traps to 103–105.
See [the WASM generator tests](test/generators/README.md) for a repeatable
interpreter/WASM comparison and GC stress run.
Tests cover lazy effects, loops, recursion, dispatch, variance, nested generators,
protocol errors, and long resumption sequences.

## Course Docker environment

From a working host OCaml installation, native tests automatically use Docker
on macOS and ARM hosts:

```sh
dune exec -- lo_test_runner --tests ../lo-testing --level LO-3,LO-4 --mode native --no-tui
```

Start Docker first. LO-Runner builds `liveoak-course` if it is missing, builds
the current source and runtime inside it, and saves results to the host's
`test-outputs/` (or `--out`). Use `--docker` to force this on x86-64 Linux,
`--no-docker` to run locally, or `--docker-image IMAGE` for another compatible
image. Explicit runtime archives must already target Linux/AMD64; otherwise
the runner builds the runtime automatically. Run from inside this repository.
The whole selected mode list runs inside Docker when native mode triggers it.

`docker/Dockerfile` includes the course environment from
`lo-testing/docker/Dockerfile`, followed by the OCaml 5.4.0 compiler and
LO-Runner dependencies. Build and run from the Liveoak repository root:

```sh
docker build --platform=linux/amd64 -t liveoak-course docker/
docker run --rm -it --platform=linux/amd64 \
  -v "$PWD":/work \
  -v "$PWD/../lo-testing":/suite:ro \
  --mount type=volume,src=liveoak-course-build,dst=/work/_build,volume-nocopy \
  --mount type=volume,src=liveoak-course-runtime,dst=/work/runtime/rust/target,volume-nocopy \
  liveoak-course bash -c '
    cargo build --manifest-path runtime/rust/Cargo.toml --release --lib &&
    dune build @install &&
    dune exec -- lo_test_runner \
      --tests /suite --level LO-3,LO-4 --mode native \
      --native-runtime-lib runtime/rust/target/release/liblo_runtime.a \
      --no-tui
  '
```

The named volumes keep Linux build artifacts separate from macOS artifacts
and the host Dune build lock. On Apple Silicon, enable Docker Desktop's
Rosetta emulation. Use `--tests /work/test/programs` for repository regression
tests. The course image build needs access to the `WASMRUN_GIT` repository;
an accessible course-provided mirror can be selected with
`--build-arg WASMRUN_GIT=URL`. Do not put credentials in that URL.

## Architecture

- `lib/support/`: library `liveoak_support`, the kernel every layer sees;
  depends on nothing in this project.
  - `pass`: named-pass framework (`--dump-after` / `--dump-on-error` /
    `--stop-after`).
  - `diag` / `error_code`: diagnostics carrying the official conformance
    error codes; exceptions inside the libraries, `result` at the boundary.
  - `sexp`: s-expression builder every IR `dump` renders through.
  - `loc`, `nonempty`.
- `lib/frontend/`: library `liveoak_frontend`; depends on `support` only.
  Text in, surface `Ast` out.
  - `lexer`; pull-based (tokens on demand), line-only locations,
    `peek`/`peek2` lookahead.
  - `parser`: recursive descent; produces the surface `Ast` for the LO-4
    program shape, a sequence of classes with inheritance. Programs from earlier levels are
    written as an `int main()` inside `class Main`.
  - `ast`: surface AST; `ast_printer` renders its s-expression dump.
  - `pretty`: re-emits class-shaped LO source, including inheritance,
    for round-trip checking through the parser.
- `lib/sema/`: library `liveoak_sema`; depends on `support` and `frontend`
  (for `Ast`), never on the lexer or parser. One module per phase of the
  error-code taxonomy.
  - `wellformed`: the well-formedness phase (`Ast -> Ast`).
  - `inherit`: the inheritance-check phase (`Ast -> Ast`): parents exist and
    form a forest, no field shadowing, invariant overrides, constructor
    sections in inheriting classes, and every `super` form has a target.
  - `resolve` / `symtab`: name resolution (`Ast -> Ast * Symtab.t`).
  - `typecheck` / `typed_ast`: type checking (`Ast * Symtab.t -> Typed_ast`).
    The typed tree carries a type on every expression, a frame slot on every
    variable, monomorphic operators, and per-method hoisted locals; the
    symbol table is consumed here.
  - `entrypoint`: verifies `Main` declares `int main()` and has a
    zero-argument constructor.
- `lib/ir/`: library `liveoak_ir`; `Layout` computes the shared execution
  structure from the checked typed AST. Each class has its ancestor chain,
  effective fields in index order, vtable in slot order, and declared method
  and constructor bodies. Parents are processed first regardless of source
  order. Overrides replace an inherited slot; new methods append. The pass
  returns the unchanged typed AST together with the layout. Body lookup and
  entry-point references are also available through this table. Target byte
  offsets and object sizes belong to the backend ABI, not this pass.
- `lib/interp/`: library `liveoak_interp`; executes the checked program
  with a tree-walking interpreter, using `Layout` for field allocation,
  subtype checks, virtual dispatch, body lookup, and the entry point. Each call gets a fresh slot-indexed frame,
  while statement execution propagates normal, break, and return control flow.
- `lib/backend/`: library `liveoak_backend`, with qualified target namespaces.
  - `wasm/`: `Wasm.Emit.program` lowers the checked AST and class layout
    to `Wasm.Assembly.t`. `Assembly` describes and formats relocatable Wasm
    objects; `Frame`, `Abi_constants`, and `Skeleton` supply frame handling,
    runtime layouts, and shared declarations/helpers.
  - `native/`: `Native.program` lowers LOIR to Intel-syntax x86-64 assembly.
    `Register` and `X86` provide typed register views and assembly emission;
    `Abi` defines native conventions; `Frame` assigns stack homes; `Support`
    emits static data and runtime adapters; `Emit` lowers LOIR functions.
    Scalar and pointer allocation use linear scan; GC safepoints synchronize
    pointer registers with shadow-stack roots. Calls follow System V AMD64 conventions.
  See `lib/backend/README.md` for module boundaries and runtime contracts.
- `bin/main.ml`: the `liveoakc` CLI (`Core.Command`); the only place the
  whole pipeline is assembled. The conformance runner also uses external
  libraries, including Lwt and lambda-term.
- `test/`: cram tests + corpus (`examples/lo0` through `examples/lo4`, each
  with an `-errors` sibling) and unit-test binaries for the lexer, the pass
  framework, and name resolution. Earlier-level examples are wrapped in
  `class Main`.

## Usage

```
dune exec liveoakc -- <command> [FILE]          # FILE omitted or '-' = stdin

lex        dump tokens, one LINE<TAB>TOKEN per line
parse      print the AST as s-expressions
print      pretty-print back to LO source
roundtrip  parse -> print -> parse; silent iff ASTs match
check      run the pipeline (parse, wellformed, inherit, resolve, typecheck,
           entrypoint, layout)

           [-dump-after PASS ...] [-dump-on-error] [-stop-after PASS]
interpret  run the pipeline and execute the checked LO-4 program
           [-dump-after PASS ...] [-dump-on-error] [-stop-after PASS]
asm        run the pipeline and print WebAssembly assembly (.s) for clang
compile    as asm, then assemble with clang: -o FILE names the relocatable
           object
loir       lower the checked program and print three-address LOIR
native-asm emit Intel-syntax x86-64 assembly
native-compile  assemble and link a native executable; requires -o FILE and
                -runtime-lib FILE
```

The CLI is built on `Core.Command` (see `bin/main.ml`); `liveoakc help`
lists everything. The pipeline flags also apply to `asm` and `compile`;
`-dump-after all` dumps every stage to stderr, while assembly goes to stdout.
For example, inspect a four-level inheritance program:

```sh
dune exec liveoakc -- asm -dump-after all \
  test/programs/LO-4/ValidPrograms/test_2_hierarchy_dispatch.lo \
  2>&1 | less
```

Inside the course's x86-64 Linux container, a native executable can be built
against the native runtime archive with:

```sh
dune exec liveoakc -- native-compile program.lo -o program \
  -runtime-lib runtime/rust/target/release/liblo_runtime.a
```

For `interpret`, the program's signed 32-bit result is passed to the host as
the process exit status (so the operating system may expose only its low eight
bits). Runtime aborts print their specified message to stderr.

Other exit codes: `0` ok, `1` compile error (diagnostic on stderr as
`file:line: error[E_CODE]: message`) or bad command line, `2` unreadable
input.

## The WebAssembly back end

`liveoakc compile` emits the program as one relocatable `wasm32-unknown-unknown`
object with unresolved references to the runtime's entry points; `clang` (on
PATH, with the WebAssembly target) does the encoding. The dev shell (`nix
develop`, or direnv) provides `clang`, `wasm-ld`, `cargo` with the wasm32
target, and `wasmrun`, the course host harness, built from `lo-runtime`'s
flake. Build the runtime archive once from the submodule's crate:

```sh
( cd runtime/rust && cargo build --release --lib --target wasm32-unknown-unknown )
# -> runtime/rust/target/wasm32-unknown-unknown/release/liblo_runtime.a,
#    the runner's and the grading contract's default
```

Then link a compiled object against it and run it under the host:

```sh
dune exec liveoakc -- compile prog.lo -o prog.o
wasm-ld --no-entry --export=lo_entry --allow-undefined \
  prog.o runtime/rust/target/wasm32-unknown-unknown/release/liblo_runtime.a \
  -o prog.wasm
wasmrun prog.wasm            # exits with Main.main's return value
```

`test/conformance/README.md` describes `lo_test_runner`, which drives exactly
this pipeline over the course suite; `test/programs/` holds this repository's
own programs in the suite's layout (`--tests test/programs`), among them a
collector stress test.

What the generated code looks like, following the runtime ABI on wasm32:

- Every LO value is an `i32`; object references are offsets into linear
  memory and `null` is 0. Objects carry the 12-byte header; fields follow at
  4-byte strides. Each class gets a name, its pointer-field offsets, a vtable
  with inherited slots preserved, overrides replacing their implementations,
  and new methods appended in declaration order. These and the 32-byte
  descriptor are emitted in `.rodata`.
- Virtual method calls evaluate the receiver, then the actuals, then check the
  receiver for null (`lo_abort_null_receiver`) and dispatch through the
  receiver's descriptor with `call_indirect`. Constructors and the runtime
  are called directly, as are `super` method calls. `new` allocates with
  `lo_alloc` and runs the constructor, which first stores `LO_EMPTY_STRING`
  into all effective String fields (including inherited fields), then runs
  constructor delegation and its body.
- Every function registers a shadow-stack frame (`lo_push_frame`) carved from
  the linker's `__stack_pointer` stack. Pointer-typed variables live only in
  the frame's roots, so the collector sees and updates them; scalars live in
  wasm locals. When a pointer would otherwise sit on the operand stack while
  a later operand may collect, the operands are parked in the frame's
  temporary roots until all are computed. Pointer stores into fields go
  through `lo_gc_write_barrier`.
- `in`, `out` and `err` are static `Input`/`Output` objects in `.data`; the
  preamble methods are ordinary vtable entries whose bodies call the
  `lo_read_*`/`lo_print_*` entry points. Each print passes the receiver's stream
  selector so `out` writes stdout and `err` writes stderr.
- `&` and `|` short-circuit; `/` and `%` are total, via `lo.idiv`/`lo.imod`.

## Developing

```
dune build            # build everything
dune runtest          # cram + unit tests
dune promote          # accept updated cram goldens after reviewing the diff
dune fmt              # ocamlformat
```

Adding a valid program under a `test/examples/lo<N>/` directory automatically
extends that level's round-trip loop; error cases live in
`test/examples/lo<N>-errors/` with goldens in the corresponding cram tests, including `test/errors.t`
and `test/lo4_inherit.t`.
