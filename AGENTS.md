# AGENTS.md

This file gives coding agents repository-specific guidance. It applies to the
entire repository unless a more specific `AGENTS.md` exists in a subdirectory.

## Project overview

LiveOak is an OCaml compiler project built with Dune. The compiler is organized
as a sequence of explicit passes, with the command-line pipeline assembled in
`bin/main.ml`.

- `lib/support/` contains dependency-free infrastructure shared by all passes:
  locations, diagnostics, error codes, non-empty lists, and the pass framework.
- `lib/frontend/` contains the lexer, parser, surface AST, AST printer,
  pretty-printer, string handling, and well-formedness checks.
- `bin/` contains the `liveoakc` CLI.
- `test/` contains cram tests, unit tests, and valid/error example programs for
  the LO language levels.

Keep dependencies flowing from higher-level components toward lower-level ones:
`bin` may depend on `frontend` and `support`; `frontend` may depend on `support`;
`support` must not depend on other project libraries.

## Build and test commands

Run commands from the repository root.

```sh
opam install . --deps-only  # install the pinned OCaml/Dune dependencies
dune build                  # build all targets
dune runtest                # run cram and unit tests
dune fmt                    # check/apply OCaml formatting
dune promote                # accept changed cram output after reviewing it
```

Use `dune exec liveoakc -- <command> [FILE]` to exercise the CLI. Useful
commands are `lex`, `parse`, `print`, `roundtrip`, and `check`.

Before handing off a code change, run the narrowest relevant test first, then
`dune runtest` when practical. Run `dune fmt` for OCaml changes. Do not promote
test output unless the behavior change is intentional and the diff has been
reviewed.

## Implementation conventions

- Follow the existing `.ocamlformat` configuration and nearby OCaml style.
- Keep public types and signatures in `.mli` files when the surrounding module
  does so. Avoid exposing implementation details unnecessarily.
- Preserve source locations (`Loc.t`) through frontend transformations so that
  diagnostics continue to point to the correct line.
- Report language errors through `Diag` with the appropriate official
  conformance error code. Do not replace expected compiler diagnostics with
  generic exceptions or ad hoc stderr output inside libraries.
- Implement compiler stages as named passes using the existing `Pass`
  framework when they belong in the pipeline. Assemble the complete pipeline
  only in `bin/main.ml`.
- Maintain the library dependency boundaries described above; in particular,
  keep `lib/support/` project-independent.
- Prefer small, exhaustive pattern matches over catch-all cases for ASTs and
  tokens, so additions cause useful compiler warnings or errors.
- Keep pretty-printed output parseable. Changes to parsing or printing should
  preserve the location-erased AST under the `roundtrip` command unless a
  deliberate language change requires updating both sides.

## Language specification

`docs/language/LO-language-reference.pdf` is the authoritative specification.
Before changing syntax, semantics, diagnostics, the runtime ABI, or a back end,
use `docs/language/README.md` to find and read only the relevant derived section.
The files under `docs/language/extracted/` are search and navigation aids. If
they conflict with the PDF, follow the PDF. Preserve its official production
numbers and error-code assignments.

## Tests and fixtures

- Add valid language examples under the matching `test/examples/loN/`
  directory.
- Add invalid examples under `test/examples/loN-errors/` and update the
  corresponding cram golden output.
- Add focused lexer or pass-framework edge cases to `test/unit/` when a unit
  test communicates the behavior more clearly than a corpus fixture.
- Extend the existing cram files for CLI behavior instead of creating bespoke
  shell scripts.
- When fixing a bug, include a regression test that fails without the fix.

Generated files and build artifacts, including `_build/`, the generated
`liveoak.opam`, and `docs/language/extracted/`, should not be edited directly.
Package metadata belongs in `dune-project`; regenerate the language-reference
text with `docs/language/extract-reference.swift`.

## Change discipline

Keep changes scoped to the requested behavior. Preserve unrelated worktree
changes, avoid broad mechanical rewrites, and do not weaken tests merely to make
them pass. If expected language behavior or an error-code assignment is unclear,
inspect the existing fixtures and diagnostics before choosing a convention.
