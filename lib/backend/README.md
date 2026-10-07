# Backends

The compiler has two code generators:

- `Wasm.Emit` lowers the checked AST directly to relocatable WebAssembly.
- The native path lowers the checked AST and class layout into LOIR, then
  `Native` lowers LOIR to GNU-compatible Intel-syntax x86-64 assembly.

The native backend defaults to whole-interval linear scan for integer, boolean, and
pointer values, using `rbx` and `r12`–`r15`. Spilled values have eight-byte stack
homes. Pointers also have inline shadow-stack root slots for GC safepoints; raw
addresses remain on the stack. Calls follow System V AMD64 with 16-byte stack alignment.
The spill-everything allocation remains available as a comparison baseline.

## Native modules

The library uses qualified subdirectories: `Liveoak_backend.Native` and
`Liveoak_backend.Wasm`. The native entry point remains `Native.program`.

| Module | Responsibility |
| --- | --- |
| `Native` | Coordinate support data, helper functions, and LOIR function emission |
| `Native.Register` | Physical register identities and width-dependent names; byte views use low bytes only |
| `Native.X86` | Typed instructions, memory addresses, labels, and data directives; the only native assembly formatter |
| `Native.Abi` | System V argument placement and alignment; LiveOak object and shadow-frame offsets and symbols |
| `Native.Prepared_function` | Validate and prune functions, retaining their CFG and liveness for allocation and emission |
| `Native.Allocation` | Typed value locations and the permitted register pool |
| `Safepoint` | Save live pointer registers, clear dead roots, and reload relocated survivors at calls |
| `Native.Frame` | Stack homes, root region, return slot, and callee-saved register slots |
| `Native.Support` | Static descriptors, vtables, strings, I/O objects, built-in adapters, and the native entry wrapper |
| `Native.Emit` | LOIR instruction selection, operand access, calls, and function prologues/epilogues |

`Abi` owns every ABI-visible symbol used by native code generation, including
runtime entry points, built-in adapters, data symbols, and libc dependencies.
Runtime and libc calls use the closed `Abi.Runtime_symbol.t` and
`Abi.Libc_symbol.t` variants, converted to linker names with `to_string`.
Output adapters accept only `Runtime_symbol.output` operations. Generated
class, method, and literal symbols remain functions of names or indices;
LOIR call strings are translated at the `Abi.callee_symbol` boundary.
Emitters retain ownership of function-local `.L...` labels only.

`Register.Rax` identifies one physical register. Its width selects `rax`,
`eax`, `ax`, or `al`; callers never provide independently matched name strings.
`X86.load` and `X86.store` take typed registers and addresses, keeping memory
operand shape and spelling out of instruction selection. These helpers emit
directly to a buffer; they do not perform allocation or validate register
clobbers. Instruction selection still uses the original scratch registers.

`Frame` offsets are positive distances below `rbp`. Every home reserves eight
bytes, while scalar loads/stores use four bytes. Only `TPtr` homes belong to
the traced root array; `TAddr` values are wide but untraced. Frame initialization
and runtime push/pop calls remain in `Emit`, separate from layout calculation.
The return slot retains the original backend's placement and lifetime.

`Native.program` prepares each function once with `Prepared_function.create`,
then defaults to `Linear_scan.allocate_prepared`. It returns assembly or a
structured error identifying the failing function. The optional `~allocate`
callback receives the prepared function and returns its allocation; all strategies,
including spill-everything, receive the same validated, pruned representation.
Support metadata and emission use that prepared function. `Safepoint` reuses its
liveness rather than rebuilding analyses. The abstract preparation type keeps the
function, CFG, and liveness together so consumers cannot replace just one of them.

`Emit` reads and writes assigned locations, and `Frame` reserves homes for spilled
values and all pointers. Allocated integers, booleans, and pointers share `rbx`
and `r12`–`r15`; raw addresses stay on the stack. Used callee-saved registers get
full-width save slots, saved before parameter moves and restored after return-value
and shadow-frame cleanup.

`Allocation.validate` checks that declarations match the function. The allocator
must ensure noninterfering lifetimes, including all eager parameter assignments
at function entry. CFG and liveness analyses remain in `Liveoak_ir`; this change
preserves block order. `Prepared_function.create` validates the original CFG before
pruning unreachable blocks and computing liveness. `Linear_scan.allocate_prepared`
runs the basic whole-interval scan from Lecture 11 using those analyses. The
standalone convenience function `Linear_scan.allocate` prepares a raw function
and returns its pruned function and allocation together, or a structured error.

Before scanning, eligible intervals are normalized once into a virtual register,
start, and exclusive end, then sorted by start, end, and virtual-register identity.
Parameters start at zero because the prologue assigns them all before the body.
A last read can share its register with that instruction's result because emission
reads operands before writing the result. A final definition holds its register
through the next position, even if unused, because its write still executes.
The scan expires intervals using these boundaries and spills the latest-ending
interval, preferring the earlier start when ends tie.

Locations apply to the entire function: evicting an interval makes all of its
accesses use a stack home, so no transfer instructions are needed at eviction.
The optional register pool supports smaller allocation experiments. Interval
splitting is not implemented. All functions are allocated before emission, and
support metadata is collected from the prepared, pruned functions.

Following Lecture 11, slide 18, the register pool is restricted to callee-saved
registers. Slide 19 supplies the root synchronization rules below.
Every LOIR call is a GC safepoint. Before argument setup, `Safepoint` stores
live pointer registers into their roots and clears dead roots, including spilled
ones. After the call, it reloads pointers live across the call before assigning
the result. Call results are excluded from reloads. The runtime push/pop helpers
do not collect; their prologue/epilogue calls need no synchronization.

## WebAssembly backend

`Wasm.Emit.program` lowers the checked AST and class layout to a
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
