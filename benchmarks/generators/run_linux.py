"""Link and run the language comparison inside x86-64 Linux."""
import argparse
import json
from pathlib import Path
import platform
import signal
import subprocess
import statistics
import sys

from prepare_linux import CHECK_CASES
from run import BUILD, CHECKSUMS, RESULTS, run, write_csv
from workloads import (BATCHES, CASES, ITEMS, LIFETIMES, LIFETIME_CASES,
                       SEQUENTIAL_CASES, SWEEP_CASES, lifetime_checksums)

ROUNDS, WARMUP, SAMPLES = 4, 4, 5
ALL_CASES = (*CASES, *SWEEP_CASES, *SEQUENTIAL_CASES)
LIVE_OAK = [(f"LiveOak {variant} {backend}", variant, backend)
            for backend in ("native", "Wasm") for variant in ("base", "pr")]
LANGUAGES = {
    "CPython": [sys.executable, "bench_python.py"],
    "C#": ["/dotnet/dotnet", BUILD / "csharp" / "Bench.dll"],
    "JavaScript": ["node", "bench_js.mjs"],
    "PHP": ["php", "bench_php.php"],
    "Ruby": ["ruby", "bench_ruby.rb"],
    "Lua": ["lua5.4", "bench_lua.lua"],
}


def verify_samples(command, expected, warmups, count):
    trap = getattr(signal, "SIGTRAP", None)
    for attempt in range(3):
        try:
            output = run(*command, str(warmups), str(count), capture=True)
            break
        except subprocess.CalledProcessError as error:
            if command[0] != "node" or trap is None or error.returncode != -trap or attempt == 2:
                raise
            print(f"Retrying {command} after SIGTRAP ({attempt + 1}/2)", flush=True)
    measurements = [json.loads(line) for line in output.splitlines()]
    if len(measurements) != count:
        raise ValueError(f"{command}: expected {count} samples")
    for result in measurements:
        if result["checksum"] != expected or result["ns"] <= 0:
            raise ValueError(f"{command}: invalid result {result}, expected {expected}")
    return measurements


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lifetimes", action="store_true", help="compare short and long LiveOak generators")
    args = parser.parse_args()
    cases = LIFETIME_CASES if args.lifetimes else ALL_CASES
    if (platform.system(), platform.machine()) != ("Linux", "x86_64"):
        raise RuntimeError("This runner requires Linux x86-64")
    dest = BUILD / "linux"
    results = RESULTS / ("linux-lifetimes" if args.lifetimes else "linux-amd64")
    results.mkdir(parents=True, exist_ok=True)
    if not args.lifetimes:
        run("cc", "-O2", "-shared", "-fPIC", "-I/usr/include/lua5.4",
            "bench_clock.c", "-o", dest / "bench_clock.so")
    run("cc", "-O2", "-c", "bench_native.c", "-o", dest / "timer.o")
    commands = {}
    for case in (*cases, *CHECK_CASES):
        for engine, variant, backend in LIVE_OAK:
            program = dest / f"{variant}-{case}"
            if backend == "native":
                obj = program.with_suffix(".o")
                run("cc", "-c", program.with_suffix(".s"), "-o", obj)
                run("objcopy", "--redefine-sym", "main=lo_bench_entry", obj)
                run("cc", "-no-pie", dest / "timer.o", obj, dest / "liblo_runtime.a",
                    "-pthread", "-ldl", "-lm", "-o", program)
                commands[case, engine] = [program]
            else:
                commands[case, engine] = ["node", "bench_wasm.mjs", program.with_suffix(".wasm")]

    for case in CHECK_CASES:
        for engine, _, _ in LIVE_OAK:
            verify_samples(commands[case, engine], 0, warmups=0, count=1)
        print(f"{case}: all four LiveOak configurations passed", flush=True)

    if args.lifetimes:
        checksums = lifetime_checksums()
    else:
        sweep_checksum = BATCHES * sum((outer * 13 + inner) % 97
                                     for outer in range(ITEMS // 24) for inner in range(24))
        checksums = {**CHECKSUMS, **dict.fromkeys((*SWEEP_CASES, *SEQUENTIAL_CASES), sweep_checksum)}
        for case in CASES:
            for engine, command in LANGUAGES.items():
                commands[case, engine] = [*command, case]

    timed = [key for key in commands if key[0] in cases]
    rows = []
    for round_index in range(ROUNDS):
        for case, engine in timed[::(-1 if round_index % 2 else 1)]:
            measurements = verify_samples(commands[case, engine], checksums[case], WARMUP, SAMPLES)
            for index, result in enumerate(measurements, 1):
                rows.append(dict(workload=case, engine=engine, round=round_index + 1,
                                 sample=index, **result))
            write_csv(results, "samples-in-progress.csv", rows)
            print(f"Round {round_index + 1}: {case} / {engine} passed", flush=True)

    summary = []
    for case, engine in timed:
        ns = [row["ns"] for row in rows if (row["workload"], row["engine"]) == (case, engine)]
        p10, *_, p90 = statistics.quantiles(ns, n=10, method="inclusive")
        summary.append(dict(workload=case, engine=engine, samples=len(ns),
                            median_ms=statistics.median(ns) / 1e6,
                            p10_ms=p10 / 1e6, p90_ms=p90 / 1e6))
    (results / "samples-in-progress.csv").replace(results / "samples.csv")
    write_csv(results, "summary.csv", summary)
    environment = {
        "platform": platform.platform(), "machine": platform.machine(),
        "cpuinfo": Path("/proc/cpuinfo").read_text().split("\n\n")[0],
        "native_elf": run("file", dest / f"pr-{cases[0]}", capture=True).strip(),
        "node": json.loads(run("node", "-p", "JSON.stringify(process.versions)", capture=True)),
        "python": sys.version,
        "rounds": ROUNDS, "warmups_per_process": WARMUP, "samples_per_process": SAMPLES,
        "yields_per_sample": ITEMS * BATCHES,
    }
    if args.lifetimes:
        environment["lifetimes"] = {name: {"generators": batches, "yields_per_generator": items}
                                    for name, (batches, items) in LIFETIMES.items()}
    else:
        environment.update({
            "dotnet": run("/dotnet/dotnet", "--list-runtimes", capture=True).splitlines(),
            "php": run("php", "--version", capture=True).splitlines()[0],
            "ruby": run("ruby", "--version", capture=True).strip(),
            "lua": run("lua5.4", "-v", capture=True).strip(),
        })
    (results / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")


if __name__ == "__main__":
    main()
