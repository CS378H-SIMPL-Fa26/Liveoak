# Conformance runner

`lo_test_runner` runs the course conformance suite (`lo-testing`) against
`liveoakc` and reports, test by test and mode by mode, whether the compiler
did what each test's header demands.

## Quick start

From the repository root:

```sh
dune exec -- lo_test_runner --tests ../lo-testing --level LO-3 --mode check,interpret,native
```

`dune exec` builds `liveoakc` and the runner and puts both on PATH. One flag
is always required:

- `--tests DIR`: the suite root, the directory holding `LO-2/`, `LO-3/`, ...
  The repository's own programs live under `test/programs` in the same layout.

Wasm mode links against the archive `p1-grading-contract.sh` links
against: `rust/target/wasm32-unknown-unknown/release/liblo_runtime.a` under
`--runtime`, which defaults to the vendored `runtime/` directory, so after
`lo-build` (or `cargo build --release --lib --target wasm32-unknown-unknown`
in `runtime/rust`) nothing more is needed. Set `LO_RUNTIME_LIB` to link
against another archive, exactly as the contract does.

Native mode uses `rust/target/release/liblo_runtime.a` under the same runtime
root. Override it with `--native-runtime-lib FILE` or
`LO_NATIVE_RUNTIME_LIB`. Build the native archive with
`cargo build --release --lib` in `runtime/rust`.

## What has to be on PATH

Native mode automatically launches the course-based `liveoak-course` Docker
image on hosts other than x86-64 Linux, before checking local compiler/runtime
dependencies. Docker must be running. Initialize the runtime submodule before
the first run so a missing image can be built from `docker/Dockerfile` using
the repository root as its build context. Run from inside the Liveoak
repository. For the prebuilt LO-5 suite, see the
[top-level setup guide](../../SETUP.MD#build-the-docker-image). The compiler and
runtime build in temporary container directories, and results persist in the
host output directory. The host still needs OCaml dependencies to start the
runner through `dune exec`. All selected modes run in the container together.

`--docker` forces this behavior, `--no-docker` disables it, and
`--docker-image IMAGE` selects a compatible image. Explicit runtime archives
are mounted read-only and must match the selected target; default archives
are built inside the container. `--runtime` selects the runtime source root.

The runner finds its tools on PATH and never guesses at their locations:

| tool | needed for | where it comes from |
|---|---|---|
| `liveoakc` | every mode | this repository; `dune exec` adds it |
| `wasm-ld` | Wasm mode | LLVM's linker, from the `lld` package of your platform |
| `wasmrun` | Wasm mode | `cargo build --release` in `lo-runtime/tools/wasmrun`, then `target/release/` |
| `cc` | native mode | the system C compiler driver; it assembles and links the x86-64 program |

The runner checks the directories, the archive and the tools it needs for the
selected modes before starting, and exits 2 naming whatever is missing.

## GC verification

The existing `test/programs/LO-4/` cases include static strings and preamble
objects surviving collection (`test_8_static_roots`) and dead-root reclamation
with live call arguments (`test_9_pointer_liveness`). Run them with the same
runner.

For a deterministic 4 KiB Wasm heap with the real collector and heap verifier,
build the pinned runtime with `gc-stress` and select that archive:

```sh
cargo build --manifest-path runtime/rust/Cargo.toml --release --lib \
  --target wasm32-unknown-unknown --features gc-stress \
  --target-dir /tmp/liveoak-wasm-gc

LO_RUNTIME_LIB=/tmp/liveoak-wasm-gc/wasm32-unknown-unknown/release/liblo_runtime.a \
  dune exec -- lo_test_runner --tests test/programs --level LO-4 \
  --mode check,interpret,wasm --no-docker --no-tui --out test-outputs/wasm-gc
```

This requires the Wasm tools listed above and Rust's `wasm32-unknown-unknown`
target. For a separate checkout of the pinned runtime, change `--manifest-path`
and pass its root with `--runtime DIR`. The archive is built separately from
the default release runtime. Use LO-4 for this small-heap run: some LO-3 stress
programs deliberately retain live graphs larger than 4 KiB.

## What runs

The suite is laid out as `LO-<n>/<Category>/test_<k>[_<name>].lo`, and each
test's leading comment declares its contract: the return value of a valid
program, the error code an invalid program must be rejected with, or the exit
code and stderr text of a program that aborts at runtime. `--level` selects
levels and `--mode` selects modes; every selected test runs once per selected
mode, and each such run is one job. Older commands using `--mode compile`
still select `wasm`.

| mode | ValidPrograms | InvalidPrograms | RuntimeAbortPrograms |
|---|---|---|---|
| `check` | `liveoakc check` exits 0 | exits 1 and names the code on stderr | exits 0 |
| `interpret` | `liveoakc interpret` exits with the return value (mod 256) and prints the expected output | exits non-zero and names the code | exits with the abort code and writes the text |
| `native` | `liveoakc native-compile` links a native executable against the native runtime, then the runner executes it directly, judged as `interpret` | `liveoakc native-compile` exits non-zero and names the code; nothing is run | as `interpret`, using native exit codes |
| `wasm` | `liveoakc compile -o test.o`, then `wasm-ld` links it against the runtime and `wasmrun` runs it, judged as `interpret` | `liveoakc compile` exits non-zero and names the code; nothing is linked | as `interpret` |

The exit-1 rule for `check` is the grader's: a rejection with any other status
earns no credit. When the suite provides an input fixture it is fed to the
program's stdin, and an expected-output fixture must be matched byte for byte.
Every process is killed after `--timeout` seconds (default 10), which fails
the job. Jobs run `--jobs` at a time (default 4).

## Reading the report

One row per test:

```
  LO-2/Val  test_38                        ✔ 0.0s   ✘ 0.0s   ✘ 0.4s   interpret: exit 120, must be 38  |  compile: run: exit 120, must be 38
```

The label is the level and category, then the test's name, then one cell per
mode in `--mode` order with the job's time, then the modes that did not pass
with their reasons. On a terminal the columns are fitted to its width: names
and reasons are cut with an ellipsis, names first. The copy in `summary.txt`
is never cut. Modes that failed for the same reason are named together.
A reason names the step only when it is not the mode itself, so
`compile: run: exit 120` is the compile job's run step.

| glyph | verdict |
|---|---|
| ✔ | passed |
| ✘ | failed: the program did not behave as declared |
| ! | error: the job could not be judged, for instance `liveoakc` has no such subcommand, or nothing ran |
| ⏱ | timed out |
| – | skipped: cancelled from the live view |

The summary counts jobs, then passes per mode. The runner exits 1 if any job
failed and 0 otherwise; errors alone do not fail the run. `--verbose` lists
every failure after the summary.

## The live view

With stdout on a terminal, and without `--no-tui`, the table is drawn live,
split by ruled headings into finished, running and pending tests, and stays
open after the run for browsing. Keys:

| key | action |
|---|---|
| ↑ ↓, PgUp PgDn | select a test; this turns following off |
| f | follow the running tests again |
| Enter | open the selected test's window: its contract, its results folder, then for each mode the verdict and every step's command, exit, stdout and stderr; a program's stdout is shown as a diff against `expected.out` when the test has one |
| Esc, q | close the window, or at the table quit; the report is printed on the way out |
| Ctrl-C | quit from anywhere |

Quitting mid-run kills the jobs in flight; they are reported as skipped.

## The output directory

`--out DIR` names it (default `test-outputs/` under the current directory).
It is wiped at the start of every run, and the runner refuses to wipe a
directory that is not a previous run's.

```
test-outputs/
  run.sexp                       when, the configuration, the command line of every step
  summary.txt                    the report, uncoloured
  failures.txt                   one entry per failed job: test [mode]: reason, and its folder
  LO-3/ValidPrograms/test_7/
    test_7.lo                    copy of the program
    input.txt, expected.out      copies of the fixtures, when the suite has them
    test.sexp                    the parsed test: level, category contract, fixtures
    check.result.sexp            per mode: verdict, seconds, and each step's exit, stdout, stderr
    interpret.result.sexp
    native.result.sexp
    wasm.result.sexp
    test_7.wasm                  the linked module, from Wasm mode
```

## Flags

| flag | meaning |
|---|---|
| `--tests DIR` | suite root (required) |
| `--runtime DIR` | runtime root holding the crate (default `runtime`, the vendored copy) |
| `--native-runtime-lib FILE` | native runtime archive (default `<runtime>/rust/target/release/liblo_runtime.a`) |
| `--out DIR` | output directory, wiped each run (default `test-outputs`) |
| `--mode LIST` | `check`, `interpret`, `native`, `wasm`, comma separated (default all) |
| `--level LIST` | `LO-2`, `LO-3`, `LO-4`, `LO-5`, comma separated (default all); LO-5 passes `-lo5` to every `liveoakc` step |
| `--jobs N` | concurrent jobs (default 4) |
| `--timeout SECONDS` | per process (default 10) |
| `--verbose` | list each failure's reason after the summary |
| `--no-tui` | no live view; print the report at the end |
| `--docker` | force course-based AMD64 Docker execution |
| `--no-docker` | disable automatic Docker execution |
| `--docker-image IMAGE` | container image (default `liveoak-course`) |

## Where things are

- `cli.ml`: the command; builds the configuration, loads the suite, submits
  the jobs, runs the live view or waits, prints the report.
- `config/`: the settings record and its validation, and the constants (tool
  names, link flags, file names, widths).
- `layout/`: the suite on disk, one module per level of the tree, producing
  `Lo_testcase.t` values whose `Category` is the contract; and the output
  directory.
- `job/`: one test in one mode: its steps, the verdict from what ran, and the
  result file.
- `event_loop_core/`: running jobs under Lwt, a handle per job and a scheduler
  with a pool of `--jobs` slots.
- `ui/`: the report and the live view.
