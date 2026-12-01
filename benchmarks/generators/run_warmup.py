"""Measure the timing trajectory of fresh benchmark processes."""
from statistics import median

from run import BUILD, CHECKSUMS, RESULTS, write_csv
from run_linux import LANGUAGES, LIVE_OAK, verify_samples
from workloads import CASES

COUNTS = (0, 4, 8, 12)
PROCESSES = 6


def main():
    programs = {}
    dest = BUILD / "linux"
    for case in CASES:
        for engine, revision, backend in LIVE_OAK:
            binary = dest / f"{revision}-{case}"
            programs[case, engine] = ([binary] if backend == "native" else
                                      ["node", "bench_wasm.mjs", binary.with_suffix(".wasm")])
    for engine, command in LANGUAGES.items():
        programs["single", engine] = [*command, "single"]

    out = RESULTS / "linux-warmup"
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    order = list(programs)
    for process in range(1, PROCESSES + 1):
        for case, engine in order if process % 2 else reversed(order):
            results = verify_samples(programs[case, engine], CHECKSUMS[case], 0, COUNTS[-1] + 1)
            for warmups, result in enumerate(results):
                rows.append(dict(workload=case, engine=engine, process=process,
                                 previous_runs=warmups, **result))
            write_csv(out, "samples.csv", rows)
        print(f"Pass {process}/{PROCESSES}: all checksums matched", flush=True)

    summary = []
    for case, engine in programs:
        for warmups in COUNTS:
            ns = [row["ns"] for row in rows
                  if (row["workload"], row["engine"], row["previous_runs"]) == (case, engine, warmups)]
            summary.append(dict(workload=case, engine=engine, previous_runs=warmups,
                                min_ms=min(ns) / 1e6, median_ms=median(ns) / 1e6,
                                max_ms=max(ns) / 1e6))
    write_csv(out, "summary.csv", summary)


if __name__ == "__main__":
    main()
