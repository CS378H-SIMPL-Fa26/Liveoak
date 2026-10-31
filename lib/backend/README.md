# Backends

The compiler has two code generators:

- `Wasm.Emit` lowers the desugared tree directly to relocatable WebAssembly.
- The native path lowers the desugared tree and class layout into LOIR, then
  `Native` lowers LOIR to GNU-compatible Intel-syntax x86-64 assembly.

## Native backend

Each function goes through four stages, in this order:

1. **Trees.** `Tree.build` regrows a LOIR block into expression trees. A
   temporary defined by an operator or a load and read exactly once becomes an
   edge, folded into its reader; variables, temporaries read more than once,
   constants and symbols are leaves. A definition folds only while it is the
   most recent one pending, so no other code runs between its old place and its
   new one. Calls, write barriers and null checks keep their operands as leaves.
2. **Selection.** `Tiling` reduces each tree by maximal munch against the rules
   in `Catalog`: at each node, the rule whose pattern covers the most nodes,
   ties going to catalog order, and a template run after the templates of the
   nodes it exposes. Nonterminals are `Reg`, `Imm`, `Addr`, `Flags` and `Stmt`.
   `Select` drives this per function and produces `Mir`: x86-64 instructions over
   unlimited virtual registers, three-address where the machine is two-address.
   A move derives its value straight into the destination's register, so
   `n = (n + i)` is a single `add`.
3. **Allocation.** `Mir_liveness` analyses the machine code on the LOIR
   control-flow graph, which still describes it: selection keeps every block,
   label and edge. Positions follow the block layout; each operation reads at
   one sub-point and writes at the next, and a value's live ranges, holes
   included, are runs of sub-points. `Linear_scan` allocates them with interval
   splitting: a piece takes a register free over its whole span, or else the
   register whose holders are next used furthest away, and a holder that gives
   it up is cut, at the shallowest block boundary in reach, and waits in its
   stack home until just before its next read that needs a register (a call's
   operands need none). A piece that crosses a call, or holds a parameter while
   the prologue pushes the shadow frame, may hold only a callee-saved register
   (`rbx`, `r12`-`r15`); others prefer the caller-saved `rcx`, `rsi`, `rdi`,
   `r8`, `r9`, `rdx`, `rax`. A piece that crosses a division, or holds its
   divisor, may not hold `rax` or `rdx`. `r10` and `r11` are never allocated.
4. **Rewrite.** `Emit` writes each instruction over its locations at that
   position. Two-address instructions get their fixup: copy the left operand
   into the destination's register, or, when that register holds the right
   operand, commute, negate, or go through `r11`. A value at home is a memory
   operand where x86 allows one and is reloaded into `r10` or `r11` where it
   does not. Where a value's piece changes between two operations, moves go
   between them; where it differs across a control-flow edge, they go at the
   end of the source, at the start of a target with no other way in, or in a
   stub on a critical edge. Stores come first, then loads and register moves at
   once. A value with a single definition is stored home when written, if it
   ever needs its home, so leaving a register costs nothing for it. Calls get
   their argument moves (`Parallel_move`, cycles broken through `r10`), stack
   arguments with 16-byte alignment, and safepoints; division and null checks
   their fixed sequences, except a null check on `this`, which is never null; a
   jump to the next block is dropped.

`native-mir` prints a program's machine code after selection.

### Frames and safepoints

`Frame` lays out, below `rbp`, homes for non-pointers and for pointers live
at no call, the return slot, saves of the callee-saved registers in use, and the
shadow-stack frame. A pointer live before some call is a root with a slot in
the shadow frame, which is also its home. A function with no roots pushes no
shadow frame, and then needs no return slot: its result goes straight to `rax`.

Every call is a safepoint. Before it, `Safepoint` stores each live root held in
a register into its slot; after it, it reloads every root live across the call
from its slot, before the result is stored. Roots in caller-saved registers
never live across a call. A dead root's slot holds null at every call: the
prologue clears every slot a call could find unwritten, a slot is written only
while its value is live, and `Emit` clears it again where the value dies, after
an operation or on an edge. A root live at every call, and written on every
path before the first, is in its slot at each of them, so the prologue skips
it.

### Modules

| Module | Responsibility |
| --- | --- |
| `Native` | Prepare, allocate and emit every function; support data and entry |
| `Native.Tree` | Low-level trees from LOIR blocks |
| `Native.Tiling` | Maximal munch: labelling and reduction over a rule catalog |
| `Native.Catalog` | The x86-64 rules: patterns and templates |
| `Native.Select` | Selection for a whole function, fixed sequences included |
| `Native.Mir` | Machine instructions over virtual registers |
| `Native.Mir_liveness` | Liveness of machine code; what crosses calls |
| `Native.Prepared_function` | Pruned, selected function with its liveness |
| `Native.Allocation` | Each virtual register's location; the register pools |
| `Native.Linear_scan` | Interval construction and the scan |
| `Native.Frame` | Spill homes, roots, return slot and register saves |
| `Native.Safepoint` | Root publication and reload around calls |
| `Native.Parallel_move` | Ordering simultaneous register moves |
| `Native.Emit` | The final rewrite: fixups, spills, calls, prologue and epilogue |
| `Native.Support` | Static descriptors, vtables, strings, I/O objects, built-in adapters, entry wrapper |
| `Native.X86` | Typed instruction and data directive formatting |
| `Native.Abi` | System V placement; LiveOak object and shadow-frame offsets; symbols |
| `Native.Register` | Physical registers and width-dependent names |

## WebAssembly backend

`Wasm.Emit.program` lowers the desugared tree and class layout to a
`Wasm.Assembly.t`. `Wasm.Assembly.to_string` produces LLVM WebAssembly
assembly, which the CLI passes to clang to create a relocatable object.
The linker combines that object with the course runtime.

## Modules

| Module | Responsibility |
| --- | --- |
| `Wasm.Emit` | Lower expressions, statements, methods, constructors, and classes; expose `program` as the public entry point |
| `Wasm.Frame` | Assign variable and temporary locations; generate frame setup and teardown |
| `Wasm.Assembly` | Represent declarations, functions, and data; format assembly |
| `Wasm.Abi_constants` | Define runtime offsets, sizes, pointer types, and symbol names |
| `Wasm.Skeleton` | Supply runtime declarations, entry functions, arithmetic helpers, and static I/O objects |

`Liveoak_ir.Layout` supplies inherited fields, vtable slots, and method targets.
Function bodies are instruction strings. `Wasm.Assembly.Body.block`, `loop`, and
`if_` add the matching LLVM `end_*` delimiters.

## Values and frames

Every value is an `i32`. Object references are linear-memory offsets;
`null` is zero. Objects have a 12-byte header followed by 4-byte fields.
Class descriptors contain the parent, instance size, pointer-field offsets,
and vtable. See the [runtime ABI](../../runtime/runtime-abi.md) for layouts.

Pointer variables live in shadow-stack roots so the moving collector can
update them. Scalars live in Wasm locals. Both use the typed AST's variable
slot, offset by one for the receiver; the unused counterpart stays reserved.

Emission claims temporaries through an immutable `Frame.claimed` count.
`Frame.define` uses the final counts to size the shadow frame and declare
locals. It initializes the roots, registers the frame with `lo_push_frame`,
and releases it with `lo_pop_frame` on exit. Frames use the linker's
`__stack_pointer` stack and are aligned to 16 bytes.

Operands are evaluated left to right into temporaries before being loaded
for a call or binary operation. This keeps pointers rooted while later
operands may trigger collection. `stage` and statement emission accumulate
instruction chunks and flatten once, preserving evaluation order.

A return stores its value in a result local and branches out of the body's
outer block. The shared epilogue releases the frame, then loads the result.
This also avoids LLVM 14's assembler issue with value-carrying branches.

## Lowering rules

| Operation | Emission |
| --- | --- |
| Virtual method call | Evaluate receiver and arguments, check receiver for null, load the vtable slot, then `call_indirect` |
| `super` method call | Direct call to the resolved target |
| `new` | Evaluate arguments, call `lo_alloc`, run the constructor, and yield the rooted object |
| Constructor | Default String fields to `LO_EMPTY_STRING`, then emit delegation and body |
| Pointer field assignment | Call `lo_gc_write_barrier` |
| Scalar field assignment | `i32.store` at the field offset |
| `&`, `\|` | Short-circuit with `Body.if_` |
| Integer `/`, `%` | Call `lo.idiv` or `lo.imod` to handle zero divisors and signed overflow |
| String operations | Call the corresponding `lo_string_*` runtime function |
| Nonempty string literal | Call `lo_string_new` on pooled bytes |
| Empty string literal | Load the static `LO_EMPTY_STRING` address |
| Downcast, `instanceof` | Call `lo_cast_check` or `lo_instanceof` |

Division by zero returns -1; remainder by zero returns the dividend.
`INT_MIN / -1` returns `INT_MIN`, and `INT_MIN % -1` returns zero.
Integer addition, subtraction, and multiplication use wrapping Wasm operations.

`in`, `out`, and `err` are static objects in `.data`. Their methods use
runtime I/O functions and pass the `Output` receiver's destination selector,
so the same entry points write to stdout for `out` and stderr for `err`.

`lo_entry` initializes the runtime and calls `lo.start`. Under its own
one-root frame, `lo.start` constructs `Main`, calls `main`, and returns
its result.

## Assembly format

The output contains declarations, function sections, then data sections.
Functions declare their signatures and locals; data declares alignment,
contents, and size. Literal symbols encode their bytes in hexadecimal.

| Category | Instructions used |
| --- | --- |
| Constants and arithmetic | `i32.const`, `add`, `sub`, `mul`, `div_s`, `rem_s` |
| Comparisons | `i32.eqz`, `eq`, `lt_s`, `gt_s` |
| Overflow guard | `i32.and` |
| Locals and globals | `local.get`, `set`, `tee`; `global.get`, `set` |
| Memory | `i32.load`, `i32.store` |
| Control | `block`, `loop`, `if`, `else`, `br`, `br_if`, `call`, `call_indirect`, `unreachable`, and matching `end_*` |
| Stderr formatter | Additionally `i32.div_u`, `i32.rem_u`, `i32.store8` |

Numeric mnemonics in the table use the `i32.` prefix. Loads and stores carry
byte offsets. Symbolic addresses and vtable entries are resolved by the
linker. The serializer formats the emitted instructions without optimizing
them.

## Verification and references

`test/asm.t` checks representative Wasm assembly. The
[conformance runner](../../test/conformance/README.md) compiles, links, and
executes programs against the runtime; `test/programs/` includes GC stress cases.

The course reference's chapter 7 defines the backend requirements. Further
references are the [WebAssembly instruction syntax](https://webassembly.github.io/spec/core/syntax/instructions.html),
[LLVM assembler examples](https://github.com/llvm/llvm-project/blob/main/llvm/test/MC/WebAssembly/basic-assembly.s),
and [WebAssembly linking conventions](https://github.com/WebAssembly/tool-conventions/blob/main/Linking.md).

## Static-object registration for GC verification

Both entry points call `lo_gc_register_static` after `lo_runtime_init` and before
`lo.start`. Native code registers its pooled StringObjects and the `in`, `out`,
and `err` singletons. WASM registers the singletons; its literals are raw bytes
passed to `lo_string_new`, so they are not static StringObjects. The runtime
registers `LO_EMPTY_STRING` itself. Registration cannot collect and is a no-op
without `gc-verify`.

Link these compiler outputs against the updated runtime exporting
`lo_gc_register_static` (the project's `lo-runtime` revision `d72873c` or later),
including for ordinary release builds. An older runtime archive must be rebuilt
from the updated source; merely relinking an old archive does not add the symbol.
