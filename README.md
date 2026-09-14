# LiveOak

## Install

Run `opam install . --deps-only` to get the exact OCaml/compiler switch

## Layout (WIP)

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
  - `parser`: recursive descent; produces the surface `Ast` for the LO-3
    program shape, a sequence of classes. Programs from earlier levels are
    written as an `int main()` inside `class Main`.
  - `ast`: surface AST, s-expression `dump`, `erase_locs`.
  - `pretty`: re-emits valid LO0 source (round-trips through the parser).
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
- `lib/interp/`: library `liveoak_interp`; executes the checked `Typed_ast`
  with a tree-walking interpreter. Each call gets a fresh slot-indexed frame,
  while statement execution propagates normal, break, and return control flow.
- `lib/backend/`: library `liveoak_backend`.
  - `wasm`: what a program is assembled from, knowing nothing of LO:
    `Func`, `Data`, `Decl`, and `Assembly` (one relocatable object), each
    printing itself in LLVM's wasm32 syntax. A function's `Body` is the
    assembly text, one instruction per line, with combinators only for the
    brackets of structured control. `lib/backend/README.md` maps every
    instruction emitted to its production in the WebAssembly specification.
  - `emit`: `Emit.program` lowers the checked `Typed_ast` and its `Layout`
    to a `Wasm.Assembly.t`, per the runtime ABI (see below). It has one
    function per nonterminal of the typed tree, in the tree's order —
    `expr`, `call`, `stmt`/`block`, `method_`, `constructor`, `class_`,
    `program` — each returning that level's wasm value. Everything else is
    a helper they draw on. `frame` assigns variables places numbered by the
    typed tree's slots and allocates unnamed intermediates as emission
    advances an immutable count. The final claimed counts size the frame and
    temporary locals when the prologue and epilogue are added. `literals`
    is the data section for the strings the tree contains, each at a
    symbol computed from its bytes. `abi_constants` is the layout
    and symbols the runtime ABI fixes; `skeleton` is what every object is
    built on — the helper functions, the pre-bound `in`/`out`/`err`, and
    the runtime's declarations — as an `Assembly.t` the program's classes
    are appended to.
  Printing is the model's; the CLI prints and hands the text to clang.
- `bin/main.ml`: the `liveoakc` CLI (`Core.Command`); the only place the
  whole pipeline is assembled, and the only code with dependencies beyond
  the stdlib.
- `test/`: cram tests + corpus (`examples/lo0` through `examples/lo4`, each
  with an `-errors` sibling) and unit-test binaries for the lexer, the pass
  framework, and name resolution. Earlier-level examples are wrapped in
  `class Main`.

Thought is pipeline stages get separate AST modules (nanopass-style).

## Usage

```
dune exec liveoakc -- <command> [FILE]          # FILE omitted or '-' = stdin

lex        dump tokens, one LINE<TAB>TOKEN per line
parse      print the AST as s-expressions
print      pretty-print back to LO source
roundtrip  parse -> print -> parse; silent iff ASTs match
check      run the pipeline (parse, wellformed, inherit, resolve, typecheck,
           entrypoint)

           [-dump-after PASS ...] [-dump-on-error] [-stop-after PASS]
interpret  run the pipeline and execute the checked LO-3 program
           [-dump-after PASS ...] [-dump-on-error] [-stop-after PASS]
asm        run the pipeline and print WebAssembly assembly (.s) for clang
compile    as asm, then assemble with clang: -o FILE names the relocatable
           object
```

The CLI is built on `Core.Command` (see `bin/main.ml`); `liveoakc help`
lists everything.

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
flake. Build the runtime archive once from the vendored crate:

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
  in method-declaration order, and the 32-byte descriptor, all in `.rodata`.
- Method calls evaluate the receiver, then the actuals, then check the
  receiver for null (`lo_abort_null_receiver`) and dispatch through the
  receiver's descriptor with `call_indirect`. Constructors and the runtime
  are called directly. `new` allocates with `lo_alloc` and runs the constructor,
  which first stores `LO_EMPTY_STRING` into its class's String fields.
- Every function registers a shadow-stack frame (`lo_push_frame`) carved from
  the linker's `__stack_pointer` stack. Pointer-typed variables live only in
  the frame's roots, so the collector sees and updates them; scalars live in
  wasm locals. When a pointer would otherwise sit on the operand stack while
  a later operand may collect, the operands are parked in the frame's
  temporary roots until all are computed. Pointer stores into fields go
  through `lo_gc_write_barrier`.
- `in`, `out` and `err` are static `Input`/`Output` objects in `.data`; the
  preamble methods are ordinary vtable entries whose bodies call the
  `lo_read_*`/`lo_print_*` entry points. `err` prints through the host's
  `host_write_stderr` import (the harness only surfaces that buffer when the
  program traps).
- `&` and `|` short-circuit; `/` and `%` are total, via `lo.idiv`/`lo.imod`.

`runtime/rust` is the course runtime's Rust crate, vendored from `lo-runtime`
at a0452ad (with the string operations implemented), and `runtime/runtime-abi.md`
its ABI; `lo-build` in `p1-grading-contract.sh` builds the crate's wasm32
archive, and `lo-compile` links against it.

## Developing

```
dune build            # build everything
dune runtest          # cram + unit tests
dune promote          # accept updated cram goldens after reviewing the diff
dune fmt              # ocamlformat
```

Adding a valid program under a `test/examples/lo<N>/` directory automatically
extends that level's round-trip loop; error cases live in
`test/examples/lo<N>-errors/` with goldens in `test/errors.t`.
