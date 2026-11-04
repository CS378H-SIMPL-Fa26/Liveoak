#!/usr/bin/env python3
"""Compare compiled LO-5 generators with the interpreter. Run from repo root."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile


def run(argv, **kwargs):
    return subprocess.run([str(x) for x in argv], capture_output=True, timeout=120, **kwargs)


def checked(argv, **kwargs):
    result = run(argv, **kwargs)
    if result.returncode:
        raise RuntimeError(f"{argv}:\n{result.stderr.decode(errors='replace')}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", type=Path, default=Path(
        "runtime/rust/target/wasm32-unknown-unknown/release/liblo_runtime.a"))
    parser.add_argument("--wasmrun", default="wasmrun")
    parser.add_argument("--small-heap", action="store_true",
                        help="skip the case that deliberately retains a 10 KB string")
    args = parser.parse_args()
    checked(["dune", "build", "bin/main.exe", "test/unit/test_generators.exe"])
    compiler = Path("_build/default/bin/main.exe").resolve()
    with tempfile.TemporaryDirectory(prefix="lo5-wasm-") as tmp:
        tmp = Path(tmp)
        checked(["_build/default/test/unit/test_generators.exe"],
                env={**os.environ, "LO_GENERATOR_CASES_DIR": str(tmp)})
        cases = []
        for line in (tmp / "cases.tsv").read_text().splitlines():
            filename, status, name = line.split("\t")
            if args.small_heap and name == "retained object and string over 10000 yields":
                print(f"SKIP {name}: exceeds the 4 KiB stress heap")
                continue
            cases.append((tmp / filename, int(status) & 255, name))
        cases.extend((path, None, path.stem)
                     for path in sorted(Path("test/examples/lo5").glob("*.lo")))
        for source, expected, name in cases:
            reference = run([compiler, "interpret", "-lo5", source])
            if expected is not None and reference.returncode != expected:
                raise AssertionError(f"{name}: interpreter status {reference.returncode}, expected {expected}")
            obj, wasm = tmp / "case.o", tmp / "case.wasm"
            checked([compiler, "compile", "-lo5", source, "-o", obj])
            checked(["wasm-ld", "--no-entry", "--export=lo_entry", "--allow-undefined",
                     obj, args.runtime, "-o", wasm])
            compiled = run([args.wasmrun, wasm])
            if (compiled.returncode, compiled.stdout) != (reference.returncode, reference.stdout):
                raise AssertionError(f"{name}: WASM status {compiled.returncode}, expected {reference.returncode}; "
                                     f"stdout {compiled.stdout!r} vs {reference.stdout!r}; stderr {compiled.stderr!r}")
            # Diagnostic wording includes source locations in the interpreter;
            # both targets must produce a diagnostic for an intentional abort.
            if bool(compiled.stderr) != bool(reference.stderr):
                raise AssertionError(f"{name}: diagnostic mismatch: {compiled.stderr!r} vs {reference.stderr!r}")
            print(f"PASS {name}", flush=True)
        print(f"{len(cases)} WASM/interpreter comparisons passed")


if __name__ == "__main__":
    main()
