# P2 codegen tests

The eleven contributed programs are copied into `programs/LO-3/ValidPrograms/`
as tests 8–18 with a `p2_` descriptor. They use only LO-3 features and therefore
also run through the LO-4 compiler. Each original header and author is preserved.

From the Liveoak repository root:

```sh
opam exec -- dune build bin/main.exe bin/lo_test_runner.exe
python3 test/p2_codegen.py
```

Checker regression tests run with `python3 test/test_p2_codegen_checker.py`.

The harness stages just these programs plus a small arithmetic allocation probe,
then uses the existing conformance runner to check the declared return codes in
check, interpreter, WASM, and native modes. On macOS, the runner uses the course
Docker image for execution; Docker must be running. It builds the current source
and runtime inside the container. The assembly dumps use the host compiler built
by the first command.

The probe computes `((seed + 11) * 3) - 7`. The assembly check requires at least
one arithmetic result to reach a subsequent arithmetic instruction through
registers without being stored to memory in between. Register copies are allowed;
loads, immediate values, stack-pointer arithmetic, and callee-save pushes do not
count as evidence. Calls, branches, and labels reset tracking. The check examines
only `lo.user.RegisterProbe.chain`, so runtime wrappers cannot satisfy it.

This rejects a spill-everything baseline. It is a conservative check for
register residency, not proof that the compiler implements linear scan. A changed
assembly dialect or an unrecognized selection pattern may require updating the
checker. The 24-live-local program independently checks correct behavior under
register pressure; the harness does not enforce a particular spill policy or count.

Every run saves the suite, assembly, execution log, conformance results, and a
machine-readable `report.json` in a fresh `test-outputs/p2-*` directory. The harness
exits nonzero on assembly emission failure, absence of a register-residency witness,
or conformance-runner failure. It also requires 48 passing jobs (12 programs in
four modes), so infrastructure errors or skipped tests cannot pass silently.
Inspect `conformance/summary.txt` for individual
execution results. `--asm-only` skips execution and is useful for allocator work;
its report explicitly records that execution was skipped.
