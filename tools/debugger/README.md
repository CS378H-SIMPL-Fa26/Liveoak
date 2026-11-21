# Native instruction stepping

`lo-debug` is a small Linux x86-64 debugger for executables, including those
produced by Liveoak. It launches and owns its target process. It does not attach
to an existing process or change compiler output.

Build and run on **Linux x86-64**:

```sh
make -C tools/debugger
dune exec liveoakc -- native-compile -g program.lo -o program \
  -runtime-lib runtime/rust/target/release/liblo_runtime.a
tools/debugger/lo-debug ./program
```

At the prompt:

```text
stepi          execute one machine instruction
si             alias for stepi
stepi 10       execute up to ten instructions, reporting each stop
pc             show the next instruction's address
continue       resume until a signal, exec event, or exit (alias: c)
help           show commands
quit           kill and reap the target, then exit (alias: q)
```

Commands can also be piped or redirected for repeatable sessions:

```sh
printf 'stepi 5\ncontinue\nquit\n' | tools/debugger/lo-debug ./program
```

## Assumptions and behavior

- The target is a Linux x86-64 executable. This tool does not step LOIR, WASM,
  source statements, or the OCaml tree-walking interpreter. It cannot run
  directly on macOS. Linux containers on Apple Silicon may also lack working
  x86 ptrace support under translation; a real/emulated x86 Linux kernel is
  required in that case.
- A session launches one single-threaded process. Forks, threads, attach,
  software breakpoints, job-control signals, and interactive Ctrl-C handling
  are outside this implementation's scope.
- The initial stop is immediately after successful `exec`, before the first
  instruction executes. For dynamically linked targets this can be inside the
  dynamic loader. `-g` is optional: stepping does not need source debug info.
- `stepi` enters calls and follows the actual branch target. The displayed PC
  is where execution will resume, not the instruction just executed. A jump to
  itself still completes one step. This tool prints addresses, not disassembly.
- Counts must be decimal integers from 1 through 1,000,000. Invalid commands do
  not resume the process. Blank lines do nothing.
- A signal or exec event interrupts a counted step. A pending program signal
  is delivered on the next `stepi` or `continue`; normal kernel single-step
  traps are suppressed. A faulting instruction may stop before completing.
- Exit is reported with the target's exit status or terminating signal. Further
  execution commands report that the process has exited. The debugger remains
  available for `help` or `quit`.
- The target receives `/dev/null` as stdin, so it cannot consume debugger
  commands. Its stdout/stderr remain inherited. Debugger reports use stderr.
  Interactive target input is not supported.
- Quit and command EOF kill and reap a still-running target. `PTRACE_O_EXITKILL`
  also asks the kernel to kill it if the tracer unexpectedly dies. Debugger
  infrastructure/launch errors return 1; missing executable arguments return 2;
  a completed debugger session returns 0 independently of the target status.
- Linux must permit tracing a launched child. In Docker this can require
  `--cap-add SYS_PTRACE --security-opt seccomp=unconfined`.

## Implementation

The child requests `PTRACE_TRACEME` and execs the target. The parent waits for
its initial stop, enables exit cleanup and exec notifications, then reads
commands. Each step issues `PTRACE_SINGLESTEP` and waits for the kernel's result.
`PTRACE_GETREGS` reads RIP; `PTRACE_GETSIGINFO` distinguishes `TRAP_TRACE` and Linux's syscall-step `TRAP_BRKPT` from program-generated
traps (`SI_KERNEL` for `int3`, or `SI_USER`/`SI_TKILL` for sent signals). No breakpoint patching or instruction-length decoder
is needed. Continue uses `PTRACE_CONT`. No runtime submodule edits are required.

## Tests

```sh
make -C tools/debugger test
```

The integration suite requires Python 3, `cc`, `nm`, and permission to trace.
It assembles a static, fixed-address executable and compares actual PCs with
its symbol addresses after each step. It tests variable-length instructions,
both branch outcomes, call/return, counted stepping, exit, unchanged PCs after
invalid commands, a self-loop, illegal instructions, program-generated SIGTRAP,
returning syscalls, exec events, argument forwarding, failed exec, and cleanup on quit/EOF. Exit status also
checks that the call's arithmetic side effect actually occurred.

These are real-process tests. Unsupported ptrace environments fail explicitly;
they are not silently skipped or replaced by mocks.
