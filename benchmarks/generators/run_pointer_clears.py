"""Build or measure the PR #58 compiler comparisons."""
import argparse
from pathlib import Path
from statistics import median

from run import BUILD, CHECKSUMS, RESULTS, build_wasm, run, write_csv
from run_linux import ROUNDS, SAMPLES, WARMUP, verify_samples
from workloads import BATCHES, ITEMS

VARIANTS = ("simple", "oleg")
EXPECTED = {
    "single": CHECKSUMS["single"],
    "dead_pointer_loop": BATCHES * sum((i + 42) % 97 for i in range(1, ITEMS)),
}
WORK = BUILD / "pointer-clears"


def prepare(args, work, expected, variants):
    work.mkdir(parents=True, exist_ok=True)
    for variant, compiler in zip(variants, (args.simple, args.oleg)):
        for case in expected:
            target = work / f"{variant}-{case}"
            for command, extension in (("native-asm", ".s"), ("loir", ".loir")):
                output = run(compiler.resolve(), command, "-lo5", f"liveoak/{case}.lo", capture=True)
                target.with_suffix(extension).write_text(output)
            wasm = build_wasm(compiler, args.wasm_runtime, variant, case)
            wasm.replace(target.with_suffix(".wasm"))


def measure(native_runtime, work, expected, variants, results):
    commands = {}
    timer = work / "timer.o"
    run("cc", "-O2", "-c", "bench_native.c", "-o", timer)
    for case in expected:
        for variant in variants:
            target = work / f"{variant}-{case}"
            obj = target.with_suffix(".o")
            run("cc", "-c", target.with_suffix(".s"), "-o", obj)
            run("objcopy", "--redefine-sym", "main=lo_bench_entry", obj)
            run("cc", "-no-pie", timer, obj, native_runtime, "-pthread", "-ldl", "-lm", "-o", target)
            commands[case, "native", variant] = [target]
            commands[case, "Wasm", variant] = ["node", "bench_wasm.mjs", target.with_suffix(".wasm")]

    results.mkdir(parents=True, exist_ok=True)
    rows = []
    order = list(commands)
    for round_index in range(ROUNDS):
        for case, backend, variant in order if round_index % 2 == 0 else reversed(order):
            samples = verify_samples(commands[case, backend, variant], expected[case], WARMUP, SAMPLES)
            for sample, result in enumerate(samples, 1):
                rows.append(dict(workload=case, backend=backend, variant=variant,
                                 round=round_index + 1, sample=sample, **result))
        write_csv(results, "samples-in-progress.csv", rows)
        print(f"Round {round_index + 1}/{ROUNDS} passed", flush=True)
    summary = []
    for case, backend, variant in commands:
        times = [r["ns"] / 1e6 for r in rows
                 if (r["workload"], r["backend"], r["variant"]) == (case, backend, variant)]
        summary.append(dict(workload=case, backend=backend, variant=variant,
                            min_ms=min(times), median_ms=median(times), max_ms=max(times)))
    write_csv(results, "summary-in-progress.csv", summary)
    (results / "samples-in-progress.csv").replace(results / "samples.csv")
    (results / "summary-in-progress.csv").replace(results / "summary.csv")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--original", action="store_true",
                        help="compare the original four workloads with baseline as --simple")
    commands = parser.add_subparsers(dest="command", required=True)
    build = commands.add_parser("prepare")
    for name in ("simple", "oleg", "wasm-runtime"):
        build.add_argument(f"--{name}", type=Path, required=True)
    benchmark = commands.add_parser("measure")
    benchmark.add_argument("--native-runtime", type=Path, required=True)
    args = parser.parse_args()
    work = BUILD / "original-fixed" if args.original else WORK
    expected = CHECKSUMS if args.original else EXPECTED
    variants = ("baseline", "oleg") if args.original else VARIANTS
    results = RESULTS / ("linux-original-fixed" if args.original else "linux-pointer-clears")
    if args.command == "prepare":
        prepare(args, work, expected, variants)
    else:
        measure(args.native_runtime.resolve(), work, expected, variants, results)


if __name__ == "__main__":
    main()
