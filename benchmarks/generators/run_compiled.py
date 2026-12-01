"""Compare the compiled and JIT-enabled generator workloads in Linux."""
from statistics import median

from run import BUILD, CHECKSUMS, RESULTS, run, write_csv
from run_linux import LANGUAGES, ROUNDS, SAMPLES, WARMUP, verify_samples


def main():
    dest = BUILD / "original-fixed"
    run("g++", "-std=c++20", "-O2", "-Wall", "-Wextra", "-Werror",
        "bench_cpp.cpp", "-o", dest / "cpp")
    results = RESULTS / "linux-compiled"
    results.mkdir(parents=True, exist_ok=True)
    commands = {}
    for case in CHECKSUMS:
        for variant in ("baseline", "oleg"):
            binary = dest / f"{variant}-{case}"
            commands[case, f"LiveOak {variant} native"] = [binary]
            commands[case, f"LiveOak {variant} Wasm"] = ["node", "bench_wasm.mjs", binary.with_suffix(".wasm")]
        commands[case, "C++20"] = [dest / "cpp", case]
        for engine in ("C#", "JavaScript"):
            commands[case, engine] = [*LANGUAGES[engine], case]
    rows = []
    keys = list(commands)
    for round_index in range(ROUNDS):
        for case, engine in keys if round_index % 2 == 0 else reversed(keys):
            measured = verify_samples(commands[case, engine], CHECKSUMS[case], WARMUP, SAMPLES)
            for sample, result in enumerate(measured, 1):
                rows.append(dict(workload=case, engine=engine, round=round_index + 1,
                                 sample=sample, **result))
        write_csv(results, "samples-in-progress.csv", rows)
        print(f"Round {round_index + 1}/{ROUNDS} passed", flush=True)
    summary = []
    for case, engine in keys:
        ms = [row["ns"] / 1e6 for row in rows
              if (row["workload"], row["engine"]) == (case, engine)]
        summary.append(dict(engine=engine, workload=case, samples=len(ms),
                            min_ms=min(ms), median_ms=median(ms), max_ms=max(ms)))
    write_csv(results, "summary-in-progress.csv", summary)
    (results / "samples-in-progress.csv").replace(results / "samples.csv")
    (results / "summary-in-progress.csv").replace(results / "summary.csv")

    versions = [
        run("g++", "--version", capture=True).splitlines()[0],
        run("node", "--version", capture=True).strip(),
        run("/dotnet/dotnet", "--list-runtimes", capture=True).strip(),
    ]
    (results / "versions.txt").write_text("\n".join(versions) + "\n")


if __name__ == "__main__":
    main()
