# Backends

The compiler has two code generators:

Both paths consume LOIR, lowered from the desugared tree and class layout.
`Wasm.Emit` emits relocatable WebAssembly; `Native` emits GNU-compatible
Intel-syntax x86-64 assembly.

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

`Wasm.Emit.program` consumes `Liveoak_ir.Loir.t` and produces a
`Wasm.Assembly.t`. `Wasm.Assembly.to_string` produces LLVM WebAssembly
assembly, which the CLI passes to clang to create a relocatable object.
The linker combines that object with the course runtime.

| Module | Responsibility |
| --- | --- |
| `Wasm.Emit` | Emit LOIR instructions and structured control, class data, literals and built-in adapters |
| `Wasm.Control_flow` | Beyond Relooper translation from reducible CFGs to symbolic blocks, loops and branches |
| `Wasm.Frame` | Assign LOIR value homes, clear dead roots and generate frame setup and teardown |
| `Wasm.Assembly` | Represent declarations, functions, and data; format assembly |
| `Wasm.Abi_constants` | Define wasm32 runtime offsets and symbol names |
| `Wasm.Skeleton` | Supply runtime declarations, exported entry, arithmetic helpers and static I/O objects |

## Values, frames and control flow

Every value is an `i32`. Object references are linear-memory offsets;
`null` is zero. Objects have a 12-byte header followed by 4-byte fields.
Class descriptors contain the parent, instance size, pointer-field offsets,
and vtable. LOIR's logical field and slot indices become byte offsets here.

Each LOIR variable and temporary has a stable home. `TPtr` values live at a
safepoint (a call, write barrier, null check or abort) live in shadow-stack
roots so the moving collector can update them; other pointers, scalars and
untraced `TAddr` values live in Wasm locals, since the collector never runs
while they hold anything. Pointer parameters are copied into roots when live
on entry; all other roots start at null before `lo_push_frame` registers the
frame. A function with no roots, such as a generator resume that only reads
and writes its state object, pushes no frame at all. A backward fixed-point analysis includes
branch successors and loop backedges. Before calls, write barriers and null
checks, the emitter clears every root outside the live set, keeping call
operands and values needed afterwards. Returns clear all roots except the
returned pointer before the frame is released. Root slots are not reused.
Frames use the linker's `__stack_pointer` and are aligned to 16 bytes.

Instructions load operands from homes or constants immediately before use.
Operand reads never allocate, so no pointer waits on the operand stack while
another operand is evaluated. String literals are static String objects with
`LO_STRING_CLASS` headers and UTF-8 bytes, rather than calls to `lo_string_new`.
Null-receiver diagnostics use a separate pool of raw method-name bytes.

`Liveoak_ir.Loir_reducible` validates the CFG, removes unreachable blocks and
repairs multi-entry loops, following LLVM's
[`WebAssemblyFixIrreducibleControlFlow`](https://llvm.org/doxygen/WebAssemblyFixIrreducibleControlFlow_8cpp.html).
It recursively examines SCCs with edges back to each region's header removed,
so irreducible inner loops are visible even inside a reducible outer loop.
Each multi-entry loop gets one selector local and a dispatch header; per-edge
stubs assign the selector only when that edge is taken. Original block bodies
are neither copied nor reordered internally. Ordinary reducible functions
acquire no selectors. The transform is target-independent and reusable after
generator resume lowering introduces mid-loop entry edges.

`Liveoak_ir.Loir_dominators` computes immediate dominators in reverse postorder.
`Wasm.Control_flow` then implements section 5 of Ramsey's
[Beyond Relooper](https://www.cs.tufts.edu/~nr/pubs/relooper.pdf): dominator-tree
children are ordered by descending reverse postorder, loop headers introduce
`loop`, and forward joins follow enclosing `block` forms. Each reachable block
is emitted once. Branch targets remain symbolic until `Emit` resolves them
against the lexical stack of blocks, loops and conditionals. There is no
whole-function dispatcher or dedicated program-counter local.

`Liveoak_ir.Loir_liveness` is recomputed on the repaired CFG, including its
new routing edges, before frame setup or root clearing is emitted. It tracks
every value; `Wasm.Frame` only acts on the ones it roots. A root slot is nulled
once, where its value dies: after the instruction that last reads or writes
it, or at the top of a block it is dead into. Every dead slot therefore holds
null at every safepoint, as the runtime ABI requires, without any clearing at
the safepoints themselves or at returns and aborts. A return stores its
value and exits the frame's outer block using the current lexical depth; the
shared epilogue releases the frame and loads the result.

LOIR supplies source methods, constructors and `lo.start`, including local
and String-field initialization, short-circuit control flow, allocation,
null checks, dispatch loads, runtime calls and pointer write barriers.
The backend supplies the built-in Input/Output adapters absent from LOIR.
Output adapters pass the receiver's stream selector to the runtime.
`lo_entry` initializes the runtime, registers literal objects and the static
`in`/`out`/`err` objects with `lo_gc_register_static`, then calls the lowered
`lo.start`. Raw method-name bytes and metadata are not registered as objects.

Integer `/` and `%` call `lo.idiv` and `lo.imod`. Division by zero returns -1;
remainder by zero returns the dividend. `INT_MIN / -1` returns `INT_MIN`, and
`INT_MIN % -1` returns zero. Addition, subtraction and multiplication wrap.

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

`test/asm.t` checks representative Wasm assembly. Unit tests cover pointer
liveness, static registration, dominance and CFG repair. Synthetic CFG tests
compare source, repaired and structured execution traces, including nested
irreducible loops and generator-style resume edges. The
[conformance runner](../../test/conformance/README.md) compiles, links, and
executes `test/programs/` against the runtime, including GC stress, pointer
liveness, static roots and control-flow regressions.

The course reference's chapter 7 defines the backend requirements. Further
references are the [WebAssembly instruction syntax](https://webassembly.github.io/spec/core/syntax/instructions.html),
[LLVM assembler examples](https://github.com/llvm/llvm-project/blob/main/llvm/test/MC/WebAssembly/basic-assembly.s),
and [WebAssembly linking conventions](https://github.com/WebAssembly/tool-conventions/blob/main/Linking.md).
