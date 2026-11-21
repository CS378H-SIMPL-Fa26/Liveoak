#!/usr/bin/env python3
"""Real-process tests; requires Linux x86-64, ptrace, cc, nm, and Python 3."""
from pathlib import Path
import re
import argparse
import json
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("debugger", type=Path)
parser.add_argument("--prepare", type=Path, help="build fixtures for a separate test machine")
parser.add_argument("--fixtures", type=Path, help="run using previously prepared fixtures")
args = parser.parse_args()
DEBUGGER = args.debugger.resolve()
HERE = Path(__file__).resolve().parent


def checked(*args):
    return subprocess.check_output(args, stderr=subprocess.STDOUT, text=True)


def session(program, commands, *arguments, expected_status=0):
    result = subprocess.run([str(DEBUGGER), str(program), *arguments],
                            input=commands, text=True, capture_output=True, timeout=15)
    assert result.returncode == expected_status, (result.returncode, result.stderr)
    return result.stderr


def steps(output):
    return [int(value, 16) for value in re.findall(r"stopped step pc=0x([0-9a-f]+)", output)]


def build(directory, name, instructions):
    if args.fixtures:
        return directory / name
    source = directory / (name + ".s")
    source.write_text(".text\n.global _start\n_start:\n" + instructions +
                      '\n.section .note.GNU-stack,"",@progbits\n')
    program = directory / name
    checked("cc", "-nostdlib", "-static", "-no-pie", str(source), "-o", str(program))
    return program


def main():
    with tempfile.TemporaryDirectory(prefix="stepi-") as tmp:
        tmp = args.fixtures or args.prepare or Path(tmp)
        tmp.mkdir(parents=True, exist_ok=True)
        control = tmp / "control"
        if not args.fixtures:
            checked("cc", "-nostdlib", "-static", "-no-pie", str(HERE / "control.s"), "-o", str(control))
            labels = {name: int(address, 16) for address, kind, name in
                      (line.split() for line in checked("nm", "-n", str(control)).splitlines())}
            (tmp / "labels.json").write_text(json.dumps(labels))
        else:
            labels = json.loads((tmp / "labels.json").read_text())
        spin = build(tmp, "spin", "spin: jmp spin")
        fault = build(tmp, "fault", "ud2")
        trap = build(tmp, "trap", "int3\nnop")
        argc = build(tmp, "argc", "mov (%rsp), %rdi\nmov $60, %eax\nsyscall")
        syscall = build(tmp, "syscall", "mov $39, %eax\nsyscall\nnop\nmov $60, %eax\nxor %edi, %edi\nsyscall")
        reexec = build(tmp, "reexec", 'lea filename(%rip), %rdi\nxor %esi, %esi\nxor %edx, %edx\nmov $59, %eax\nsyscall\nud2\nfilename: .asciz "/proc/self/exe"')
        raised = build(tmp, "raised", "mov $39, %eax\nsyscall\nmov %eax, %edi\nmov $5, %esi\nmov $62, %eax\nsyscall\nnop\njmp .")
        if args.prepare:
            print(f"Prepared fixtures in {tmp}")
            return
        expected = ["after_nop", "after_mov", "conditional", "not_taken", "taken",
                    "callee", "callee_return", "after_call", "check_result", "exit_setup",
                    "exit_code", "exit_instruction"]
        output = session(control, "stepi\n" * len(expected) + "stepi\nstepi\nquit\n")
        assert f"stopped exec pc=0x{labels['_start']:x}" in output, output
        assert steps(output) == [labels[name] for name in expected], output
        assert "exited status=7" in output, output
        assert "error: process has exited" in output, output
        print("PASS exact PCs: variable-length instructions, branches, call, return, exit")

        output = session(control, "si 100\npc\nquit\n")
        assert steps(output) == [labels[name] for name in expected], output
        assert output.count("exited status=7") == 1, output
        assert "error: process has exited" in output, output
        print("PASS counted steps and alias stop immediately on exit")

        invalid = ["stepi 0", "stepi -1", "stepi +1", "stepi nope", "stepi 1x",
                   "stepi 1000001", "stepi 999999999999999999999999999", "stepi 1 2",
                   "continue 2", "pc 1", "unknown"]
        output = session(control, "\nhelp\npc\n" + "\n".join(invalid) + "\npc\nc\nq\n")
        pcs = re.findall(r"^pc=0x([0-9a-f]+)$", output, re.M)
        assert pcs == [f"{labels['_start']:x}"] * 2, output
        assert output.count("error:") == len(invalid), output
        assert "exited status=7" in output, output
        print("PASS invalid commands do not execute instructions; continue works")

        output = session(spin, "stepi 3\nquit\n")
        assert len(steps(output)) == 3 and len(set(steps(output))) == 1, output
        print("PASS a self-branch completes a step even when PC is unchanged")

        output = session(fault, "stepi 20\nstepi\nquit\n")
        assert "stopped signal=4" in output and "terminated signal=4" in output, output
        assert not steps(output), output
        print("PASS fault stops a counted step; next resume delivers the signal")

        output = session(trap, "stepi 20\ncontinue\nquit\n")
        assert "stopped signal=5" in output and "terminated signal=5" in output, output
        assert not steps(output), output
        print("PASS program SIGTRAP is distinguished from single-step completion")

        output = session(syscall, "stepi 100\nquit\n")
        assert len(steps(output)) == 5 and "exited status=0" in output, output
        assert "stopped signal=" not in output, output
        print("PASS stepping a returning syscall resumes at the following instruction")

        output = session(raised, "stepi 100\ncontinue\nquit\n")
        assert "stopped signal=5" in output and "terminated signal=5" in output, output
        print("PASS a SIGTRAP sent by the program is reported and delivered")

        output = session(reexec, "stepi 40\nstepi\nquit\n")
        assert output.count("stopped exec") == 2, output
        assert len(steps(output)) == 5 and "stopped signal=" not in output, output
        print("PASS exec interrupts a counted step without injecting a program SIGTRAP")

        output = session(argc, "continue\nquit\n", "one", "two")
        assert "exited status=3" in output, output
        print("PASS target arguments are preserved")

        output = session(tmp / "does-not-exist", "", expected_status=1)
        assert "execvp" in output and "target did not stop" in output, output
        print("PASS launch failure is reported")

        # Read /proc's child list while the tracee is stopped, then verify EOF
        # and quit both reap it. This is stronger than checking the parent exit.
        for command in ["", "quit\n"]:
            proc = subprocess.Popen([str(DEBUGGER), str(spin)], stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            first = proc.stderr.readline()
            assert first.startswith("stopped exec"), first
            child_file = Path(f"/proc/{proc.pid}/task/{proc.pid}/children")
            children = child_file.read_text().split()
            assert len(children) == 1, children
            proc.communicate(command, timeout=15)
            assert proc.returncode == 0
            assert not Path(f"/proc/{children[0]}").exists(), "tracee survived debugger exit"
        print("PASS quit and command EOF kill and reap the target")
        print("All instruction-step integration tests passed")


if __name__ == "__main__":
    main()
