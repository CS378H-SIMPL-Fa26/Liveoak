#!/usr/bin/env python3
"""Run P2 conformance tests and reject a spill-everything native backend."""

import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PROBE = """// good test case
// A short arithmetic chain should keep at least one intermediate in a register.
// main method return value: 59
// Author: RaviTejGuntuku (Fall 2026)

class RegisterProbe() {
    int chain(int seed) {
        return (((seed + 11) * 3) - 7);
    }
}

class Main() {
    int main() {
        RegisterProbe target;
        target = new RegisterProbe();
        return target.chain(11);
    }
}
"""


def function_body(assembly, symbol):
    start = re.search(rf"^{re.escape(symbol)}:\s*$", assembly, re.M)
    if start is None:
        raise ValueError(f"Missing assembly symbol: {symbol}")
    end = re.search(rf"^\s*\.size\s+{re.escape(symbol)}\s*,", assembly[start.end():], re.M)
    if end is None:
        raise ValueError(f"Missing .size for {symbol}")
    return assembly[start.end():start.end() + end.start()]


def register(token):
    token = token.strip().lower()
    aliases = {
        "eax": "rax", "ebx": "rbx", "ecx": "rcx", "edx": "rdx",
        "esi": "rsi", "edi": "rdi", "esp": "rsp", "ebp": "rbp",
    }
    if token in aliases:
        return aliases[token]
    if re.fullmatch(r"r(?:[89]|1[0-5])d?", token):
        return token.removesuffix("d")
    if token in ("rax", "rbx", "rcx", "rdx", "rsi", "rdi", "rsp", "rbp"):
        return token
    return None


def register_chains(body):
    """Find arithmetic results reused before ANY memory store or call.

    Track result identities through register copies. A store of an identity
    invalidates all its copies; a load never establishes register residency.
    Reset at control-flow boundaries rather than guessing across branches.
    This is a conservative witness, not a proof of the allocation algorithm.
    """
    live = {}
    origins = {}
    witnesses = []
    serial = 0
    for line_number, raw in enumerate(body.splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line or line.startswith(".") and not line.endswith(":"):
            continue
        if line.endswith(":"):
            live.clear()
            continue
        parts = line.split(None, 1)
        op = parts[0].lower()
        operands = [x.strip() for x in parts[1].split(",")] if len(parts) == 2 else []
        if op in ("call", "ret", "leave") or op.startswith("j"):
            live.clear()
            continue
        if not operands:
            continue
        dest = register(operands[0])
        if op == "mov" and len(operands) == 2:
            source = register(operands[1])
            if "[" in operands[0] and source in live:
                stored = live[source]
                live = {r: value for r, value in live.items() if value != stored}
            elif dest:
                if source in live:
                    live[dest] = live[source]
                else:
                    live.pop(dest, None)
            continue
        if op == "push":
            if dest in live:
                stored = live[dest]
                live = {r: value for r, value in live.items() if value != stored}
            continue
        if op in ("add", "sub", "imul", "lea") and dest not in (None, "rsp", "rbp"):
            if op == "lea":
                if re.search(r"\b(?:rbp|rsp|rip)\b", operands[-1]):
                    live.pop(dest, None)
                    continue
                inputs = re.findall(r"\b(?:r(?:[89]|1[0-5])d?|[re](?:ax|bx|cx|dx|si|di))\b", operands[-1])
            else:
                # Two-operand instructions read their destination; three-operand
                # imul reads only the source operands.
                inputs = operands if len(operands) == 2 else operands[1:]
            for operand in inputs:
                source = register(operand)
                if source in live:
                    witnesses.append({"producer": origins[live[source]],
                                      "consumer": line, "consumer_line": line_number})
            serial += 1
            origins[serial] = line
            live[dest] = serial
            continue
        # Other writes are not evidence of arithmetic residency.
        if dest and op not in ("cmp", "test", "push"):
            live.pop(dest, None)
    return witnesses


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compiler", type=Path, default=ROOT / "_build/default/bin/main.exe")
    parser.add_argument("--runner", type=Path, default=ROOT / "_build/default/bin/lo_test_runner.exe")
    parser.add_argument("--asm-only", action="store_true", help="Skip execution; only run assembly checks")
    args = parser.parse_args()
    args.compiler = args.compiler.resolve()
    args.runner = args.runner.resolve()
    for binary in ([args.compiler] if args.asm_only else [args.compiler, args.runner]):
        if not binary.is_file():
            parser.error(f"Missing {binary}; build bin/main.exe and bin/lo_test_runner.exe first")
    output_root = ROOT / "test-outputs"
    output_root.mkdir(exist_ok=True)
    output = Path(tempfile.mkdtemp(prefix="p2-", dir=output_root))
    suite = output / "suite/LO-3/ValidPrograms"
    suite.mkdir(parents=True)
    tests = sorted((ROOT / "test/programs/LO-3/ValidPrograms").glob("test_*_p2_*.lo"),
                   key=lambda p: int(p.name.split("_")[1]))
    if len(tests) != 11:
        parser.error(f"Expected 11 P2 programs, found {len(tests)}")
    for test in tests:
        (suite / test.name).write_bytes(test.read_bytes())
    probe = suite / "test_19_p2_register_probe.lo"
    probe.write_text(PROBE)
    assembly_dir = output / "assembly"
    assembly_dir.mkdir()
    emission_errors = []
    dumps = {}
    for test in [*tests, probe]:
        result = subprocess.run([str(args.compiler), "native-asm", str(test)], cwd=ROOT,
                                capture_output=True, text=True, timeout=30)
        (assembly_dir / (test.stem + ".stderr")).write_text(result.stderr)
        if result.returncode:
            emission_errors.append(test.name)
            continue
        (assembly_dir / (test.stem + ".s")).write_text(result.stdout)
        dumps[test.name] = result.stdout
    witnesses = []
    allocation_error = None
    if probe.name in dumps:
        try:
            body = function_body(dumps[probe.name], "lo.user.RegisterProbe.chain")
            witnesses = register_chains(body)
            if not witnesses:
                allocation_error = "No arithmetic intermediate reused in a register before spilling (spill-everything or unsupported assembly shape)."
        except ValueError as error:
            allocation_error = str(error)
    else:
        allocation_error = "Register probe failed to emit assembly."
    print(f"Assembly emission: {len(dumps)}/12", flush=True)
    print(f"Register allocation: {'PASS' if witnesses else 'FAIL'}", flush=True)
    if allocation_error:
        print(allocation_error, flush=True)
    execution_status = None
    execution_complete = None
    if not args.asm_only:
        command = [str(args.runner), "--tests", str(suite.parents[1]), "--level", "LO-3",
                   "--mode", "check,interpret,compile,native", "--no-tui", "--verbose",
                   "--out", str(output / "conformance")]
        print("Running check, interpreter, WASM, and native conformance...", flush=True)
        with (output / "execution.log").open("w") as log:
            process = subprocess.Popen(command, cwd=ROOT, stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT, text=True)
            for line in process.stdout:
                print(line, end="", flush=True)
                log.write(line)
            execution_status = process.wait()
        # The existing runner can return zero with infrastructure errors.
        # Require all twelve tests in all four modes to actually pass.
        summary_path = output / "conformance/summary.txt"
        summary = summary_path.read_text() if summary_path.exists() else ""
        counts = re.search(r"passed\s+(\d+)\s+failed\s+(\d+)\s+errors\s+(\d+)\s+skipped\s+(\d+)", summary)
        execution_complete = bool(counts and tuple(map(int, counts.groups())) == (48, 0, 0, 0))
        if not execution_complete:
            print("Execution incomplete or failing: require 48 passes with no errors/skips.", flush=True)
    report = {"assembly_emission_errors": emission_errors,
              "allocation_pass": bool(witnesses), "allocation_error": allocation_error,
              "register_chain_witnesses": witnesses,
              "execution_status": execution_status, "execution_complete": execution_complete,
              "execution_skipped": args.asm_only}
    (output / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"Results: {output}", flush=True)
    return int(bool(emission_errors) or not witnesses or execution_status not in (None, 0)
               or execution_complete is False)


if __name__ == "__main__":
    raise SystemExit(main())
