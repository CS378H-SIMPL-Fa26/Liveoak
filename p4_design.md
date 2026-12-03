# P4: Debug Info and Debugger

## Contributions

- Oleg Pittman, Emily Liang - DWARF emission (compiler `-g`)
- Emily Liang - instruction stepping
- Arnav Jain, Abhinav Peri, Oleg Pittman - debugger `backtrace`
- Noah Schell - scalar `set var` and scalar and reference hardware watchpoints
- Ravi Tej Guntuku - shared REPL and batch frontends and variable inspection commands
- Oleg Pittman - ELF and DWARF reading, breakpoints, return-breakpoint step-over, and follow-up work on inspection and watchpoints

## Overview

`-g` is native only. It changes three things before the backend runs: lowering marks every statement, a LOIR pass keeps every named variable live until its function exits, and allocation keeps every value in its stack home.

## Debug info

We emit the subset in ch. 9 of the LO reference. Generators, which it predates, get no type DIEs.

## Compiler

### Keeping variables observable

In the optimized build a value dies at its last use, and a dead pointer's root slot is nulled at the next call. `Loir_keep_named` puts a `Keep_alive` of the function's source variables before every `Ret` and `Abort`. Liveness sees an ordinary use, so the variables stay live, and roots, until the function exits. The cost is longer object lifetimes: a program that fits a small heap can run out of memory under `-g`.

### Line rows

The debug lowering puts a `Source_line` marker before every statement and at the top of each `while` condition, which the back edge re-runs. Markers occupy liveness positions, so the optimized lowering emits none. `Tree.build` treats a marker as a barrier, which costs nothing since temporaries never cross statements; `Select` passes it through with no uses or defs, and `Emit` prints it as `.loc 1 <line>`.

`prologue_end` also waits for the named locals to hold their defaults, so `break f` shows `c = null`. When no statement follows, it goes on a row of the function's declaration line.

The assembler gives code after the last row that row's line and drops `.loc 1 0`, so compiler-made code comes first, before any row.

### Emitting DIEs

We know of no OCaml library that writes DWARF, so `lib/debug` is ours. LOIR carries what the source declared (`Loir.Source`), since lowering erases it from the instructions. `Build` turns that and the classes into a tree of DIEs whose values are symbolic: labels, lengths between labels, references by id. `Encode` derives the abbreviation table from the distinct entry shapes (a value determines its form) and writes both sections as assembler directives. The assembler resolves every address, `high_pc` length and `stmt_list` offset.

## Debugger

### Frontend

Batch and the `rustyline` REPL share a typed command parser and event formatter. Batch reads a script and stops at the first error with its line number. The REPL reports errors and keeps prompting. The child inherits stdin and sends stdout to stderr, keeping batch stdout for the transcript.

### Reading DWARF

`object` parses the ELF and `gimli` the DWARF and `.eh_frame`. We read only our unit, found by `DW_AT_producer`, skipping the runtime's Rust units, into address-sorted tables of line rows, subprograms, types and globals. Frame rules stay in `.eh_frame` and are evaluated on demand.

### Process control

The engine drives a `Process` trait, backed by ptrace in the debugger and by scripted processes in tests. The child calls `PTRACE_TRACEME` and the parent catches the exec trap with `waitpid`, allowing breakpoints before `run`.

`stepi` uses `ptrace` to execute one machine instruction. At the next stop, the debugger looks up the new `rip` in the DWARF line table to report the source location.

Breakpoints are `int3`s planted only for a `continue` and removed when it stops. `break f` traps at the `prologue_end` row of every subprogram named `f`, one per override; `break file:line` traps at the lowest address of the first statement row at or after that line.

`step` and `next` single-step until `rip` starts a statement row whose line or frame (`rbp`) differs from where the step began. A call into code without a subprogram (the runtime, compiler-made code) is run to its return through an internal breakpoint at the return address, checking `rsp` so a recursive call does not stop early; `next` does the same for every call.

### Inspection

`print` and `info locals` use `PTRACE_GETREGS` and look up `rip` in DWARF and `.eh_frame`. Stable stack homes put variables at the canonical frame address (CFA) plus their `DW_OP_fbreg` offset. We read aligned words with `PTRACE_PEEKDATA` and decode the requested bytes by type. `print` checks locals and parameters before globals. For fields it follows the current, possibly GC-updated pointer and uses the dynamic class's DWARF field offsets. `info locals` lists non-parameters in source order and reports unreadable values individually.

`backtrace` uses `.eh_frame` to unwind to the C entry point and displays the LiveOak frames. It looks up each caller at the return address minus one to report the call site. Arguments come from DWARF locations in each frame, with `this` omitted and references shown as `null` or `<heap>`.

`set var` writes scalar values to variables, fields, registers, and integer memory locations. It also refreshes the watchpoint baselines.

### Watchpoints

`watch` resolves a memory address once and uses one of four x86 hardware watchpoint slots. It reports changes to integer, boolean, and reference slots. Reference watches compare pointer values. A watch stays at its original address across garbage collections. Breakpoints and watches share IDs. Unchanged values are suppressed. 

## Testing

Scripted process tests cover `stepi` source locations, signals, and exit. Opt-in Linux x86-64 integration tests run against a LiveOak executable built with `-g` and check the exact stop sequence: `step` enters the callee, `next` steps over it, and both follow the loop’s statement lines.

Backtrace tests cover malformed frame chains, caller lines, and argument values across recursive calls and constructors.
