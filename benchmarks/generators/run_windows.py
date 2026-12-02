"""Build and measure the pinned LiveOak generator benchmarks on Windows x64."""
import argparse
from datetime import datetime, timezone
import hashlib
import io
import json
import os
from pathlib import Path
import platform
import re
import shutil
from statistics import median
import subprocess
from uuid import uuid4
import zipfile

from run import BUILD, CHECKSUMS, RESULTS, ROOT, write_csv
from run_interpreted import ROUNDS as INTERP_ROUNDS
from run_interpreted import SAMPLES as INTERP_SAMPLES
from run_interpreted import WARMUP as INTERP_WARMUP
from run_linux import ROUNDS, SAMPLES, WARMUP, verify_samples

REPO = ROOT.parents[1]
REVISIONS = {"baseline": "d02c36e763d8d243e2478d91efccaa7b8e68428f",
             "oleg": "b5c0adbeb773bb8d7115c5e29763ae94ffacef8e"}
RUNTIME = "d008eb87c5dafbc5ab7b1f641f0f757009ca488d"
WINDOWS = "x86_64-pc-windows-msvc"
WASM = "wasm32-unknown-unknown"


def snapshot(repository, revision, dest, paths):
    archive = subprocess.check_output(
        ["git", "-C", repository, "archive", "--format=zip", revision, "--", *paths])
    with zipfile.ZipFile(io.BytesIO(archive)) as source:
        source.extractall(dest)


def build_driver(work, variant, targets):
    src = work / variant
    snapshot(REPO, REVISIONS[variant], src, ["lib", "dune-project", "liveoak.opam"])
    bench = src / "bench"
    bench.mkdir()
    # Both pinned libraries use only Core.List and Core.Result, provided by
    # Base. Core also pulls in base_bigstring, which excludes Windows.
    # Resolve those two names locally without rewriting compiler passes.
    aliases = src / "bench_base"
    aliases.mkdir()
    (aliases / "core.ml").write_text("module List = Base.List\nmodule Result = Base.Result\n")
    (aliases / "dune").write_text(
        "(library (name bench_base) (wrapped false) (modules core) (libraries base))\n")
    for library in ("ir", "backend"):
        dune = src / "lib" / library / "dune"
        dune.write_text(re.sub(r"\bcore\b", "bench_base", dune.read_text(encoding="utf-8")),
                        encoding="utf-8")
    libraries = "liveoak_support liveoak_frontend liveoak_sema liveoak_ir"
    stanzas = []
    for name in targets:
        if name == "bench_emit":
            source, deps = ROOT / "windows", "liveoak_backend"
        else:
            source, deps = ROOT, "liveoak_interp mtime.clock.os"
        shutil.copy(source / f"{name}.ml", bench)
        stanzas.append(f"(executable (name {name}) (modules {name}) "
                       f"(libraries {libraries} {deps}))")
    (bench / "dune").write_text("\n".join(stanzas))
    subprocess.run(["dune", "build", "--root", src, "--profile", "release",
                    *[f"bench/{name}.exe" for name in targets]], check=True)
    return src / "_build/default/bench"


def windows_assembly(text):
    """Keep the compiler's SysV instructions; express the image as PE/COFF."""
    directives = {".section .rodata": '.section .rdata,"dr"',
                  ".globl main": ".globl lo_bench_entry", "main:": "lo_bench_entry:"}
    lines = []
    for line in text.splitlines():
        op = line.strip()
        if op.startswith((".type ", ".size ", ".section .note.GNU-stack")):
            continue
        if op in ("jmp dprintf", "jmp write"):
            line = "  jmp lo_bench_unexpected_io"
        lines.append(directives.get(op, line))
    if "lo_bench_entry:" not in lines:
        raise ValueError("missing main in LiveOak native assembly")
    return "\n".join(lines) + "\n"


def runtime_source(work, backend):
    source = work / f"{backend}-runtime"
    submodule = REPO / "runtime"
    if not (submodule / "rust/Cargo.toml").is_file():
        raise SystemExit("Initialize the runtime with git submodule update --init runtime")
    snapshot(submodule, RUNTIME, source, ["rust"])
    crate = source / "rust"
    if backend == "native":
        # Only exported LiveOak functions change calling convention. Rust calls
        # into Windows, and imported platform functions, keep their native ABI.
        for file in (crate / "src").rglob("*.rs"):
            original = file.read_text(encoding="utf-8")
            updated = re.sub(r'(pub (?:unsafe )?extern )"C"( fn lo_\w+\s*\()',
                             r'\1"sysv64"\2', original)
            if updated != original:
                file.write_text(updated, encoding="utf-8")
        shutil.copy(ROOT / "windows/bench_native.rs", crate / "src/bin/bench_native.rs")
    return crate


def native_command(work, crate, stem, assembly):
    asm = work / f"{stem}.windows.s"
    asm.write_text(windows_assembly(assembly), encoding="utf-8")
    target = work / "cargo-native"
    subprocess.run(["cargo", "build", "--release", "--locked", "--target", WINDOWS,
                    "--target-dir", target, "--bin", "bench_native"], cwd=crate,
                   env={**os.environ, "LIVEOAK_BENCH_ASM": str(asm)}, check=True)
    exe = work / f"{stem}.exe"
    shutil.copy2(target / WINDOWS / "release/bench_native.exe", exe)
    return [exe]


def wasm_module(work, runtime, stem, assembly):
    asm, obj = work / f"{stem}.wasm.s", work / f"{stem}.o"
    module = work / f"{stem}.wasm"
    asm.write_text(assembly, encoding="utf-8")
    subprocess.run(["clang", f"--target={WASM}", "-c", asm, "-o", obj], check=True)
    subprocess.run(["wasm-ld", "--no-entry", "--export=lo_entry", "--allow-undefined",
                    obj, runtime, "-o", module], check=True)
    return module


def build_commands(work, engines, prepared):
    commands = {}
    drivers = {}
    compiled = [e for e in engines if e != "interpreter"]
    for variant in REVISIONS:
        targets = ["bench_emit"] if compiled and prepared is None else []
        if variant == "oleg" and "interpreter" in engines:
            targets.append("bench_interpreter")
        if targets:
            drivers[variant] = build_driver(work, variant, targets)

    for backend in engines:
        if backend == "interpreter":
            for case in CHECKSUMS:
                commands[case, backend, "oleg"] = [
                    drivers["oleg"] / "bench_interpreter.exe", ROOT / f"liveoak/{case}.lo"]
            continue
        if backend == "native" or prepared is None:
            crate = runtime_source(work, backend)
        if backend == "wasm" and prepared is None:
            subprocess.run(["cargo", "build", "--release", "--locked", "--lib",
                            "--target", WASM, "--target-dir", work / "cargo-wasm"],
                           cwd=crate, check=True)
            runtime = work / "cargo-wasm" / WASM / "release/liblo_runtime.a"
        for case in CHECKSUMS:
            for variant in REVISIONS:
                stem = f"{variant}-{case}"
                if prepared is not None and backend == "wasm":
                    module = (prepared / f"{stem}.wasm").resolve(strict=True)
                    commands[case, backend, variant] = ["node", "bench_wasm.mjs", module]
                    continue
                if prepared is not None:
                    assembly = (prepared / f"{stem}.s").read_text(encoding="utf-8")
                else:
                    assembly = subprocess.check_output(
                        [drivers[variant] / "bench_emit.exe", backend, ROOT / f"liveoak/{case}.lo"],
                        text=True, encoding="utf-8")
                if backend == "native":
                    command = native_command(work, crate, stem, assembly)
                else:
                    module = wasm_module(work, runtime, stem, assembly)
                    command = ["node", "bench_wasm.mjs", module]
                commands[case, backend, variant] = command
    return commands


def measure(commands):
    rows, summary = [], []
    for interpreted in (False, True):
        keys = sorted(k for k in commands if (k[1] == "interpreter") == interpreted)
        rounds, warmups, count = ((INTERP_ROUNDS, INTERP_WARMUP, INTERP_SAMPLES)
                                  if interpreted else (ROUNDS, WARMUP, SAMPLES))
        for r in range(rounds):
            for key in (reversed(keys) if r % 2 else keys):
                case, backend, variant = key
                samples = verify_samples(commands[key], CHECKSUMS[case], warmups, count)
                for n, result in enumerate(samples, 1):
                    rows.append(dict(workload=case, backend=backend, variant=variant,
                                     round=r + 1, sample=n, **result))
                print(f"{case} / {variant} / {backend}: round {r + 1}/{rounds} passed", flush=True)
        for case, backend, variant in keys:
            times = [r["ns"] / 1e6 for r in rows if
                     (r["workload"], r["backend"], r["variant"]) == (case, backend, variant)]
            summary.append(dict(workload=case, backend=backend, variant=variant, samples=len(times),
                                min_ms=min(times), median_ms=median(times), max_ms=max(times)))
    return rows, summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", choices=("native", "wasm", "interpreter"), action="append",
                        help="repeat to select engines (default: all three)")
    parser.add_argument("--prepared", type=Path, help="use PR 59's prepared .s and .wasm files")
    args = parser.parse_args()
    engines = list(dict.fromkeys(args.engine or ["native", "wasm", "interpreter"]))
    if os.name != "nt" or platform.machine().upper() not in ("AMD64", "X86_64"):
        parser.error("run this benchmark on x86-64 Windows")
    tools = {}
    if "interpreter" in engines or not args.prepared:
        tools.update(git="--version", dune="--version", ocamlopt="-version")
    if "native" in engines or ("wasm" in engines and not args.prepared):
        tools.update(git="--version", cargo="--version", rustc="--version")
    if "wasm" in engines:
        tools.update(node="--version")
        if not args.prepared:
            tools.update(clang="--version")
            tools["wasm-ld"] = "--version"
    missing = [name for name in tools if not shutil.which(name)]
    if missing:
        parser.error("missing from PATH: " + ", ".join(missing))
    versions = {name: subprocess.check_output([name, flag], text=True).strip().splitlines()[0]
                for name, flag in tools.items()}
    if "ocamlopt" in versions and versions["ocamlopt"] != "5.4.0":
        parser.error(f"the pinned revisions require OCaml 5.4.0; found {versions['ocamlopt']}")
    artifacts = {}
    if args.prepared:
        for backend, ext in (("native", "s"), ("wasm", "wasm")):
            if backend in engines:
                for variant in REVISIONS:
                    for case in CHECKSUMS:
                        artifact = args.prepared / f"{variant}-{case}.{ext}"
                        if not artifact.is_file():
                            parser.error(f"missing prepared artifact: {artifact}")
                        artifacts[artifact.name] = hashlib.sha256(artifact.read_bytes()).hexdigest()
    BUILD.mkdir(exist_ok=True)
    work = BUILD / f"win-{uuid4().hex[:12]}"
    work.mkdir()
    try:
        commands = build_commands(work, engines, args.prepared)
        rows, summary = measure(commands)
        import winreg
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,
                            r"HARDWARE\DESCRIPTION\System\CentralProcessor\0") as cpu:
            model = winreg.QueryValueEx(cpu, "ProcessorNameString")[0].strip()
        environment = dict(os=platform.platform(), cpu=model, architecture=platform.machine(),
                           logical_processors=os.cpu_count(), versions=versions, engines=engines,
                           expected_compilers=REVISIONS, runtime_revision=RUNTIME,
                           inputs="provided artifacts" if artifacts else "compiled from source",
                           prepared_sha256=artifacts,
                           compiled=dict(rounds=ROUNDS, warmups=WARMUP, samples=SAMPLES),
                           interpreter=dict(rounds=INTERP_ROUNDS, warmups=INTERP_WARMUP,
                                            samples=INTERP_SAMPLES))
        dest = RESULTS / "windows-liveoak"
        dest.mkdir(parents=True, exist_ok=True)
        staging = work / "results"
        staging.mkdir()
        write_csv(staging, "samples.csv", rows)
        write_csv(staging, "summary.csv", summary)
        (staging / "environment.json").write_text(json.dumps(environment, indent=2) + "\n")
        output = dest / datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        staging.rename(output)
        print(f"Verified {len(rows)} samples. Results: {output}")
    finally:
        shutil.rmtree(work)


if __name__ == "__main__":
    main()
