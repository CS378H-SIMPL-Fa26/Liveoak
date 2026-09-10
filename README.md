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
  - `parser`: recursive descent; produces the surface `Ast`.
  - `ast`: surface AST, s-expression `dump`, `erase_locs`.
  - `pretty`: re-emits valid LO0 source (round-trips through the parser).
- `lib/sema/`: library `liveoak_sema`; depends on `support` and `frontend`
  (for `Ast`), never on the lexer or parser. One module per phase of the
  error-code taxonomy.
  - `wellformed`: the well-formedness phase (`Ast -> Ast`).
  - `resolve` / `symtab`: name resolution (`Ast -> Ast * Symtab.t`).
  - `typecheck` / `typed_ast`: type checking (`Ast * Symtab.t -> Typed_ast`).
    The typed tree carries a type on every expression, a frame slot on every
    variable, monomorphic operators, and per-method hoisted locals; the
    symbol table is consumed here.
- `bin/main.ml`: the `liveoakc` CLI; the only place the whole pipeline is
  assembled.
- `test/`: cram tests + corpus (`examples/lo0`, `examples/lo0-errors`) and a
  unit-test binary for lexer edge cases. Will be ripped out and rewritten as we support LO-2 and above.

Thought is pipeline stages get separate AST modules (nanopass-style).

## Usage

```
dune exec liveoakc -- <command> [FILE]     # FILE omitted or '-' = stdin

lex        dump tokens, one LINE<TAB>TOKEN per line
parse      print the AST as s-expressions
print      pretty-print back to LO0 source
roundtrip  parse -> print -> parse; silent iff ASTs match
check      run the pipeline (parse, well-formedness, name resolution)
           [--dump-after=PASS ...] [--stop-after=PASS]
asm        emit LLVM-style Wasm assembly (.s) for Clang
```

Exit codes: `0` ok, `1` compile error (diagnostic on stderr as
`file:line: error[E_CODE]: message`), `2` usage.

## Assembling WebAssembly

Use the course image from `../lo-testing/docker/Dockerfile`; it includes Clang
with the Wasm target and `wasm-ld`. From this repository:

```sh
docker build --platform=linux/amd64 -t cs378h:latest ../lo-testing/docker/
dune exec liveoakc -- asm path/to/program.lo > student.s
docker run --rm --platform=linux/amd64 -v "$PWD":/work cs378h:latest \
  clang --target=wasm32-unknown-unknown -c student.s -o student.o
```

With the Wasm runtime archive available at `liblo_runtime.a` in the mounted
directory, link the object:

```sh
docker run --rm --platform=linux/amd64 -v "$PWD":/work cs378h:latest \
  wasm-ld --no-entry --export=lo_entry --allow-undefined \
  student.o liblo_runtime.a -o program.wasm
```

`Wasm.to_string` and `Wasm.write` emit assembly text. Clang supplies the object
encoding and relocation records; the compiler no longer encodes those itself.
String literals use UTF-8 byte data and call `lo_string_new`. The runtime's
string stubs must be implemented to execute them, and generated GC root
tracking is still pending.

## Developing

```
dune build            # build everything
dune runtest          # cram + unit tests
dune promote          # accept updated cram goldens after reviewing the diff
dune fmt              # ocamlformat
```

Adding a valid program under `test/examples/lo0/` automatically extends the
round-trip test; error cases live in `test/examples/lo0-errors/` with goldens
in `test/errors.t`. We will revisit after parsing LO-2.
