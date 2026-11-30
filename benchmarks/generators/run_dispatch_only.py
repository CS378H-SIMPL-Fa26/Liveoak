"""Compare baseline comparison-chain and PR #58 jump-table dispatch in Wasm."""
import json
import statistics

from run import BUILD, RESULTS, ROUNDS, SAMPLES, WARMUP, run, write_csv
from workloads import SITE_COUNTS

KINDS = ("chain", "table")
RESULTS = RESULTS / "dispatch-only"


def assembly(sites, kind):
    # Parameters 0 and 1 hold the trace pointer and remaining length.
    # Local 2 is the checksum, and local 3 is the loaded resume state.
    lines = [
        ".globl run_dispatch", ".type run_dispatch,@function", "run_dispatch:",
        ".functype run_dispatch (i32, i32) -> (i32)",
        ".local i32, i32", "block", "local.get 1", "i32.eqz", "br_if 0",
        "loop", "local.get 0", "i32.load8_u 0", "local.set 3",
        "block",
        *(["block"] * (sites + 1)),
    ]
    if kind == "chain":
        for state in range(sites):
            lines += ["local.get 3", f"i32.const {state}", "i32.eq", f"br_if {state}"]
        lines += [f"br {sites}"]
    else:
        indices = ", ".join(str(state) for state in [*range(sites + 1), sites])
        lines += ["local.get 3", f"br_table {{{indices}}}"]

    for state in range(sites + 1):
        lines += [
            "end_block",
            "local.get 2", "i32.const 33", "i32.mul",
            f"i32.const {state + 1}", "i32.add", "local.set 2",
            f"br {sites - state}",
        ]
    lines += [
        "end_block",
        "local.get 0", "i32.const 1", "i32.add", "local.set 0",
        "local.get 1", "i32.const -1", "i32.add", "local.tee 1", "br_if 0",
        "end_loop", "end_block", "local.get 2", "end_function",
    ]
    return "\n".join(lines) + "\n"


def main():
    BUILD.mkdir(exist_ok=True)
    RESULTS.mkdir(parents=True, exist_ok=True)
    modules = {}
    for sites in SITE_COUNTS:
        for kind in KINDS:
            source = BUILD / f"dispatch-{sites}-{kind}.s"
            source.write_text(assembly(sites, kind))
            obj = source.with_suffix(".o")
            wasm = source.with_suffix(".wasm")
            run("clang", "--target=wasm32", "-c", source, "-o", obj)
            run("wasm-ld", "--no-entry", "--export=run_dispatch", "--export=__heap_base",
                "--export-memory", obj, "-o", wasm)
            modules[sites, kind] = wasm

    rows = []
    expected = {}
    for round_index in range(ROUNDS):
        for sites in SITE_COUNTS:
            for kind in KINDS[::(-1 if round_index % 2 else 1)]:
                output = run("node", "dispatch_only.mjs", modules[sites, kind], str(sites),
                             str(WARMUP), str(SAMPLES), capture=True)
                measurements = [json.loads(line) for line in output.splitlines()]
                if len(measurements) != SAMPLES:
                    raise ValueError(f"{sites} sites / {kind}: wrong sample count")
                for sample, measurement in enumerate(measurements, 1):
                    checksum = measurement["checksum"]
                    if checksum != expected.setdefault(sites, checksum) or measurement["ns"] <= 0:
                        raise ValueError(f"{sites} sites / {kind}: invalid result {measurement}")
                    rows.append(dict(sites=sites, dispatch=kind, round=round_index + 1,
                                     sample=sample, **measurement))
        print(f"Round {round_index + 1}: all dispatch checksums matched", flush=True)

    summary = []
    for sites in SITE_COUNTS:
        for kind in KINDS:
            ns = [row["ns"] for row in rows if (row["sites"], row["dispatch"]) == (sites, kind)]
            p10, *_, p90 = statistics.quantiles(ns, n=10, method="inclusive")
            summary.append(dict(sites=sites, dispatch=kind, samples=len(ns),
                                median_ms=statistics.median(ns) / 1e6,
                                p10_ms=p10 / 1e6, p90_ms=p90 / 1e6))
    write_csv(RESULTS, "samples.csv", rows)
    write_csv(RESULTS, "summary.csv", summary)
    (RESULTS / "environment.json").write_text(json.dumps({
        "node": run("node", "-v", capture=True).strip(),
        "clang": run("clang", "--version", capture=True).splitlines()[0],
        "wasm_ld": run("wasm-ld", "--version", capture=True).strip(),
        "rounds": ROUNDS, "warmups_per_process": WARMUP, "samples_per_process": SAMPLES,
    }, indent=2) + "\n")


if __name__ == "__main__":
    main()
