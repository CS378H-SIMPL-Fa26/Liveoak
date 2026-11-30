"""Emit paired Linux x86-64 assembly and Wasm from two LiveOak compilers."""
import argparse
from pathlib import Path
import shutil

from run import BUILD, build_wasm, run
from workloads import CASES, LIFETIME_CASES, SEQUENTIAL_CASES, SWEEP_CASES

CHECK_CASES = ("nested_check", "two_branch_check")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("base", "pr", "native-runtime", "wasm-runtime"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--lifetimes", action="store_true", help="prepare the lifetime comparison")
    args = parser.parse_args()
    cases = LIFETIME_CASES if args.lifetimes else (*CASES, *SWEEP_CASES, *SEQUENTIAL_CASES)
    dest = BUILD / "linux"
    dest.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(args.native_runtime, dest / "liblo_runtime.a")
    for variant, compiler in (("base", args.base), ("pr", args.pr)):
        for case in (*cases, *CHECK_CASES):
            program = dest / f"{variant}-{case}"
            assembly = run(compiler.resolve(), "native-asm", "-lo5",
                           f"liveoak/{case}.lo", capture=True)
            program.with_suffix(".s").write_text(assembly)
            module = build_wasm(compiler, args.wasm_runtime, variant, case)
            shutil.copyfile(module, program.with_suffix(".wasm"))


if __name__ == "__main__":
    main()
