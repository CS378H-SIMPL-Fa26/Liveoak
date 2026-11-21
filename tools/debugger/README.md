# Native debugger

`lo-debug` launches a single-threaded Linux x86-64 executable and stops at its
entry point. Build on Linux with a C compiler, elfutils (`libdw`/`libelf`), and
Capstone; tests also need Python 3 and binutils:

```sh
# Debian/Ubuntu dependencies
sudo apt-get install build-essential libdw-dev libelf-dev libcapstone-dev python3 binutils
make -C tools/debugger
dune exec liveoakc -- native-compile -g program.lo -o program \
  -runtime-lib runtime/rust/target/release/liblo_runtime.a
tools/debugger/lo-debug ./program
make -C tools/debugger test
```

## Commands

| Command | Behavior |
|---|---|
| `stepi [N]`, `si [N]` | Execute up to N machine instructions; default 1. |
| `step`, `s` | Advance to the next available source location, entering calls. |
| `next`, `n` | Advance source location while stepping over direct or indirect calls. |
| `break LOCATION`, `b LOCATION`, `breakpoint LOCATION` | Set a breakpoint at `*0xADDRESS`, an ELF symbol, or `file:line`. |
| `delete ID` | Remove a breakpoint and restore its instruction. |
| `info breakpoints` | List user breakpoints. |
| `backtrace`, `bt` | Show a frame-pointer backtrace with available symbols and locations. |
| `print VALUE`, `p VALUE` | Print a number, `$register`, symbol address, or eight-byte `*address` value. |
| `x ADDRESS [COUNT]` | Print 1–64 eight-byte memory words; addresses can be registers or symbols. |
| `registers`, `info registers` | Print general-purpose registers, RIP, and flags. |
| `pc` | Print the next instruction's address. |
| `continue`, `c` | Resume until a breakpoint, signal, exec event, or exit. |
| `help` | Show commands. |
| `quit`, `q` | Kill and reap the launched target, then exit. |

Example: `b lo.user.Main.main`, `continue`, `step`, `next`, `bt`, `p $rax`,
`x $rbp 2`. Commands may also be piped to stdin.

## Semantics and limits

- This is native Linux x86-64 debugging, not LOIR/WASM or interpreter stepping.
  macOS is not supported directly. Translated x86 Docker processes on Apple
  Silicon may lack ptrace support; the integration suite was run under a full
  x86 Linux kernel in QEMU. Linux must permit tracing a launched child.
- One process/thread is supported. Attach, fork/thread tracking, watchpoints,
  interactive Ctrl-C handling, and job-control signals are outside scope.
- **Liveoak currently emits function-level line mappings, not statement-level
  mappings or local-variable DWARF.** Step/next follow those available mappings;
  finer stepping requires `stepi`. With no line info they perform one instruction
  step, with `next` still stepping over a call. Named LO locals, object pretty
  printers, and arbitrary expressions are not supported; inspect registers and
  raw memory instead. `print symbol` prints its address, not its contents.
- The initial stop can be in the dynamic loader. Symbol/source lookup covers
  the main executable, including PIE relocation; shared-library frames may show
  only addresses. Stripped executables still support address breakpoints and
  instruction stepping. `-g` is required for source locations, not instruction
  stepping. Ambiguous symbol names or file basenames are rejected.
- Backtraces require conventional RBP frame chains (as emitted by Liveoak).
  Common prologue/epilogue stops are handled; omitted frame pointers, nonstandard
  prologues, and optimized frames can yield partial traces. No DWARF-CFI unwinder
  or inline-frame reconstruction is provided. Unreadable/cyclic chains stop with
  a diagnostic; the trace is capped at 64 frames.
- Breakpoints are software `int3` patches; raw addresses must be instruction
  boundaries. Duplicate locations reuse IDs. The original byte and RIP are
  restored at a hit; resuming executes the instruction once before reinstalling
  the trap. User breakpoints inside callees interrupt `next`. Its temporary
  return breakpoint is removed on interruption and checks RSP to distinguish
  recursive visits. There are 128 slots, including temporary breakpoints.
- Source stepping stops on a changed location, unavailable location, or a
  backward/self edge to the starting PC; it has a one-million-instruction limit.
  A long-running callee or blocking syscall can still keep `next` waiting.
  `stepi` counts must be decimal integers from 1 through 1,000,000.
- A signal or exec event interrupts stepping. Pending program signals are
  delivered on the next resume; kernel step notifications are suppressed.
  Exec clears old breakpoints and reloads the new executable's metadata.
  Exit reports the target status; later execution commands report that it exited.
- The target gets `/dev/null` as stdin so it cannot consume debugger commands;
  its stdout/stderr are inherited. Debugger reports use stderr. Interactive
  target input is not supported. Quit/EOF kills and reaps the target;
  `PTRACE_O_EXITKILL` also covers unexpected tracer death.
- A debugger session returns 0 independently of target status, infrastructure
  errors return 1, and missing executable arguments return 2. Bad interactive
  commands report an error without resuming execution.

## Implementation and tests

`lo_debug.c` owns process control, breakpoint patches, signal classification,
stepping, frame walking, and inspection. Capstone decodes call instructions;
`debug_info.c` loads ELF symbols and DWARF line ranges with elfutils. No compiler
or runtime submodule changes are needed.

`test_stepi.py` tests exact PCs, control flow, traps, syscalls, exec, and process
cleanup. `test_commands.py` adds source locations, repeated/adjacent breakpoints,
deletion, recursive/indirect calls, interruption of next, frame-boundary
backtraces, inspection errors, PIE, and stripped executables. These are actual
traced processes, not mocks; unsupported environments fail rather than skip.
Both scripts support `--prepare DIR` and `--fixtures DIR` for building fixtures
outside a test VM and running the same assertions inside it.
