# WebAssembly back end

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 58–64.

<!-- PDF page 58 -->

Chapter 7
WebAssembly Back End
LO compiles to two targets: native x86-64 (the Target Architecture Reference) and WebAssembly.
This chapter specifies the WebAssembly target — the value model, the linear-memory object layout,
the instruction subset codegen emits, method dispatch, the single-linked-module model, and the
relocatable-object encoding. It is the WASM-side counterpart to the architecture reference, and it
shares the object model and runtime contract documented in the Runtime ABI (the Runtime ABI
chapter).
WebAssembly is a stack machine with structured control flow and a single contiguous linear
memory, not a register machine. The differences from x86-64 are therefore structural rather than
cosmetic: there are no general-purpose registers; control flow is nested blocks rather than labels
and jumps; and code is not addressable — functions live outside linear memory, a pointer can
only denote data, and indirect calls go through a table of function indices rather than through
code addresses. Linear memory itself is a bare, flat byte array starting at offset 0, with none of
the OS-mapped structure an x86-64 process sees (no segments, no page permissions, no ASLR —
the process address space and its .rodata/.bss/stack mappings belong to the operating system’s
loader, which has no counterpart here; the linker simply lays all static data, shadow stack, and
heap into the one array). What does not change is the object model — the 12-byte header, the
class descriptors, the vtables, the shadow-stack GC contract — because that lives in the runtime
ABI and is identical across both back ends.
The debugger project (P4) targets native x86-64 only; the DWARF Subset Reference and the
reference debugger do not apply to the WASM target. WASM is the portable target: the module
runs under any WebAssembly engine, and in this course that normally means the command line
— the conformance harness instantiates the module in a host process and wires up its I/O imports
— with no browser involved. (A browser is just another host; nothing in the target requires one.)
It is the target for the conformance suite and for development without an x86-64 host.
7.1 Target and value model
7.1.1 Target
The target triple is wasm32-unknown-unknown: 32-bit pointers, no host operating system, no standard
library assumed. The reference compiler emits the LLVM wasm32-unknown-unknown relocatable-
object format, the same format wasm-ld consumes (§6).
48

<!-- PDF page 59 -->

7.2. LINEAR MEMORY AND OBJECT LAYOUT 49
7.1.2 The i32 value model
Every LO value is a WebAssembly i32:
• int is an i32 directly (LO int is signed 32-bit, so the WASM and native value widths agree).
• bool is an i32 carrying 0 or 1.
• Every object reference — including String — is an i32 offset into linear memory; null is the
offset 0.
Because all values share one WASM type, function signatures are described by arity alone: a
method of k parameters returning a value has type (i32 × k) → i32; a void method has type (i32
× k) → (). The receiver (this) is the first parameter of every instance method, exactly as in the
native ABI.
7.1.3 What’s excluded
• i64, f32, f64, v128. LO has no 64-bit integer, no float, and no vector type. The one place
64-bit arithmetic would otherwise appear — division’s intermediate — does not arise, because
LO division is 32-bit (i32.div_s), matching the native back end’s cdq; idiv r/m32.
• The WebAssembly GC proposal types (ref, struct, array). LO manages its own heap
in linear memory through the runtime’s Cheney collector; it does not use the engine’s garbage
collector. Objects are bytes in linear memory, not ref values.
• The exception-handling proposal. Baseline WASM has no exceptions; LO aborts are
unreachable traps (§7). An LO-5 try/catch feature brings its own propagation mechanism
(the Runtime ABI chapter §5).
• Threads and atomics. LO is single-threaded; the shared-memory/atomics proposal is out
of scope.
7.2 Linear memory and object layout
WebAssembly programs address a single linear memory — one contiguous, byte-addressable array
that grows in 64 KiB pages. After linking (§6) this one memory holds all of the program’s mutable
and static state:
• the program’s and runtime’s static data (class descriptors, string literals);
• the GC shadow stack (the root set the collector walks, the Runtime ABI chapter §3.3);
• the heap the Cheney collector manages.
The object model is the ABI’s, with the WASM pointer width:
• Object header — 12 bytes on wasm32 (16 on native): class_descriptor (4), gc_bits (4),
flags (4). Fields follow the header; their offsets come from the class descriptor (the Runtime
ABI chapter §2.1).
• Class descriptor — eight i32 fields: name pointer, name length, parent, instance_size,
pointer-offsets pointer, pointer count, vtable size, vtable pointer. Descriptors live in a fixed
segment of linear memory (the WASM analog of native .rodata) and are the primary contract
between codegen and runtime (the Runtime ABI chapter §2.3).

<!-- PDF page 60 -->

50 CHAPTER 7. WEBASSEMBLY BACK END
A field load is i32.load offset=<field_offset> against the object pointer; a field store is
i32.store offset=<field_offset>. A pointer-field store is a bare i32.store, which is exactly
Cheney’s (non-generational) write barrier — so the explicit lo_gc_write_barrier call the ABI doc-
uments (the Runtime ABI chapter §3.4) is behaviorally a no-op for the reference collector and is
omitted on this target.
String bytes are byte-granular — no padding, no 4-byte units. A String object’s
UTF-8 bytes follow its header at their natural byte length (the Runtime ABI chapter §2.2); the
length field records the byte count, and nothing rounds the data up to a multiple of four. WASM’s
i32 value type does not force 4-byte memory access: linear memory is byte-addressable, and the
narrow loads and stores (i32.load8_u, i32.store8) read or write a single byte into or out of an i32.
Student codegen never touches string bytes anyway — every string operation is a runtime entry
point (§3.4 excludes the narrow loads from the codegen subset) — so byte-granular access is the
runtime’s concern, and the runtime’s own string code uses the narrow instructions internally.
7.3 Instruction subset
The subset codegen emits is small and entirely i32. Each instruction is given with its stack effect,
written [a b] → [r]: the stack grows to the right, so in [a b] the value b is the top of stack
(pushed last, popped first) and a sits beneath it. For the non-commutative operations that order
is load-bearing — in i32.div_s, a (pushed first) is the dividend and b (on top) is the divisor.
7.3.1 Arithmetic and comparison
i32.add ; [a b] → [a+b]
i32.sub ; [a b] → [a-b]
i32.mul ; [a b] → [a*b]
i32.div_s ; [a b] → [a/b] i32.rem_s ; [a b] → [a%b] i32.and ; [a b] → [a&b]
i32.or ; [a b] → [a|b]
i32.eqz ; [a] → [a==0] (logical NOT for bool)
i32.eq ; [a b] → [a==b]
i32.lt_s ; [a b] → [a<b] signed
i32.gt_s ; [a b] → [a>b] signed
signed; PARTIAL: traps on b=0 and on INT_MIN/-1
signed remainder; PARTIAL: traps on b=0
Comparisons already push a 0/1 result, so LO Boolean expressions need no SETcc/movzx ma-
terialization step (contrast the native back end, where a comparison sets flags and a separate
setl/movzx produces the integer). Signed operators (div_s, rem_s, lt_s, gt_s) are used throughout,
matching LO’s signed int.
Division boundary cases — the WASM instructions are partial; LO’s operators are
total. LO defines / and % on every operand pair (LiveOak-2 chapter §3.1, following the RISC-V
M-extension convention): x / 0 = -1, x % 0 = x, INT_MIN / -1 = INT_MIN, INT_MIN % -1 = 0. The
WASM spec makes i32.div_s trap on a zero divisor and on the INT_MIN / -1 overflow, and i32.rem_
s trap on a zero divisor (INT_MIN % -1 is defined as 0 — no trap, already matching LO). A bare
i32.div_s/i32.rem_s therefore does not implement LO division: codegen must emit a guard around
each —
• a / b: if b == 0, produce -1; else if b == -1 and a == INT_MIN, produce INT_MIN; else i32.div_
s.

<!-- PDF page 61 -->

7.4. STRUCTURED CONTROL FLOW 51
• a % b: if b == 0, produce a; else i32.rem_s.
Wrap-around +,-
,
is LO’s defined overflow behavior.
* need no guard: i32.add/i32.sub/i32.mul already wrap modulo 2^32, which
7.3.2 Memory, locals, and globals
i32.load offset=N ; [addr] → [mem[addr+N]]
i32.store offset=N ; [addr val] → [] mem[addr+N] ← val
i32.const N ; [] → [N]
local.get i ; push local i (function parameters and locals)
local.set i / local.tee i
global.get / global.set ; the linker-managed __stack_pointer global (shadow stack)
LO locals and parameters live in WASM locals; intermediate values live on the operand stack.
The shadow-stack frame (the GC root set, §5) lives in linear memory and is addressed through the
linker-synthesized __stack_pointer global.
7.3.3 Calls and control flow
call f ; direct call (constructors, super.m(), runtime entry points)
call_indirect type, tbl ; virtual dispatch through the indirect function table (§5)
block / loop / if / else / end
br d ; branch to the d-th enclosing block/loop boundary
br_if d ; conditional br (pops an i32 condition)
return
unreachable ; trap (the WASM abort primitive, §7)
7.3.4 What’s excluded
Everything outside the i32 core: all i64/f32/f64/v128 instructions, memory.grow/memory.size be-
yond the runtime’s own heap management, the GC-proposal and exception-proposal instructions,
table operations beyond the single dispatch table, and the unsigned comparisons (lt_u, gt_u, …)
and narrow byte-granular loads/stores (i32.load8_u, i32.store8, …) except where the runtime’s
own string code needs them internally (§2).
7.4 Structured control flow
WebAssembly has no labels and no jump-to-address; control flow is structured — properly nested
block, loop, and if/else regions — and branches name an enclosing region by its nesting depth
rather than a target address. This is the single largest shape difference from the x86-64 back end,
where if/while lower to cmp/jcc/jmp over flat labels.
• if (c) S1 else S2 lowers to if… else… end, with the condition c on the stack.
• while (c) S lowers to a loop wrapped in a block: the loop body tests c, exits via br to the
enclosing block when c is false, and re-enters via br to the loop at the bottom.
• break lowers to a br that targets the block enclosing the nearest loop. Codegen tracks the
WASM control-nesting depth and the depths of enclosing loops’ exit blocks so that break
emits the correct relative depth.

<!-- PDF page 62 -->

52 CHAPTER 7. WEBASSEMBLY BACK END
Because the structure is enforced by the format, the “fell through to the wrong label” class
of native codegen bug cannot occur here; the corresponding WASM hazard is emitting the wrong
relative depth on a br.
7.5 Calling convention and dispatch
There are no argument registers. Arguments are pushed on the operand stack left-to-right and
consumed by call/call_indirect; a single i32 result is left on the stack. The receiver is always the
first argument.
Virtual dispatch. Instance calls dispatch virtually through the per-class vtable, uniformly
across LO-3’s single classes and LO-4’s hierarchies:
1. load the object’s class_descriptor (i32.load offset=0 on the receiver),
2. load the method’s slot from the descriptor’s vtable,
3. call_indirect through the module’s single indirect function table, with the method’s WASM
type index.
Vtable slot order is parent-first, so an override keeps the parent’s slot — the key dispatch
invariant, identical to the native back end (the Runtime ABI chapter §4.3). The only direct calls
are super.m(...) (statically resolved), constructors, and the runtime entry points.
GC safepoints. Any call may trigger a collection that moves objects, so before each safepoint
call codegen snapshots the function’s live pointer roots (this, pointer parameters, pointer locals)
into its shadow-stack frame in linear memory, makes the call, then reloads the roots from the frame
afterward (the collector may have rewritten the slots). The frame is registered at function entry
with lo_push_frame and unregistered at exit with lo_pop_frame (the Runtime ABI chapter §3.3). A
function that makes no calls carries no frame.
7.6 The linked-module model
The student’s compiler emits the whole LO program as one relocatable WASM object (the
LLVM wasm32-unknown-unknown object format) with unresolved references to the runtime entry
points (lo_alloc, lo_string_concat, …). That object is linked against the runtime’s WASM static
library with wasm-ld (equivalently rust-lld -flavor wasm) into a single module with one linear
memory:
wasm-ld --no-entry --export=lo_entry --allow-undefined student.o liblo_runtime.a -o program.wasm
The linked module exports memory and the synthesized entry lo_entry (() → i32, returning
the program’s exit status); the runtime’s host I/O functions (§7) remain imports, supplied at
instantiation.
A single linked module is required because object pointers are i32 offsets into linear memory:
the student’s static data (class descriptors, string literals) and the runtime’s static data, shadow-
stack region, and heap must all live in one memory, and the linker is what lays them out contiguously
without collision. Two separately-instantiated modules would get separate linear memories with no
way to share pointers.

<!-- PDF page 63 -->

7.7. ENTRY, I/O, AND ABORTS 53
7.7 Entry, I/O, and aborts
Entry. The synthesized lo_entry is the WASM analog of the native C-level main: it calls lo_
runtime_init, allocates new Main() and runs its zero-arg constructor, calls Main.main(), and returns
that int as the process exit status (the Runtime ABI chapter §3.6). The host harness instantiates
the module and calls lo_entry.
I/O. The Input/Output preamble methods lower to the runtime’s I/O entry points, which on
WASM are host-provided imports resolved at instantiation — print_int, read_int, and so on
(the Runtime ABI chapter §3.7). The host also provides host.write_stderr(ptr: i32, len: i32),
which writes len bytes of linear memory at ptr to the process’s stderr; the runtime uses it to emit
abort messages.
Aborts. Each documented native abort (null-receiver dispatch, failed cast, OOM, negative
string-repeat count, …) becomes an unreachable trap on WASM, preceded by the runtime
emitting the documented stderr message through host.write_stderr, in the same format as
native (the Runtime ABI chapter §3.8). The accompanying message is present so the conformance
harness can distinguish abort kinds without relying on link-surviving symbol names.
7.8 Object encoding
The reference compiler owns the relocatable-object encoding directly (it does not shell out to LLVM).
The pieces a reader of the WASM object format will recognize:
• Standard sections — type, import, function, code, data, and datacount — plus the linking
custom section (the symbol table) and the reloc.CODE / reloc.DATA sections that tell wasm-ld
what to patch.
• Symbols. Undefined functions (the runtime calls) are flagged UNDEFINED in the symbol ta-
ble and resolved by the linker against the staticlib; class descriptors and string literals are
data symbols; per-class vtable slots are R_WASM_TABLE_INDEX_I32 relocations against method
symbols.
• LEB128 operands. Integers in the binary are LEB128-encoded. Operands the linker must
patch in place (function indices, memory addresses, type indices) are emitted at a fixed
5-byte width so the linker can overwrite them without moving surrounding bytes.
• Memory and table come from the linker via the env.__linear_memory import and the linker-
synthesized indirect function table.
This level of detail is not required of student codegen — a team may emit textual .wat and
assemble it, or drive a WASM-producing library — but the reference compiler’s hand-rolled encoder
is the ground truth for what a conforming object must contain.
7.9 Out of scope, with pointers
For teams whose LO-5 feature reaches past the baseline target:
• The WebAssembly GC proposal (ref/struct/array and the engine collector) — an al-
ternative to LO’s linear-memory heap; a large change, and incompatible with the native back
end’s shared object model.
• Exception handling (the exnref proposal) — what an LO-5 try/catch would target on
WASM instead of the custom propagation the baseline uses.

<!-- PDF page 64 -->

54 CHAPTER 7. WEBASSEMBLY BACK END
• Threads and atomics (shared memory) — for an LO-5 concurrency feature; pairs with the
native side’s LOCK-prefix forms.
• SIMD (v128) — headline performance, no LO value type; mentioned in the W14.1 production-
toolchain survey.
• The component model and WASI — packaging and a real system interface; the course
uses the bare wasm32-unknown-unknown target with host imports instead.
The subset above is the closure of what the course’s WASM target needs. Anything beyond it
is a deliberate LO-5 choice, documented in the team’s FSD.
