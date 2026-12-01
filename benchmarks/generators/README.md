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
- **Pointer clears**: Apply the [blanket-clear patch](simple-pointer-clear.patch) to PR #58 at `30f0322` and build that compiler. Repeat the final comparison commands without `--original`, supply the blanket-clear compiler as `--simple`, and put the native runtime archive under `.build/pointer-clears/`.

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

For the interpreter run, copy `bench_interpreter.ml` into a
`benchmark_interpreter/` directory in the fixed LiveOak checkout. Add this
`dune` file there:

```lisp
(executable
 (name bench_interpreter)
 (libraries liveoak_support liveoak_frontend liveoak_sema liveoak_ir liveoak_interp core core_unix))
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
