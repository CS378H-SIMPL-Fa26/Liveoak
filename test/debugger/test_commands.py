#!/usr/bin/env python3
"""Integration tests for source stepping, breakpoints, backtraces, and inspection."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("debugger", type=Path)
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--prepare", type=Path)
mode.add_argument("--fixtures", type=Path)
args = parser.parse_args()
debugger = args.debugger.resolve()
here = Path(__file__).resolve().parent


def checked(*command):
    return subprocess.check_output(command, text=True, stderr=subprocess.STDOUT)


def run(executable, commands):
    result = subprocess.run([str(debugger), str(executable)], input=commands + "\nquit\n",
                            text=True, capture_output=True, timeout=30)
    assert result.returncode == 0, result.stderr
    return result.stderr


def address(label):
    return f"0x{labels[label]:x}"


def stopped_at(output, reason, label):
    assert f"stopped {reason} pc={address(label)}\n" in output, output


with tempfile.TemporaryDirectory(prefix="debug-commands-") as temporary:
    root = args.fixtures or args.prepare or Path(temporary)
    root.mkdir(exist_ok=True, parents=True)
    fixture, pie, stripped = (root / name for name in ("source", "pie", "stripped"))
    if not args.fixtures:
        checked("cc", "-g", "-nostdlib", "-static", "-no-pie", str(here / "source.s"), "-o", str(fixture))
        checked("cc", "-g", "-nostdlib", "-fPIE", "-pie", "-Wl,--no-dynamic-linker",
                str(here / "source.s"), "-o", str(pie))
        labels = {name: int(start, 16) for start, kind, name in
                  (line.split() for line in checked("nm", "-n", str(fixture)).splitlines())}
        (root / "source-labels.json").write_text(json.dumps(labels))
        shutil.copy2(fixture, stripped)
        checked("strip", "--strip-all", str(stripped))
    else:
        labels = json.loads((root / "source-labels.json").read_text())
    indirect, recursive, fault, invalid_frame = (root / name for name in
                                                 ("indirect", "recursive", "fault-call", "invalid-frame"))
    if not args.fixtures:
        indirect_source = root / "indirect.s"
        indirect_source.write_text((here / "source.s").read_text().replace(
            "call inner", "lea inner(%rip), %rdx\nindirect_call:\n    call *%rdx"))
        checked("cc", "-g", "-nostdlib", "-static", "-no-pie", str(indirect_source), "-o", str(indirect))
        checked("cc", "-nostdlib", "-static", "-no-pie", str(here / "recursive.s"), "-o", str(recursive))
        for path, body in [(fault, "fault_call: call fault\nafter_fault: nop\nfault: ud2"),
                           (invalid_frame, "mov $0x123, %ebp\nbad_frame: nop\nmov $60, %eax\nxor %edi, %edi\nsyscall")]:
            source = path.with_suffix(".s")
            source.write_text(".text\n.global _start\n_start:\n" + body +
                              '\n.section .note.GNU-stack,"",@progbits\n')
            checked("cc", "-nostdlib", "-static", "-no-pie", str(source), "-o", str(path))
    dynamic, reexec = root / "dynamic", root / "exec-call"
    if not args.fixtures:
        dynamic_source = root / "dynamic.c"
        dynamic_source.write_text("__attribute__((noinline)) int helper(int n) { return n + 1; }\nint main(void) { return helper(41); }\n")
        checked("cc", "-g", "-O0", "-fno-omit-frame-pointer", str(dynamic_source), "-o", str(dynamic))
        exec_source = root / "exec-call.s"
        exec_source.write_text('.text\n.global _start\n_start: call replacement\nafter_exec: nop\nreplacement: lea filename(%rip), %rdi\nxor %esi, %esi\nxor %edx, %edx\nmov $59, %eax\nsyscall\nud2\nfilename: .asciz "/proc/self/exe"\n.section .note.GNU-stack,"",@progbits\n')
        checked("cc", "-nostdlib", "-static", "-no-pie", str(exec_source), "-o", str(reexec))
    if args.prepare:
        print(f"Prepared extended debugger fixtures in {root}")
        raise SystemExit(0)

    out = run(fixture, "bt\nc")
    assert re.search(r"#0 .*<_start", out) and "#1 " not in out, out
    assert "exited status=44" in out, out
    print("PASS initial-entry backtrace does not mistake argc for a return address")

    out = run(fixture, "b outer_line\nc\nstep\nstep\nbt\nc")
    stopped_at(out, "breakpoint 1", "outer_line")
    stopped_at(out, "source-step", "call_site")
    stopped_at(out, "source-step", "inner")
    assert re.search(r"#0 .*<inner", out) and re.search(r"#1 .*<outer", out), out
    assert "exited status=44" in out, out
    print("PASS source step enters calls; backtrace works before the callee prologue")

    out = run(fixture, "break fixture.lo:11\nc\nnext\np $rax\nnext\np $rax\nc")
    stopped_at(out, "breakpoint 1", "call_site")
    stopped_at(out, "next", "after_inner")
    stopped_at(out, "next", "outer_end")
    assert "$rax = 0x2b (43)" in out and "$rax = 0x2c (44)" in out, out
    assert "exited status=44" in out, out
    print("PASS file:line breakpoint and next skip the callee and preserve its side effects")

    out = run(fixture, "b call_site\nb inner_body\nc\nn\nbt\nsi\np $rax\nc")
    stopped_at(out, "breakpoint 2", "inner_body")
    assert re.search(r"#0 .*<inner", out) and re.search(r"#1 .*<outer", out), out
    assert re.search(r"#2 .*<_start", out), out
    assert "$rax = 0x2b (43)" in out and "exited status=44" in out, out
    print("PASS user breakpoint interrupts next; backtrace and stepi work at the stopped breakpoint")

    out = run(fixture, "b call_site\nb after_inner\nc\nnext\ninfo breakpoints\nc")
    stopped_at(out, "breakpoint 2", "after_inner")
    assert "breakpoint 2 " in out and "exited status=44" in out, out
    print("PASS temporary next breakpoint preserves a user breakpoint at the same address")

    out = run(fixture, "b repeat\nc\np $rcx\nc\np $rcx\nc\np $rcx\nc")
    assert out.count("stopped breakpoint 1") == 3, out
    for number in (3, 2, 1):
        assert f"$rcx = 0x{number:x} ({number})" in out, out
    assert "exited status=44" in out, out
    print("PASS continue reinstalls breakpoints and executes the original instruction once")

    out = run(fixture, "b repeat\nb repeat_branch\nc\nsi\ndelete 1\ndelete 2\ninfo breakpoints\nc")
    stopped_at(out, "step", "repeat_branch")
    assert "no breakpoints" in out and "exited status=44" in out, out
    print("PASS neighboring breakpoint bytes survive patching; delete restores pending and installed instructions")

    out = run(fixture, "b inner_body\nb inner_body\ninfo breakpoints\nc\ndelete 1\nsi\nc")
    assert "breakpoint 2" not in out and "exited status=44" in out, out
    print("PASS duplicate breakpoints reuse IDs and deletion while stopped permits normal execution")

    out = run(fixture, "p 42\np -1\np sample\np *sample\nx sample 1\nregisters\ninfo registers\nb missing\nb fixture.lo:999\nb *0\np missing\np *0\nx 0\nx sample 65\ndelete 99\nc")
    assert "42 = 0x2a (42)" in out and "*sample = 0x7b (123)" in out, out
    assert "-1 = 0xffffffffffffffff (-1)" in out, out
    assert "0x000000000000007b" in out and "rip=" in out, out
    assert "named locals are unavailable" in out and out.count("error:") == 8, out
    assert "exited status=44" in out, out
    print("PASS register/value/memory prints and invalid locations do not corrupt execution")

    out = run(pie, "b outer_line\nc\nstep\nnext\np $rax\nc")
    assert "stopped breakpoint 1" in out and "fixture.lo:11" in out, out
    assert "stopped next" in out and "$rax = 0x2b (43)" in out, out
    assert "exited status=44" in out, out
    print("PASS PIE symbols and source addresses account for runtime load bias")

    out = run(stripped, f"b *{address('call_site')}\nc\nnext\np $rax\nc")
    stopped_at(out, "next", "after_inner")
    assert "$rax = 0x2b (43)" in out and "exited status=44" in out, out
    print("PASS stripped executables use address breakpoints and instruction-level next")
    out = run(indirect, "b indirect_call\nc\nnext\np $rax\nc")
    assert "stopped next" in out and "fixture.lo:12" in out, out
    assert "$rax = 0x2b (43)" in out and "exited status=44" in out, out
    print("PASS next decodes and steps over indirect calls")

    out = run(recursive, "b recursive_call\nc\ndelete 1\nnext\np $rax\nc")
    assert "stopped next" in out and "$rax = 0x2 (2)" in out, out
    assert "exited status=3" in out, out
    print("PASS next ignores recursive visits to the same return address at deeper stack frames")

    out = run(fault, "b fault_call\nc\nnext\nx after_fault\ninfo breakpoints\nc")
    assert "stopped signal=4" in out and "terminated signal=4" in out, out
    assert re.search(r"0x[0-9a-f]+: 0x[0-9a-f]+90\n", out), out
    assert "breakpoint 2" not in out, out
    print("PASS a fault interrupts next, removes its temporary trap, and preserves signal delivery")

    for commands in ["b inner\nc\nsi\nbt\nc", "b inner_return\nc\nbt\nc"]:
        out = run(fixture, commands)
        assert re.search(r"#0 .*<inner", out) and re.search(r"#1 .*<outer", out), out
        assert re.search(r"#2 .*<_start", out) and "exited status=44" in out, out
    print("PASS backtrace handles stops midway through the prologue and after leave")

    out = run(invalid_frame, "b bad_frame\nc\nbt\nc")
    assert "backtrace stopped: unreadable frame" in out and "exited status=0" in out, out
    print("PASS unreadable frame chains produce a partial backtrace without crashing")
    out = run(reexec, "b _start\nc\nnext\ninfo breakpoints\nsi")
    assert out.count("stopped exec") == 2 and "no breakpoints" in out, out
    assert "stopped signal=" not in out and "stopped step" in out, out
    print("PASS exec during next discards both user and temporary breakpoints safely")

    out = run(dynamic, "b helper\nc\nbt\nnext\np $rax\nc")
    assert re.search(r"#0 .*<helper", out) and re.search(r"#1 .*<main", out), out
    assert "$rax = 0x2a (42)" in out and "exited status=42" in out, out
    print("PASS dynamically linked C executable resolves PIE symbols from the initial loader stop")
    print("All extended debugger integration tests passed")
