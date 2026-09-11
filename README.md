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
  - `resolve` / `symtab`: name resolution (`Ast -> Ast * Symtab.t`).
  - `typecheck` / `typed_ast`: type checking (`Ast * Symtab.t -> Typed_ast`).
    The typed tree carries a type on every expression, a frame slot on every
    variable, monomorphic operators, and per-method hoisted locals; the
    symbol table is consumed here.
- `lib/interp/`: library `liveoak_interp`; executes the checked `Typed_ast`
  with a tree-walking interpreter. Each call gets a fresh slot-indexed frame,
  while statement execution propagates normal, break, and return control flow.
- `bin/main.ml`: the `liveoakc` CLI (`Core.Command`); the only place the
  whole pipeline is assembled, and the only code with dependencies beyond
  the stdlib.
- `test/`: cram tests + corpus (`examples/lo0` through `examples/lo3`, each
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
check      run the pipeline (parse, wellformed, resolve, typecheck, entrypoint)
           [-dump-after PASS ...] [-dump-on-error] [-stop-after PASS]
interpret  run the pipeline and execute the checked program (LO-3 execution
           is not implemented yet)
           [-dump-after PASS ...] [-dump-on-error] [-stop-after PASS]
```

The CLI is built on `Core.Command` (see `bin/main.ml`); `liveoakc help`
lists everything.

For `interpret`, the program's signed 32-bit result is passed to the host as
the process exit status (so the operating system may expose only its low eight
bits). Runtime aborts print their specified message to stderr.

Other exit codes: `0` ok, `1` compile error (diagnostic on stderr as
`file:line: error[E_CODE]: message`) or bad command line, `2` unreadable
input.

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
