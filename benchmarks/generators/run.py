"""Build and run the local generator benchmarks."""
import argparse
import csv
import json
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys

from workloads import BATCHES, CASES, ITEMS, SEQUENTIAL_CASES, SWEEP_CASES

ROOT = Path(__file__).resolve().parent
BUILD = ROOT / ".build"
RESULTS = ROOT / "results"
ENGINES = ("LiveOak base", "LiveOak PR #58", "C# / .NET", "CPython")
ROUNDS, WARMUP, SAMPLES = 4, 12, 5
CHECKSUMS = {"single": 69092136, "dispatch": 69092136, "live_state": 69119919, "nested": 69122184}


def run(*argv, capture=False, env=None):
    return subprocess.run(
        argv, check=True, cwd=ROOT, text=True, capture_output=capture, env=env
    ).stdout


def write_csv(directory, name, rows):
    with (directory / name).open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def build_wasm(compiler, runtime, variant, case):
    obj = BUILD / f"{variant}-{case}.o"
    wasm = obj.with_suffix(".wasm")
    run(compiler.resolve(), "compile", "-lo5", f"liveoak/{case}.lo", "-o", obj)
    run("wasm-ld", "--no-entry", "--export=lo_entry", "--allow-undefined",
        obj, runtime.resolve(), "-o", wasm)
    return wasm


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for option in ("base", "pr", "runtime"):
        parser.add_argument(f"--{option}", type=Path, required=True)
    parser.add_argument("--dotnet", default="dotnet")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--sweep", action="store_true", help="run the routed yield-site sweep")
    modes.add_argument("--sequential", action="store_true", help="run the consecutive yield-site sweep")
    args = parser.parse_args()
    liveoak_only = args.sweep or args.sequential
    cases = CASES
    results = RESULTS
    if args.sweep:
        cases, results = SWEEP_CASES, RESULTS / "yield-sites"
    if args.sequential:
        cases, results = SEQUENTIAL_CASES, RESULTS / "sequential-yields"
    engines = ENGINES[:2] if liveoak_only else ENGINES
    sweep_checksum = BATCHES * sum((outer * 13 + inner) % 97
                                 for outer in range(ITEMS // 24) for inner in range(24))
    check_case = "two_branch_check" if liveoak_only else "nested_check"

    BUILD.mkdir(exist_ok=True)
    results.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "DOTNET_CLI_TELEMETRY_OPTOUT": "1", "DOTNET_NOLOGO": "1"}
    if not liveoak_only:
        run(args.dotnet, "build", "csharp/Bench.csproj", "-c", "Release",
            "-o", BUILD / "csharp", env=env)

    for variant, compiler in (("base", args.base), ("pr", args.pr)):
        check = build_wasm(compiler, args.runtime, variant, check_case)
        output = run("node", "bench_wasm.mjs", check, "0", "1", capture=True)
        status = json.loads(output)["checksum"]
        if status != 0:
            raise ValueError(f"{variant}: {check_case} failed with status {status}")
        print(f"{variant}: {check_case} passed", flush=True)

    commands = {}
    sizes = []
    for case in cases:
        commands[case] = {} if liveoak_only else {
            "CPython": [sys.executable, "bench_python.py", case],
            "C# / .NET": [args.dotnet, BUILD / "csharp" / "Bench.dll", case],
        }
        for variant, engine, compiler in (
            ("base", ENGINES[0], args.base),
            ("pr", ENGINES[1], args.pr),
        ):
            wasm = build_wasm(compiler, args.runtime, variant, case)
            commands[case][engine] = ["node", "bench_wasm.mjs", wasm]
            sizes.append({"workload": case, "engine": engine, "bytes": wasm.stat().st_size})

    rows = []
    for round_index in range(ROUNDS):
        offset = round_index % len(engines)
        order = engines[offset:] + engines[:offset]
        for case in cases:
            for engine in order:
                output = run(*commands[case][engine], str(WARMUP), str(SAMPLES),
                             capture=True, env=env)
                measurements = [json.loads(line) for line in output.splitlines()]
                if len(measurements) != SAMPLES:
                    raise ValueError(f"{case} / {engine}: received {len(measurements)} samples")
                expected = sweep_checksum if liveoak_only else CHECKSUMS[case]
                for sample, result in enumerate(measurements, 1):
                    if result["checksum"] != expected or result["ns"] <= 0:
                        raise ValueError(f"{case} / {engine}: invalid result {result}")
                    rows.append(dict(workload=case, engine=engine,
                                     round=round_index + 1, sample=sample, **result))
            print(f"Round {round_index + 1}: {case} checksums matched", flush=True)

    summary = []
    for case in cases:
        for engine in engines:
            ns = [row["ns"] for row in rows
                  if row["workload"] == case and row["engine"] == engine]
            p10, *_, p90 = statistics.quantiles(ns, n=10, method="inclusive")
            median = statistics.median(ns)
            summary.append(dict(workload=case, engine=engine, samples=len(ns),
                                median_ms=median / 1e6, p10_ms=p10 / 1e6,
                                p90_ms=p90 / 1e6, median_ns_per_yield=median / (ITEMS * BATCHES)))
    write_csv(results, "samples.csv", rows)
    write_csv(results, "summary.csv", summary)
    write_csv(results, "wasm-size.csv", sizes)
    (results / "environment.json").write_text(json.dumps({
        "platform": platform.platform(),
        "node": run("node", "-p", "JSON.stringify(process.versions)", capture=True).strip(),
        "python": sys.version,
        "dotnet": None if liveoak_only else run(args.dotnet, "--list-runtimes", capture=True).splitlines(),
        "clang": run("clang", "--version", capture=True).splitlines()[0],
        "wasm_ld": run("wasm-ld", "--version", capture=True).strip(),
        "rounds": ROUNDS, "warmups_per_process": WARMUP,
        "samples_per_process": SAMPLES, "yields_per_sample": ITEMS * BATCHES,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
