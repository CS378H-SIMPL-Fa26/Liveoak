# Glossary and abbreviations

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 6–10.

<!-- PDF page 6 -->

Glossary and Abbreviations
This part defines the terms and expands the abbreviations used across the LiveOak Language
Reference. A reader who meets an unfamiliar term or initialism anywhere in the document can
resolve it here. Where a concept has a normative home elsewhere in the reference, the definition
points to it rather than restating the rules. Cross-references are hyperlinked: italic links go to other
entries in this part, and chapter names link to the chapter itself.
Abbreviations and symbols
• ABI — Application Binary Interface. The binary-level contract between compiled code
and the runtime library: object layout, entry-point signatures, calling convention. See the
Runtime ABI chapter.
• ASLR — Address Space Layout Randomization. The OS randomizes a process’s base ad-
dresses at load time. The course runs the debugger target with ASLR off so that addresses
are reproducible; an LO-5 dynamic-linking feature is specified ASLR-off for the same reason.
• AST — Abstract Syntax Tree. The typed tree the front end produces and codegen lowers.
• CFI — Call Frame Information. The DWARF data (.eh_frame, emitted via .cfi_* assembler
directives) that lets a debugger unwind the stack. The course emits CFI for unwinding only.
• Cheney — Cheney’s algorithm, the reference semispace copying garbage collector. See semi-
space, garbage collector.
• DIE — Debugging Information Entry. The basic node of DWARF .debug_info (a DW_TAG_*
with DW_AT_* attributes).
• DWARF — the debugging-data format that maps machine state back to source (line tables,
variable locations, types). The course emits a documented subset; see the DWARF Subset
Reference chapter.
• DW_LANG_C99, DW_TAG_class_type, DW_AT_*— DWARF constants the emitter uses: LO adver-
tises the C99 language code, models classes as DW_TAG_class_type, and sets attributes (DW_AT_
name, DW_AT_external, …) per the DWARF Subset Reference chapter.
• FSD — Functional Spec Document. The per-team design document for an LO-5 feature; the
place a team records a feature’s grammar, semantics, and implementation impact.
• GC — Garbage Collection / Garbage Collector. The runtime subsystem that reclaims un-
reachable heap objects. See garbage collector, shadow stack, root set.
vi

<!-- PDF page 7 -->

CONTENTS vii
• ISA — Instruction Set Architecture. The architecture a back end targets (x86-64 for native;
WebAssembly for the portable target).
• LEB128 — Little-Endian Base 128. The variable-length integer encoding used throughout
WebAssembly binaries and DWARF.
• LL(2) — a top-down parser class: Left-to-right scan, Leftmost derivation, 2 tokens of look-
ahead. The LO grammar is LL(2); the “Parsing note” in each level’s reference explains the
disambiguations.
• LO — LiveOak, the language this reference documents. See LiveOak.
• LO-0 … LO-5 — the language levels. LO-0 through LO-4 are the fixed course language (the
Grammar chapter is normative); LO-5 is each team’s extension.
• OOM — Out Of Memory. The condition when a heap allocation cannot be satisfied even
after a full collection; the runtime aborts (lo_alloc: out of memory, exit 137). See abort.
• P1 … P53 — grammar production numbers (stable across levels; the Grammar chapter).
Not to be confused with the project numbers below; context distinguishes “production P19”
from “project P3.”
• P2 / P3 / P4 — the course projects: P2 code generation, P3 the runtime, P4 the debugger.
(P-numbers also name grammar productions; see above.)
• PIC / PIE — Position-Independent Code / Position-Independent Executable. Code that
runs correctly regardless of its load address. RIP-relative addressing produces PIC automat-
ically; the dynamic-linking LO-5 feature concerns PIE.
• RIP — the x86-64 instruction pointer. RIP-relative addressing ([rip + symbol]) is the stan-
dard way to reference globals in position-independent 64-bit code.
• .rodata — the read-only data section of a native object (class descriptors, string literals live
here); the WASM analog is a fixed segment of linear memory.
• SDM — (Intel) Software Developer’s Manual, the full x86-64 specification. The Native
x86-64 Back End chapter is a teachable subset of it.
• SIMD — Single Instruction, Multiple Data (vector instructions). No LO value type maps
to it; out of scope on both back ends.
• System V AMD64 ABI — the standard calling convention on Linux x86-64 that LO native
codegen follows (argument registers rdi, rsi, rdx, rcx, r8, r9; result in rax).
• TSO — Total Store Order, the x86 memory model (x86-TSO). Relevant only to an LO-5
concurrency feature.
• UTF-8 — the Unicode encoding LO String values use. String escapes must denote Unicode
scalar values.
• vtable — virtual method table. The per-class array of method entry points that virtual
dispatch indexes; see virtual dispatch.

<!-- PDF page 8 -->

viii CONTENTS
• WASI — the WebAssembly System Interface. Not used; the course targets bare
wasm32-unknown-unknown with host-provided imports.
• WASM — WebAssembly, the portable back-end target. See the WebAssembly Back End
chapter.
• wasm32-unknown-unknown — the WASM target triple: 32-bit pointers, no assumed OS or stan-
dard library.
Glossary
• Abort — a runtime failure that prints a documented message and exits with a specific status
(e.g., a failed cast, a null receiver, OOM). Distinct from a normal return; the exit codes are
the conformance signal. On WASM an abort is an unreachable trap preceded by the message.
• Caller-saved / callee-saved — the register-preservation split in the calling convention.
Caller-saved (volatile) registers may be clobbered by a call; callee-saved registers must be
restored by a function that uses them.
• Class descriptor — the per-class static record (name, parent, instance size, pointer map,
vtable) that the runtime reads to scan, dispatch, and cast. The primary contract between
codegen and runtime (the Runtime ABI chapter).
• Conformance suite — the test corpus a compiler/runtime must pass; the .lo programs and
their expected outputs/exit codes that define correct behavior.
• Effective methods — a class’s own method declarations plus inherited, non-overridden
methods. The set that determines its vtable.
• Entry point— Main.main(). Every LO program declares a Main class with int main(); the
synthesized wrapper (native main / WASM lo_entry) runs it and returns its value as the exit
status.
• Garbage collector — the runtime subsystem reclaiming unreachable objects; the reference
is a Cheney semispace copying collector. Collection may move objects, which is why codegen
maintains a shadow stack.
• Held-out corpus — grading programs not given to students in advance, used to validate a
submission against unseen cases.
• LiveOak (LO) — the small object-oriented teaching language this reference documents,
defined in levels LO-0 through LO-4 with a team extension at LO-5.
• Linear memory — WebAssembly’s single contiguous, byte-addressable memory. After link-
ing it holds the program’s static data, the shadow stack, and the heap; object pointers are
i32 offsets into it. See the WebAssembly Back End chapter.
• Nonterminal / terminal — grammar vocabulary. A nonterminal (written <Name>) expands
via productions; a terminal is a literal token. Productions are numbered P1–P53.
• Override / overloading— overriding redefines an inherited method with the same name,
parameters, and return type (LO permits it). Overloading (same name, different signature)
is not permitted in LO.

<!-- PDF page 9 -->

CONTENTS ix
• Preamble (standard preamble) — the two synthetic classes Input and Output and the
three pre-bound names in, out, err that the compiler injects before user code, giving programs
I/O without a user-visible declaration.
• Production — a single grammar rule (<Nonterminal> → …). The 53 productions are num-
bered stably across levels so citations stay valid (the Grammar chapter).
• Receiver — the object a method is called on: the <ObjName> in obj.method(...), and the
implicit this inside the body.
• Red zone — the 128 bytes below rsp a leaf function may use as scratch without adjusting
rsp (System V). Permitted but not required in LO codegen.
• Relocatable object — a compiled object with unresolved symbol references that a linker
patches. Both back ends emit one (an ELF .o natively; a wasm32 object on WASM) and link
it against the runtime library.
• Root set — the live pointers from which the collector starts tracing: the entries the shadow
stack records for each active frame.
• Safepoint — a point (each call) where a collection may occur, so live roots must be in the
shadow-stack frame. Codegen snapshots roots before a safepoint call and reloads them after.
• Semispace — a copying-collector heap split into two halves; live objects are copied from one
half to the other on collection (Cheney’s algorithm), compacting the heap.
• Shadow stack — the runtime-managed chain of frames recording each function’s pointer
roots, walked by the collector. A frame is registered with lo_push_frame and removed with
lo_pop_frame (the Runtime ABI chapter §3.3).
• Single-linked-module model — the WASM linking model: the student object and the
runtime staticlib are linked into one module with one linear memory, required because i32
object pointers must address a single memory.
• Skeleton — one of the three reference runtime starting points (Rust, Zig, modern C++)
that share the ABI; a team implements the stubbed bodies in P3.
• Stack alignment — the System V rule that rsp is 16-byte aligned at every call. Misalign-
ment faults inside SSE-using libc routines; a canonical codegen bug.
• Subtype (<:) — the reflexive-transitive closure of “directly extends.” T1 <: T2 reads “T1 is
a subtype of T2” (the “is-a” relation); governs assignment compatibility and casts at LO-4
(the LiveOak-4 chapter §3.1).
• Two-build-mode — the debugger build split: the optimized build is what P2 is graded on
(it preserves the register-allocation objective); a separate -g build adds DWARF for P4. The
two share semantics, not codegen detail.
• Type-default — the value a field of a given type holds before explicit initialization (0 for
int, false for bool, the empty string for String, null for class types).
• Virtual dispatch — calling a method by looking it up in the receiver’s vtable at run time
(rather than statically), so the runtime class determines which body runs. Implemented as
an indirect call (call [vtable+slot] native; call_indirect on WASM).

<!-- PDF page 10 -->

x CONTENTS
• Well-formed — satisfying the static-semantic rules of a level (types, name resolution, the
entry-point requirement). An ill-formed program is a compile error.
• Write barrier — code run on a pointer store to keep the collector’s invariants. For the refer-
ence (non-generational) Cheney collector a plain store suﬀices, so the barrier is a documented
no-op.
