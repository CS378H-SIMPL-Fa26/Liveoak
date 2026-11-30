# LiveOak generator benchmarks

Local run for [LiveOak PR #58](https://github.com/CS378H-SIMPL-Fa26/Liveoak/pull/58), measured on arm64 macOS 15.7.3. Times are medians in milliseconds for 1,440,000 yielded values.

| Workload | LiveOak base | LiveOak PR #58 | LiveOak time reduction | C# / .NET | CPython |
| --- | ---: | ---: | ---: | ---: | ---: |
| Single yield site | 3.895 | 3.631 | 6.8% | 2.694 | 37.092 |
| Eight yield sites | 5.835 | 5.231 | 10.4% | 5.412 | 37.664 |
| Eight live locals | 7.819 | 7.468 | 4.5% | 4.233 | 128.744 |
| Nested loops and conditions | 8.446 | 8.435 | 0.1% | 5.679 | 216.082 |

The nested-loop workload’s 10th–90th percentile ranges were 8.408–8.720 ms on the base and 8.362–8.522 ms on the PR. These ranges describe observed sample spread.

![Median generator times and sample spread](results/generator-benchmark.png)

## Workloads and measurement

Each sample creates 24 generators, consumes 60,000 integers per generator, and sums them. The dispatch fixture yields the same sequence as the single-site fixture and has eight distinct yield sites in its loop body. The live-locals fixture uses eight source-level locals in the yielded expression and updates two on each iteration. This describes the source workload, and each compiler or runtime can optimize its representation. The nested-loop fixture follows Shashin’s loop-marker suggestion. Two nested loops contain two nested conditionals, and only one in four inner iterations yields. The generator resumes inside the innermost branch and then continues through both loops. A separate LiveOak fixture checks every value in order against a closed-form expected sequence and checks exhaustion after 0, 24, 48, and 60,000 yields on both revisions. The benchmark harness runs this correctness check before timing. Disassembling the nested workload’s Wasm object showed three `br_table` instructions in the PR’s generator resume function, compared with zero in the base.

Both LiveOak builds used the Wasm backend and the same runtime archive, with Node 26.10.0 and V8 as the Wasm host. The timed call includes the runtime initialization and shutdown performed by `lo_entry`. Module compilation, instantiation, process startup, and output are outside the timed interval. C# iterators run in a Release build on .NET 10.0.15, and Python generators run on CPython 3.14.8. These comparisons measure each complete generator/consumer loop on its own runtime, including the arithmetic and consumer protocol.

The harness rotates implementation order over four rounds and launches a fresh process per implementation and workload in each round. Each process takes 12 warmups and five timed samples. All 320 timed samples returned the expected workload checksum. The [raw samples](results/samples.csv), [summary statistics](results/summary.csv), [Wasm file sizes](results/wasm-size.csv), and [tool versions](results/environment.json) are included.

## Reproduce

Build `bin/main.exe` with Dune from each of these LiveOak revisions in separate checkouts or exported trees.

- Base: `d02c36e763d8d243e2478d91efccaa7b8e68428f`
- PR head: `30f0322ba6331d33f0ea3a68b386aa532e963c05`

Both revisions pin the runtime at `d008eb87c5dafbc5ab7b1f641f0f757009ca488d`. In that runtime checkout, build the shared archive with `cargo build --release --target wasm32-unknown-unknown`. Put a Wasm-capable `clang`, `wasm-ld`, Node, and a .NET 10 SDK on your PATH. This run used the LiveOak OCaml 5.4 switch.

From this directory, run the harness using the resulting artifacts. Install Matplotlib in the plotting Python environment to regenerate the chart.

```sh
python3 run.py \
  --base /path/to/base/_build/default/bin/main.exe \
  --pr /path/to/pr/_build/default/bin/main.exe \
  --runtime /path/to/target/wasm32-unknown-unknown/release/liblo_runtime.a
python3 plot.py
```

## Yield-site sweep

Use the same command with `--sweep` to run only the two LiveOak builds, then run `python3 plot_sweep.py`. The original benchmark results are retained. The new [summary](results/yield-sites/summary.csv), [samples](results/yield-sites/samples.csv), and [chart](results/yield-sites/yield-site-sweep.png) are under `results/yield-sites`.

| Static yield sites | LiveOak base (ms) | PR #58 (ms) | Median time reduction |
| ---: | ---: | ---: | ---: |
| 1 | 4.631 | 3.850 | 16.9% |
| 2 | 6.021 | 5.809 | 3.5% |
| 4 | 6.418 | 6.250 | 2.6% |
| 8 | 6.474 | 6.441 | 0.5% |

The four fixtures keep the nested loops, yielded values, and yield frequency fixed. Each inner iteration yields once. With multiple sites, a balanced conditional tree routes iterations evenly across the sites. The routing adds work as the number of sites increases, so this measures the full generator loop rather than isolated resume dispatch. The PR's advantage shrank as sites increased in this sweep. Only the one-site case had nonoverlapping observed 10th–90th percentile ranges. Wasm disassembly confirmed the PR’s resume dispatch table grew from 2 to 9 explicit entries across the sweep. All 160 samples returned the expected checksum.

The sweep runs [the two-branch correctness test](liveoak/two_branch_check.lo) on both builds before timing. Opposite branches alternate yields and update the same marker by different amounts after each resume. The consumer checks every value against a closed-form expected sequence and verifies exhaustion for 0, 24, 48, and 60,000 yields.

## Consecutive yield-site sweep

Add `--sequential` to the benchmark command, then run `python3 plot_sweep.py --sequential`. See the [summary](results/sequential-yields/summary.csv), [samples](results/sequential-yields/samples.csv), and [chart](results/sequential-yields/yield-site-sweep.png).

| Static yield sites | LiveOak base (ms) | PR #58 (ms) | Median time reduction |
| ---: | ---: | ---: | ---: |
| 1 | 4.359 | 3.871 | 11.2% |
| 2 | 6.306 | 5.789 | 8.2% |
| 4 | 6.406 | 6.024 | 6.0% |
| 8 | 6.278 | 5.831 | 7.1% |

The consecutive fixtures yield the same sequence as the routed sweep. Each loop iteration executes a group of consecutive yields with no conditional site selection. This removes the routing tree, while also changing how often the loop advances and what state must survive a suspension. Compare revisions within each row. The difference between the two sweeps cannot be used to calculate the routing cost. A dispatch-only microbenchmark would need identical resume-state sequences and identical per-target work for each dispatch implementation.

The observed 10th–90th percentile ranges were separated for 1, 2, and 4 sites and overlapped for 8. Both builds passed the two-branch correctness test and all 160 timing samples returned the expected checksum.

## Dispatch-only Wasm microbenchmark

Run `python3 run_dispatch_only.py` with Wasm-capable Clang, `wasm-ld`, and Node on PATH. It assembles two versions of the same loop. The baseline model uses a linear equality chain with the last target as the fallback. The PR #58 model uses a Wasm `br_table` with that same fallback. Both load each resume state once. This deliberately normalizes loads and omits LiveOak generator allocation, state restoration, and yield handling.

Each sample dispatches through the same precomputed trace for both versions at each site count. The trace contains 24 groups of one entry state (0) followed by 60,000 resume states cycling through 1 to the number of sites. Each target updates the same rolling checksum with the same instructions and a target-specific constant. The JS driver checks the ordered checksum against the trace, including warmups. The measured interval includes the shared trace loads, checksum work and loop overhead. The two synthetic modules differ only in the dispatcher, so the results describe the dispatch strategies on this trace under Node/V8.

| Yield sites | Comparison chain (ms) | Jump table (ms) | Median time reduction |
| ---: | ---: | ---: | ---: |
| 1 | 0.965 | 0.966 | −0.1% |
| 2 | 0.963 | 0.964 | <0.1% difference |
| 4 | 0.963 | 0.964 | <0.1% difference |
| 8 | 1.201 | 0.964 | 19.8% |

The observed 10th–90th percentile ranges overlapped at 1, 2 and 4 sites. At 8 sites the chain ranged from 1.125 to 1.560 ms and the table from 0.958 to 0.989 ms. All 160 timed samples passed the checksum check. See the [summary](results/dispatch-only/summary.csv), [raw samples](results/dispatch-only/samples.csv), and [tool versions](results/dispatch-only/environment.json).

## Linux x86-64 backend and language comparison

The Linux run uses real x86-64 ELF executables and an x86-64 Debian container on an ARM Apple Silicon host. Docker translates x86-64 instructions on this machine. Both LiveOak backends and the six language runtimes run in the same container. The results describe this local setup. To measure on x86-64 hardware, run the same container there.

The four core workloads run on both LiveOak backends and on CPython, C#, JavaScript, PHP, Ruby, and Lua. JavaScript and PHP use language generators, Ruby uses pull-based `Enumerator#next`, and Lua uses `coroutine.wrap`. The two yield-site sweeps run on both LiveOak backends. The standalone dispatch-only benchmark models Wasm's `br_table` and has its own results above.

LiveOak's compilers emit x86-64 assembly, which is assembled and linked in Linux with the same pinned Rust runtime archive for both revisions. The linker harness calls the original compiler-generated entry point in-process after renaming its symbol. Both LiveOak backends time runtime initialization and shutdown inside that call. The language runtimes time generator creation and consumption, excluding runtime startup. The harness uses four warmups and five measured samples per process in four rounds, reverses the run order between rounds, and checks each measured checksum. The Lua timer uses the same monotonic Linux clock as the native C harness. The runner checkpoints accepted samples after each process and retries Node processes that exit with SIGTRAP. A discarded process contributes no samples.

Build the native runtime from the pinned runtime source for Linux x86-64, build the Wasm runtime as above, and prepare both sets of modules.

```sh
rustup target add x86_64-unknown-linux-gnu
cargo rustc --manifest-path /path/to/runtime/rust/Cargo.toml --release --lib \
  --target x86_64-unknown-linux-gnu --crate-type staticlib
python3 prepare_linux.py --base /path/to/base/main.exe --pr /path/to/pr/main.exe \
  --native-runtime /path/to/target/x86_64-unknown-linux-gnu/release/liblo_runtime.a \
  --wasm-runtime /path/to/target/wasm32-unknown-unknown/release/liblo_runtime.a
dotnet build csharp/Bench.csproj -c Release -o .build/csharp
docker build --platform linux/amd64 -t liveoak-bench-linux -f Dockerfile.linux .
docker run --rm --platform linux/amd64 \
  --mount "type=bind,source=$PWD,target=/bench" \
  --mount "type=bind,source=/path/to/linux-x64-dotnet,target=/dotnet,readonly" \
  liveoak-bench-linux python3 run_linux.py
python3 plot_linux.py
```

Use a Linux x64 .NET 10 runtime or SDK in the `/dotnet` mount. The compiled C# assembly is portable IL. The [samples](results/linux-amd64/samples.csv), [summary](results/linux-amd64/summary.csv), [runtime versions](results/linux-amd64/environment.json), [language chart](results/linux-amd64/languages.png), and [backend comparison](results/linux-amd64/liveoak-backends.png) live together.

## Generator lifetime comparison

This follow-up compares **12,000 generators × 120 yields** with **3 generators × 480,000 yields**, keeping **1,440,000 yields per sample**. Both lengths are multiples of 8 and 24, so the four core workloads retain their original loop structure. Each generator restarts from its initial state. Consequently, the two lifetime profiles can have different checksums. Within each workload and lifetime profile, a Python reference computes the expected checksum and the two LiveOak revisions and backends must match it.

Use the same pinned compiler and runtime revisions and the x86-64 Linux container described above. Generate the fixtures, add `--lifetimes` to the preparation command, and run the lifetime mode in Docker. This mode times only LiveOak and requires no .NET mount.

```sh
python3 workloads.py
python3 prepare_linux.py --lifetimes \
  --base /path/to/base/_build/default/bin/main.exe \
  --pr /path/to/pr/_build/default/bin/main.exe \
  --native-runtime /path/to/target/x86_64-unknown-linux-gnu/release/liblo_runtime.a \
  --wasm-runtime /path/to/target/wasm32-unknown-unknown/release/liblo_runtime.a
docker run --rm --platform linux/amd64 \
  --mount "type=bind,source=$PWD,target=/bench" -w /bench \
  liveoak-bench-linux python3 run_linux.py --lifetimes
python3 plot_lifetimes.py
```

The runner uses the same warmups, sample counts, and order reversal as the full Linux comparison. It checks the two ordered-output fixtures before timing and saves raw samples, summary statistics, tool versions, and the profile sizes. The [lifetime report](results/linux-lifetimes/report.md) uses the observed minimum, median, and maximum elapsed times and divides them by 1.44 million for the per-value figures. The chart shows the 10th–90th percentile band within each observed range. Repeated runs use the same fixtures and checks. Timings depend on the machine, translation layer, runtime versions, and system load.

## Warmup check

After the standard Linux comparison has built the native binaries, Wasm modules,
C# assembly, and Lua timer, run the same Docker command with
`python3 run_warmup.py` in place of `python3 run_linux.py`. This records 13
consecutive timed samples in each of six fresh processes per configuration.
The first, fifth, ninth, and thirteenth samples correspond to 0, 4, 8, and 12
previous runs. There is no untimed pre-run. The timers start after process
startup and, for Wasm, after module instantiation. The driver writes a timing
record after each sample, outside the timed interval.

Both LiveOak versions and backends run all four core workloads. The other six
languages run the single-yield-site workload. Each sample still yields 1.44
million values and must pass the original checksum check. The
[raw trajectories](results/linux-warmup/samples.csv) and
[minimum, median, and maximum by warmup count](results/linux-warmup/summary.csv)
are saved separately from the original benchmarks.

## PR #58 pointer-clearing fixes

The simple fix clears every saved pointer field that the next resume does not
need. Oleg’s fix in `b5c0adb` clears a field only if an incoming path could
have left a pointer there. The integer control is the existing single-yield
fixture. The [pointer workload](liveoak/dead_pointer_loop.lo) uses one saved
object after the first yield, releases it at a separate second yield, and
then yields integers in a loop. There are 24 generators and 60,000 values
per generator. The simple build emits an extra pointer-clearing write
barrier at the loop yield. Oleg’s build omits it, saving 1,439,952 barrier
calls per sample.

Use the same toolchain, runtime archives and Docker image as the other Linux
runs. Build the compiler for PR #58 at `30f0322` with [the blanket-clear patch](simple-pointer-clear.patch) applied, and Oleg’s compiler at `b5c0adb`. Then run from this directory:

```sh
python3 run_pointer_clears.py prepare --simple /path/to/simple/main.exe \
  --oleg /path/to/oleg/main.exe --wasm-runtime /path/to/wasm/liblo_runtime.a
cp /path/to/native/liblo_runtime.a .build/pointer-clears/
docker run --rm --platform linux/amd64 \
  --mount "type=bind,source=$PWD,target=/bench" -w /bench \
  liveoak-bench-linux python3 run_pointer_clears.py measure \
  --native-runtime /bench/.build/pointer-clears/liblo_runtime.a
```

Each configuration uses 20 timed samples, four warmups per process, and a
checksum check against the reference result. The measurement covers generator
creation, consumption and exhaustion. See the [raw samples](results/linux-pointer-clears/samples.csv)
and [min, median and max](results/linux-pointer-clears/summary.csv).

## Original workloads after the PR #58 GC fix

Use the pointer-clearing benchmark runner with `--original` before each
subcommand. Pass the original baseline compiler at `d02c36e` as `--simple`
and Oleg’s fixed compiler at `b5c0adb` as `--oleg`. Copy the native runtime
archive to `.build/original-fixed/` and pass that path to `--native-runtime`
inside the same x86-64 Linux container. The fixtures, warmup count, sample
count, timing boundaries and checksum checks match the earlier Linux run.
The runner saves separate [samples](results/linux-original-fixed/samples.csv)
and [min, median and max](results/linux-original-fixed/summary.csv).
