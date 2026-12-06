# LiveOak setup

## Build the Docker image

From the repository root, initialize the runtime submodule to the pinned
revision and build the Linux/AMD64 image under the `:p5` tag. For an
extracted submission, use the bundled `runtime/` sources and skip the Git
command.

```sh
git submodule update --init runtime
docker build --platform=linux/amd64 -f docker/Dockerfile -t liveoak-course:p5 .
```

The image builds `liveoakc`, `lo_test_runner`, both runtime archives, and
`wasmrun`. The archives and host use the same runtime sources, so their
Wasm import ABI matches. Rebuild the image after changing compiler code,
runtime sources, or the test suite.

Run the image as shown in the [README](README.md). To keep the full test
report on the host, mount a results directory:

```sh
mkdir -p test-outputs
docker run --rm --platform=linux/amd64 \
  -v "$PWD/test-outputs:/results" liveoak-course:p5
```

The report is written to `test-outputs/p5/summary.txt`. The image also
contains the compiler and tools for compiling individual programs in an
interactive shell.

### Replace the old image

After the `:p5` run passes all four modes, remove the old `:latest` tag if
it exists and assign it to the verified build:

```sh
if docker image inspect liveoak-course:latest >/dev/null 2>&1; then
  docker image rm liveoak-course:latest
fi &&
  docker image tag liveoak-course:p5 liveoak-course:latest
```

Both tags now select the verified build. You can use
`docker run --rm --platform=linux/amd64 liveoak-course` for subsequent runs.

## Build and test without Docker

### Build the compiler

Run from the repository or extracted submission root in an **x86-64 Linux**
environment. On ARM, use a Linux/AMD64 Docker container or an x86-64 Linux VM.
Check that `uname -m` reports `x86_64`. The compiler needs OCaml 5.4.0, opam,
and the dependencies in `liveoak.opam`. For native code you also need `cc`;
for Wasm you need LLVM's `clang` with the Wasm target and `wasm-ld`. Both
targets use Rust/Cargo to build their runtime.

In an existing OCaml 5.4.0 opam switch:

```sh
eval "$(opam env)"
opam install . --deps-only
lo_build="$(mktemp -d /var/tmp/liveoak-build.XXXXXX)"
dune build --build-dir "$lo_build" --profile release -p liveoak @install
export PATH="$lo_build/install/default/bin:$PATH"
liveoakc help
```

Use the same shell for the commands below. The build directory is on the
Linux filesystem so Dune can use its socket even with a bind-mounted checkout.

### Build and configure the runtime

Use the runtime included in the submission's `runtime/` directory. In a Git
checkout, run `git submodule update --init runtime` to initialize the pinned
revision. Set the runtime source path:

```sh
runtime_src="$PWD/runtime"
```

If the submodule checkout has local changes, you can extract the pinned
sources into the build directory:

```sh
runtime_rev="$(git rev-parse HEAD:runtime)"
mkdir -p "$lo_build/runtime-src"
git -C runtime archive "$runtime_rev" rust tools/wasmrun | tar -xf - -C "$lo_build/runtime-src"
runtime_src="$lo_build/runtime-src"
```

Build the two target archives and the matching Wasm host:

```sh
cargo build --locked --release --lib \
  --manifest-path "$runtime_src/rust/Cargo.toml" \
  --target-dir "$lo_build/runtime"
native_runtime="$lo_build/runtime/release/liblo_runtime.a"

rustup target add wasm32-unknown-unknown
cargo build --locked --release --lib --target wasm32-unknown-unknown \
  --manifest-path "$runtime_src/rust/Cargo.toml" \
  --target-dir "$lo_build/runtime"
wasm_runtime="$lo_build/runtime/wasm32-unknown-unknown/release/liblo_runtime.a"

# Build the Wasm host from the same runtime revision so its imports match.
cargo build --locked --release \
  --manifest-path "$runtime_src/tools/wasmrun/Cargo.toml" \
  --target-dir "$lo_build/host"
export PATH="$lo_build/host/release:$PATH"
export LO_NATIVE_RUNTIME_LIB="$native_runtime" LO_RUNTIME_LIB="$wasm_runtime"
```

The normal runtime build uses a 16 MiB heap. Set the native heap size in bytes
with `LO_HEAP_SIZE`, for example `LO_HEAP_SIZE=65536 ./program`. For a
deliberately small Wasm heap, build a separate archive with Cargo's
`--features gc-stress` and link it in place of the normal archive. See the
[runtime ABI](runtime/runtime-abi.md) and
[conformance runner guide](test/conformance/README.md) for GC configuration.

### Run the suite without Docker

The tests are bundled in [`test/programs/LO-5`](test/programs/LO-5/). Install
the runner dependencies in the same opam switch as the compiler. Dune can
skip this optional executable during the compiler build. Using its explicit
target below builds it on demand and surfaces any missing dependencies.
The runner adds `-lo5` for this level.

```sh
opam install lwt lambda-term zed ppx_sexp_conv ppx_compare ppx_enumerate
dune exec --build-dir "$lo_build" --profile release -- ./bin/lo_test_runner.exe \
  --tests test/programs --level LO-5 --mode check,interpret,native,wasm \
  --no-docker --no-tui --out "$lo_build/p5-results"
```

Use `--mode check,interpret` for a compiler-only run. `native` compiles and
runs x86-64 executables and `wasm` compiles, links, and runs WebAssembly.
`summary.txt` and per-test output are written to the results directory.

To exercise saved-pointer reclamation under GC pressure on x86-64, run the
following case with a 48,000-byte heap. Its expected status is **1**.

```sh
liveoakc native-compile -lo5 \
  test/programs/LO-5/ValidPrograms/test_15_dead_pointer_release.lo \
  -runtime-lib "$native_runtime" -o "$lo_build/dead-pointer-release" &&
  LO_HEAP_SIZE=48000 "$lo_build/dead-pointer-release"
echo "Exit status: $?"
```

| Folder | Test contract |
| --- | --- |
| `ValidPrograms` | Check succeeds. Execution must match the declared return value and any `.expected.out` fixture. |
| `InvalidPrograms` | Check must exit 1 with the declared compile-error code. Both target compilers must reject the source. |
| `RuntimeAbortPrograms` | Check succeeds. The program must report the declared stderr text and return the declared status on all three execution paths. |

A sibling `.input.txt` supplies stdin. The [coverage table in the FSD](lo5-fsd.md#7-conformance-coverage)
maps the feature rules to tests.

## P5 regression grading

The bundled [`p5-grading-contract.sh`](p5-grading-contract.sh) implements
the P1-style regression entry points for Wasm and native. In the course
grading environment:

```sh
source ./p5-grading-contract.sh
lo-build
```

This builds `liveoakc` and both runtime archives. The contract leaves LO-5
disabled for the regression suite. Run the separately graded LO-5 feature
tests using the [README](README.md#run-the-p5-feature-tests). Include the
README, this setup guide, the FSD
([Markdown](lo5-fsd.md) or [PDF](lo5-fsd.pdf)), the test tree, and the pinned
runtime sources including `runtime/tools/wasmrun/` in the Gradescope bundle.

## Architecture and specifications

- [LO-5 FSD](lo5-fsd.md) covers syntax, type checking, the resume protocol,
  diagnostics, test coverage, and lowering on both targets.
- The frontend and semantic passes under `lib/frontend` and `lib/sema`
  produce a checked AST. `lib/interp` implements suspension with OCaml
  effects. The compiled path lowers through `lib/ir`, where the generator
  pass turns suspensions into heap-resident frames and resume functions
  shared by both backends. See the [backend notes](lib/backend/README.md).
- [P2 native design](p2_design.md), [P3 GC design](p3_design.md), and
  [P4 debugger design](p4_design.md) describe the earlier projects.
