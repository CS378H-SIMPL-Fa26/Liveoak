"""Docker dispatch contract tests; pass the built lo_test_runner executable.

Uses fake Docker/uname commands, so no daemon or image downloads are needed.
Run: python3 docker/test_dispatch.py /path/to/lo_test_runner.exe
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

runner = str(Path(sys.argv[1]).resolve())
with tempfile.TemporaryDirectory(prefix="liveoak dispatch ") as directory:
    root = Path(directory)
    (root / "docker").mkdir()
    (root / "docker/Dockerfile").touch()
    (root / "dune-project").touch()
    (root / "suite with spaces").mkdir()
    (root / "bin").mkdir()
    log = root / "calls.jsonl"
    fake = root / "bin/docker"
    fake.write_text("#!" + sys.executable + "\n" + '''
import json, os, sys
with open(os.environ["CALL_LOG"], "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
command = sys.argv[1]
if command == "image": sys.exit(int(os.environ.get("IMAGE_MISSING", "0")))
if command == "build": sys.exit(int(os.environ.get("BUILD_STATUS", "0")))
if command == "run": sys.exit(int(os.environ.get("RUN_STATUS", "0")))
''')
    fake.chmod(0o755)
    uname = root / "bin/uname"
    uname.write_text('#!/bin/sh\ncase "$1" in -s) echo Darwin;; -m) echo arm64;; esac\n')
    uname.chmod(0o755)
    env = dict(os.environ, PATH=str(root / "bin") + ":" + os.environ["PATH"],
               CALL_LOG=str(log))
    for key in ("LO_RUNTIME_LIB", "LO_NATIVE_RUNTIME_LIB"):
        env.pop(key, None)
    args = [runner, "--tests", str(root / "suite with spaces"), "--mode", "native",
            "--level", "LO-3,LO-4", "--jobs", "2", "--timeout", "17",
            "--no-tui", "--verbose", "--out", str(root / "results with spaces")]

    def check(extra=(), **settings):
        log.write_text("")
        result = subprocess.run(args + list(extra), cwd=root,
                                env=dict(env, **settings), capture_output=True, text=True)
        return result, [json.loads(line) for line in log.read_text().splitlines()]

    result, calls = check(RUN_STATUS="7")
    assert result.returncode == 7, result.stderr
    assert [call[0] for call in calls] == ["info", "image", "run"]
    command = calls[-1]
    assert "--platform=linux/amd64" in command
    script = command[-1]
    for item in ("--no-docker", "LO-3,LO-4", "--verbose", "--no-tui", "17",
                 "/output/results with spaces", "cargo", "dune build @install"):
        assert item in script, (item, script)
    assert any("suite with spaces,target=/suite,readonly" in arg for arg in command)

    result, calls = check(IMAGE_MISSING="1", BUILD_STATUS="9")
    assert result.returncode == 9
    assert [call[0] for call in calls] == ["info", "image", "build"]

    archive = root / "custom runtime.a"
    archive.touch()
    result, calls = check(["--docker", "--native-runtime-lib", str(archive)])
    assert result.returncode == 0, result.stderr
    assert "cargo" not in calls[-1][-1]
    assert any("target=/native-runtime.a,readonly" in arg for arg in calls[-1])

    result, calls = check(["--docker", "--no-docker"])
    assert result.returncode == 2 and not calls
    result, calls = check(["--no-docker"])
    assert not calls  # Local validation may fail; Docker must not be invoked.

print("Docker dispatch tests passed")
