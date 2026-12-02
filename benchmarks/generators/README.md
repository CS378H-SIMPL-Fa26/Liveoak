# LiveOak generator benchmarks

The four core workloads exercise one yield site, eight yield sites, eight live
locals, and nested loops. Each sample creates 24 generators, consumes 60,000
values per generator, and checks the resulting sum. The runner records 20 timed
samples per configuration after four warmups in each of four fresh processes.

## Final PR #58 comparison

[Raw samples](results/linux-original-fixed/samples.csv) and
[min, median and max](results/linux-original-fixed/summary.csv) cover baseline
`d02c36e` versus fixed PR #58 `b5c0adb` on native and Wasm. The fixed PR lowered
median time by 6.0–10.4% on native and 1.1–8.6% on Wasm. The nested-loop Wasm
timing ranges overlapped. All 320 timed samples matched the reference checksums.

Both backends ran in the same Linux x86-64 Docker container under translation on
Apple Silicon. Wasm ran in Node/V8. The timer covers generator creation,
consumption, and exhaustion, with LiveOak runtime initialization and shutdown
inside the timed call. Process startup and Wasm module instantiation occur before
timing.

## Windows x86-64 measurements

The Windows run used a Dell Precision 3660 with an Intel Core i7-12700
(8 performance cores, 4 efficient cores, 20 logical processors), 32 GiB RAM,
and Windows 11 Enterprise 25H2 (build 26200.9974). The checkout was
`123016a`, the merge of benchmark PR #59. Measurements cover isolated Wasm
dispatch and four peer-language implementations. The Windows runner below
measures the full LiveOak programs separately.

### Isolated Wasm dispatch

Median milliseconds per 1,440,024 resume-state lookups on Node.js 24.17.0
(x64). WABT 1.0.39 assembled the instruction sequences from
`run_dispatch_only.py` after conversion to WAT syntax. The original
`dispatch_only.mjs` generated the trace, timed dispatch, and verified each
checksum. Each cell contains 20 timed samples across four fresh processes,
with 12 warmups per process. The two dispatch variants alternated order by
round. All 160 timed samples passed.

| Yield sites | Comparison chain (ms) | Jump table (ms) |
| ---: | ---: | ---: |
| 1 | 1.2090 | 1.2055 |
| 2 | 1.2102 | 1.2294 |
| 4 | 1.7764 | 1.2088 |
| 8 | 2.2676 | 1.5767 |

At four and eight sites, median dispatch time fell by 32% and 30%, respectively.
At one and two sites the medians differed by less than 2%.
[Raw dispatch samples](results/windows-x64-local/dispatch-samples.csv) and
[median and percentile timings](results/windows-x64-local/dispatch-summary.csv).

### Generator workloads

Median milliseconds to create and consume 24 generators yielding 60,000
values each. The Windows run used the repository's C++20, C#, JavaScript,
and Python workloads. Each cell contains 20 timed samples across four fresh
processes with four warmups per process. Workload and engine order reversed
each round. All 320 timed samples matched the reference checksums.

| Workload | C++20 (ms) | C# (ms) | JavaScript (ms) | CPython (ms) |
| --- | ---: | ---: | ---: | ---: |
| Single yield site | 3.39 | 1.75 | 14.87 | 48.82 |
| Eight yield sites | 3.63 | 5.53 | 14.87 | 53.67 |
| Eight live locals | 3.37 | 4.06 | 21.06 | 161.41 |
| Nested loops | 10.03 | 4.32 | 23.41 | 272.21 |

C++ used MSVC 19.44 with `/O2 /EHsc /std:c++20`. C# used the optimized
Roslyn compiler from SDK 8.0.428 against the .NET 10.0.15 runtime assemblies
and ran on .NET 10.0.15 x64. JavaScript used Node.js 24.17.0 and Python used
CPython 3.13.17.
[Raw samples](results/windows-x64-local/samples.csv),
[min, median, and max timings](results/windows-x64-local/summary.csv), and
[machine and toolchain details](results/windows-x64-local/environment.json).

## Run LiveOak on Windows x64

`run_windows.py` builds the baseline and fixed compiler libraries at the pinned
revisions below and runs their four native and Wasm workloads. It also builds
the fixed revision's OCaml tree-walking interpreter. Parsing and typechecking
take place before interpreter timing. The compiled comparison collects 320
timed samples and the interpreter collects 40. Each sample must match its
workload's checksum.

Use 64-bit Windows with Python 3, Git, Node.js, Visual Studio C++ Build Tools
with the Windows SDK, LLVM with `clang` and `wasm-ld` on PATH, Rust with the
MSVC toolchain, and opam. For a fresh opam installation run `opam init --bare`,
then `opam switch create liveoak-win 5.4.0`. From the repository root in
PowerShell:

```powershell
git submodule update --init runtime
rustup target add x86_64-pc-windows-msvc wasm32-unknown-unknown --toolchain stable-x86_64-pc-windows-msvc
$env:RUSTUP_TOOLCHAIN = "stable-x86_64-pc-windows-msvc"
opam install --switch=liveoak-win 'dune>=3.23' base ppx_let mtime
opam exec --switch=liveoak-win -- py -3 benchmarks/generators/run_windows.py
```

Use `--engine interpreter`, `--engine native`, or `--engine wasm` to run a
subset. The interpreter needs Python, Git, and the OCaml dependencies.
For compiled artifacts prepared by PR #59's `--original prepare`, pass the
`.build/original-fixed` directory via `--prepared PATH`. With this option the
Wasm run needs just Python, Node.js, and the eight linked Wasm modules. The
native run uses the eight matching assembly files and builds the pinned Rust
runtime with the Windows MSVC toolchain.

The Windows snapshot build resolves the compiler libraries' `Core.List` and
`Core.Result` references through Jane Street's platform-independent `Base`
library. Native measurements run as Windows PE executables. The runner retains the
compiler's System V instruction sequences, changes the ELF section and symbol
directives for COFF, and builds a temporary Windows runtime whose LiveOak
exports use the same System V ABI. Rust handles calls from the runtime into
Windows. Wasm uses the unchanged Node.js driver. All compilation and linking
finish before measurement starts. Successful runs publish samples, summaries,
and environment details together in a new `results/windows-liveoak/<UTC-time>/`
directory. Generated runs are ignored by Git until explicitly added.

## Reproduce the final comparison

From separate LiveOak checkouts, build `bin/main.exe` with Dune and OCaml 5.4
at these revisions:

- Baseline: `d02c36e763d8d243e2478d91efccaa7b8e68428f`
- Fixed PR #58: `b5c0adbeb773bb8d7115c5e29763ae94ffacef8e`
- Runtime submodule: `d008eb87c5dafbc5ab7b1f641f0f757009ca488d`

Put a Wasm-capable Clang and `wasm-ld` on PATH. From the pinned runtime's
`rust/` directory, build the two runtime archives:

```sh
rustup target add wasm32-unknown-unknown x86_64-unknown-linux-gnu
cargo build --release --target wasm32-unknown-unknown
cargo rustc --release --lib --target x86_64-unknown-linux-gnu --crate-type staticlib
```

From this benchmark directory:

```sh
docker build --platform linux/amd64 -t liveoak-bench-linux -f Dockerfile.linux .
python3 run_pointer_clears.py --original prepare \
  --simple /path/to/baseline/_build/default/bin/main.exe \
  --oleg /path/to/fixed/_build/default/bin/main.exe \
  --wasm-runtime /path/to/target/wasm32-unknown-unknown/release/liblo_runtime.a
cp /path/to/target/x86_64-unknown-linux-gnu/release/liblo_runtime.a .build/original-fixed/
docker run --rm --platform linux/amd64 \
  --mount "type=bind,source=$PWD,target=/bench" -w /bench \
  liveoak-bench-linux python3 run_pointer_clears.py --original measure \
  --native-runtime /bench/.build/original-fixed/liblo_runtime.a
```

This regenerates both checked-in CSVs. To preserve the reference run, copy
them elsewhere before running the command.

## Reproduce the exploratory runs

Exploratory CSVs and charts are generated locally under `results/`. Chart
scripts use Matplotlib. `python3 workloads.py` regenerates the benchmark fixtures.

- **Wasm workloads and yield-site sweeps**: Run `python3 run.py --base BASE --pr PR --runtime WASM_ARCHIVE` with Node and a .NET 10 SDK available. Add `--sweep` for branch-routed yields or `--sequential` for consecutive yields without per-yield branch routing. Use `plot.py` for the original run, `plot_sweep.py` for the routed sweep, or `plot_sweep.py --sequential` for consecutive yields.
- **Wasm dispatch only**: Run `python3 run_dispatch_only.py` with Node, Clang and `wasm-ld` available. This compares a comparison chain and jump table on the same trace.
- **Linux language comparison**: Run the commands below to compare both LiveOak backends with C#, JavaScript, PHP, Python, Lua and Ruby.
- **Generator lifetimes**: Add `--lifetimes` to `prepare_linux.py` and `run_linux.py` below. The .NET mount is unnecessary in this mode. Run `python3 plot_lifetimes.py` to plot the results.
- **Warmup**: After the Linux language comparison, rerun the Docker command with `python3 run_warmup.py` in place of `python3 run_linux.py`.

For the Linux language comparison, first build the Docker image above. Build the
C# program with a .NET 10 SDK and mount a Linux x64 .NET 10 runtime at `/dotnet`.

```sh
python3 prepare_linux.py --base /path/to/baseline/_build/default/bin/main.exe \
  --pr /path/to/fixed/_build/default/bin/main.exe \
  --native-runtime /path/to/native/liblo_runtime.a \
  --wasm-runtime /path/to/wasm/liblo_runtime.a
dotnet build csharp/Bench.csproj -c Release -o .build/csharp
docker run --rm --platform linux/amd64 \
  --mount "type=bind,source=$PWD,target=/bench" \
  --mount "type=bind,source=/path/to/linux-x64-dotnet,target=/dotnet,readonly" \
  liveoak-bench-linux python3 run_linux.py
python3 plot_linux.py
```

Run `python3 plot_alternatives.py` after generating both the Linux language
comparison and the generator lifetime data.

## Compiled and interpreted comparisons

The [compiled samples](results/linux-compiled/samples.csv) and
[min, median and max](results/linux-compiled/summary.csv) compare LiveOak
native and Wasm before and after optimization with C++20, C#, and JavaScript.
The [interpreter samples](results/macos-interpreted/samples.csv) compare
LiveOak's tree walker with CPython, PHP, Ruby, and Lua. The compiled run
used the Linux x86-64 container above. The interpreter run used macOS arm64.
Compare runtimes within each run. Each sample produced 1.44 million values
and matched the reference checksum.

To reproduce the compiled run, first build the Docker image and C# assembly,
and run the final LiveOak comparison above. That prepares the native and Wasm
artifacts. Rerun the Docker command with the .NET runtime mounted at
`/dotnet` and use `python3 run_compiled.py` as the container command.
C++20 uses GCC at `-O2` and implements the workloads with `co_yield`.

For the interpreter run, install the OCaml package `mtime` and copy `bench_interpreter.ml` into a
`benchmark_interpreter/` directory in the fixed LiveOak checkout. Add this
`dune` file there:

```lisp
(executable
 (name bench_interpreter)
 (libraries liveoak_support liveoak_frontend liveoak_sema liveoak_ir liveoak_interp mtime.clock.os))
```

Run `dune build benchmark_interpreter/bench_interpreter.exe` in that checkout.
The driver checks and lays out source before timing. From the benchmark
directory on macOS, with Lua headers, Clang, and the four peer runtimes
available, run:

```sh
mkdir -p .build/host
cc -O2 -shared -fPIC $(pkg-config --cflags lua) bench_clock.c \
  -o .build/host/bench_clock.so -undefined dynamic_lookup
LUA_CPATH="$PWD/.build/host/?.so;;" PYTHON_JIT=0 \
  python3 run_interpreted.py /path/to/_build/default/benchmark_interpreter/bench_interpreter.exe
python3 plot_compiled_ranges.py
```

The final command uses Matplotlib to generate the native and Wasm close-ups
and the compiled and interpreter comparison charts from the checked-in data.

## UTCS lab machine results

Sapphire and Amber have an Intel Core i5-14600. Puffins has an Intel Xeon
W-1270. All three ran the same native x86-64 executables and Wasm modules
directly on Linux. The suite also measured C++20, C#, and JavaScript, with
20 samples per configuration and 1.44 million yields per sample. All 1,680
samples matched the reference checksums.

| Host | Raw samples | Min, median and max | Environment |
| --- | --- | --- | --- |
| Sapphire | [CSV](results/sapphire-compiled/samples.csv) | [CSV](results/sapphire-compiled/summary.csv) | [JSON](results/sapphire-compiled/environment.json) |
| Amber | [CSV](results/amber-compiled/samples.csv) | [CSV](results/amber-compiled/summary.csv) | [JSON](results/amber-compiled/environment.json) |
| Puffins | [CSV](results/puffins-compiled/samples.csv) | [CSV](results/puffins-compiled/summary.csv) | [JSON](results/puffins-compiled/environment.json) |

The eight-yield-site Wasm workload improved by 11.8–16.3% in median elapsed
time across the three hosts. The before and after min–max ranges were
separated on each host. Native results varied by workload and host.
