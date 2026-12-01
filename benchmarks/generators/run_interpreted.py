"""Measure the core generator workloads in interpreted runtimes on macOS."""
import argparse
from pathlib import Path
import platform

from run import CHECKSUMS, RESULTS, run, write_csv
from run_linux import verify_samples

ROUNDS, WARMUP, SAMPLES = 2, 4, 5


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("liveoak_interpreter", type=Path)
    args = parser.parse_args()
    engines = {
        "LiveOak interpreter": [args.liveoak_interpreter.resolve()],
        "CPython": ["python3", "bench_python.py"],
        "PHP": ["php", "-d", "opcache.enable_cli=0", "bench_php.php"],
        "Ruby": ["ruby", "--disable-yjit", "bench_ruby.rb"],
        "Lua": ["lua", "bench_lua.lua"],
    }
    jit_check = "import sys; jit = getattr(sys, '_jit', None); print(jit is not None and jit.is_enabled())"
    if run("python3", "-c", jit_check, capture=True).strip() != "False":
        raise RuntimeError("Run with PYTHON_JIT=0 to disable CPython's JIT")
    results = RESULTS / "macos-interpreted"
    results.mkdir(parents=True, exist_ok=True)
    order = [(case, engine) for case in CHECKSUMS for engine in engines]
    rows = []
    for round_index in range(ROUNDS):
        for case, engine in order if round_index % 2 == 0 else reversed(order):
            source = f"liveoak/{case}.lo" if engine == "LiveOak interpreter" else case
            for sample, result in enumerate(verify_samples(
                    [*engines[engine], source], CHECKSUMS[case], WARMUP, SAMPLES), 1):
                rows.append(dict(workload=case, engine=engine, round=round_index + 1,
                                 sample=sample, **result))
            print(f"{round_index + 1}/{ROUNDS} {case} / {engine} passed", flush=True)
        write_csv(results, "samples.csv", rows)

    versions = {"macOS": platform.platform(), "LiveOak": "b5c0adb"}
    for name, argv in (
        ("CPython", ("python3", "--version")), ("PHP", ("php", "--version")),
        ("Ruby", ("ruby", "--version")), ("Lua", ("lua", "-v")),
    ):
        versions[name] = run(*argv, capture=True).splitlines()[0]
    (results / "versions.txt").write_text("".join(f"{k}: {v}\n" for k, v in versions.items()))


if __name__ == "__main__":
    main()
