# DWARF subset reference

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 75–83.

<!-- PDF page 75 -->

Chapter 9
DWARF Subset Reference
This document specifies the subset of DWARF debugging information that the LO toolchain emits
and consumes. It is the contract for debug info the way the Native x86-64 Back End chapter
is the contract for the instruction set: it states exactly what the reference compiler writes into
a native LO binary (P2), what the reference debugger reads back out (P4), and therefore what a
student’s debugger may assume and what a student’s compiler must produce. It is deliberately small.
The DWARF standard (DWARF 5, the current edition, runs to roughly 460 pages) describes a
format general enough to carry C++ templates, Fortran COMMON blocks, optimized-code location
lists, and split debug objects. LO needs almost none of that. The subset here is the closure of
what a source-level debugger for a single-threaded, unoptimized-for-debugging, class-based language
actually requires — and explicitly nothing more.
The matching narrative text for P4 is Brand, Building a Debugger (No Starch, 2025), which
works in x86-64/Linux DWARF throughout; this document is the LO-specific companion to it,
pinning the producer/consumer contract that Brand leaves implementation-defined.
9.1 Scope and philosophy
Three properties keep the subset small, and each is a deliberate choice rather than an accident of
the current implementation. They are stated up front because every later section leans on them.
DWARF version 5. The compiler emits DWARF 5 and the debugger parses DWARF 5.
DWARF 4 was considered and rejected: 5 is what current GCC and LLVM emit by default on
Linux, it is what gdb/lldb and Brand’s examples assume, and its .debug_line header and DW_FORM_
line_strp handling are the forms a student will see when they run readelf --debug-dump or objdump
-g on a reference binary to check their own work. Holding the producer and consumer to one version
removes a class of version-skew confusion in the hardest project of the course.
Frame-pointer-based, debug-friendly code. The native binaries that carry DWARF are
built in a debug configuration in which rbp is always a true frame pointer (never omitted, never
repurposed as a general register) and every named parameter and local has a canonical home slot in
the stack frame. This is the -O0 -g posture, and it is what makes the location and frame-unwinding
subsets trivial: every variable lives at a fixed offset from a single frame base, and every frame can be
unwound by one rule. Concretely, the reference compiler has two build modes: a default optimized
build (full linear-scan register allocation, no DWARF — the build P2 is graded against, where the
register allocator is itself the learning objective) and a -g debug build (frame pointer guaranteed,
named locals pinned to their home stack slots, DWARF sections emitted). The binaries that carry
the debug info described here are the -g output, and P4 debuggees are built with -g; so the register
65

<!-- PDF page 76 -->

66 CHAPTER 9. DWARF SUBSET REFERENCE
allocator keeps its full role in the graded build while the debugger contract stays one DW_OP_fbreg
per local. The alternative — emitting optimized code with .debug_loc/.debug_loclists location
lists so a variable can be “in rsi here, on the stack there” — was rejected for the reference and
student debuggers alike: it multiplies the parser and the evaluator without teaching anything P4
is about.
LO’s own simplicity. LO is single-threaded, so there is no thread or LWP dimension to the
debug info. LO scoping is flat — block-local declarations are hoisted to the enclosing method or
constructor (a locked grammar decision), so a function’s locals are all visible for its whole body
and the debug info needs no nested lexical-scope structure. LO performs no inlining at the debug
optimization level, so every machine instruction belongs to exactly one source function. Each of
these erases a whole DWARF facility (.debug_line’s no concept of inline contexts; no DW_TAG_
lexical_block; no DW_TAG_inlined_subroutine) that a general compiler would need.
The sections the compiler emits, and no others:
• .debug_abbrev — the abbreviation table the .debug_info entries reference.
• .debug_info — the DIE tree (§4).
• .debug_line — the line-number program (§3).
• .debug_str / .debug_line_str — string tables for names and file paths, as needed. The pro-
ducer MAY instead write .debug_info strings inline as DW_FORM_string (.asciz) and emit no
.debug_str — a standard DWARF 5 encoding every consumer reads identically; the con-
sumer must accept both forms. (The reference emitter inlines .debug_info strings and lets as
produce .debug_line_str for the line program’s file/dir table.)
• .eh_frame (with .eh_frame_hdr) — call-frame information for unwinding (§6).
The -g debug object is assembled with as --gdwarf-5 so the as-built .debug_line/.eh_frame
are DWARF 5 too, matching the hand-emitted .debug_info/.debug_abbrev. The default (non--g)
build emits no debug directives, so its assembly is unaffected.
.debug_frame is not separately emitted: .eh_frame carries the same CFI in the form the platform
unwinder and Brand’s examples already use, and duplicating it into .debug_frame buys nothing
for LO. Everything else DWARF defines — .debug_loclists, .debug_rnglists beyond a trivial
case, .debug_macro, .debug_pubnames/.debug_names, .debug_addr/split DWARF, DWARF64 — is
excluded (§8).
9.2 The compilation model the debug info describes
The debug info is only meaningful against the code shape the Native x86-64 Back End chapter
§4–§5 already fixes. Restating the parts the debugger relies on:
Every function uses the standard frame-pointer prologue and epilogue:
push rbp
mov rbp, rsp
sub rsp, <frame_size> ; frame_size keeps rsp 16-byte aligned at calls
...
leave ret
; or: mov rsp, rbp ; pop rbp
After the prologue, the frame is fully described by rbp: the saved caller rbp is at [rbp + 0], the
return address at [rbp + 8], stack arguments seven and beyond at [rbp + 16], [rbp + 24], …, and
every named local and the home slot of every register-passed parameter at a negative offset [rbp

<!-- PDF page 77 -->

9.3. .DEBUG_LINE — ADDRESSES TO SOURCE LINES 67
- k]. The shadow-stack frame the runtime requires (the Runtime ABI chapter §3.3) is one more
local in this region; the debug info does not describe its internal structure, but it does describe the
ordinary named locals that sit alongside it.
Because rbp is a guaranteed frame pointer, the Canonical Frame Address (CFA, in DWARF’s
vocabulary) of a function — the value of rsp just before its call entered, i.e. the address one past
its return-address slot — is rbp + 16 everywhere in the body. This single fact is what collapses
both the location subset (§5) and the CFI subset (§6) to near-constants.
9.3 .debug_line — addresses to source lines
.debug_line is the table the debugger uses to answer the two questions source stepping and
file:line breakpoints require: what address does foo.lo:12 start at and what source line is this
address in. It is a standard DWARF 5 line-number program; the subset constrains only which
optional features appear.
• Granularity is line, not column. The compiler tracks the source line of each statement
boundary and emits a row at each. DW_LNS_set_column is not emitted and the debugger ignores
any column it sees; LO breakpoints and stepping are line-addressed. Column tracking was
considered and rejected as cost without P4 payoff — Brand’s stepping model is line-based,
and LO statements are not densely packed on lines.
• prologue_end is emitted. Each function’s line program marks the first instruction after the
prologue (after sub rsp, … and the lo_push_frame setup) with prologue_end. This is what
lets break Foo.bar and break foo.lo:N on a function’s opening line stop at the point where
parameters and the frame base are live, rather than at the push rbp where reading a local
would yield garbage. Getting this right is the difference between “locals work at a function-
entry breakpoint” and a subtle, often-reported student bug; the reference compiler emits it
and the reference debugger honors it.
• is_stmt is set on the recommended-breakpoint rows (statement boundaries).
• Every source statement that emits code gets a row — including terminator-only
statements. A statement that lowers to control flow over an already-materialized value
(return <local>;, if (<bool-var>)) may push no instruction of its own before its block ter-
minator; the producer still emits that statement’s line row immediately before the terminator
(the reference emitter carries the line on the block for this case), so source stepping never
skips it.
• One line-program sequence per compilation unit (not one per function), terminated
by a single end_sequence. The LO program is one CU, so its functions share one sequence;
prologue_end is therefore the only per-function delimiter in .debug_line, and there is
no per-function end_sequence. The consumer relies on this: a stop’s source line is found by
the line table row whose address exactly matches (row-at-boundary), not by “greatest row
address ≤ pc” — the latter would alias across the gap between one function’s last row and the
next function’s first. The debugger treats the CU’s single end_sequence address as one-past
the unit’s code and never plants a breakpoint there.
• The opcodes that appear are the ordinary ones: the special opcodes (the combined
line+address advance), DW_LNS_copy, DW_LNS_advance_pc, DW_LNS_advance_line, DW_LNS_set_
file, DW_LNS_negate_stmt, DW_LNS_set_prologue_end, and the extended DW_LNE_set_address /
DW_LNE_end_sequence. No vendor opcodes; no DW_LNE_define_file (the file table is in the v5
header).

<!-- PDF page 78 -->

68 CHAPTER 9. DWARF SUBSET REFERENCE
The file and directory tables live in the DWARF 5 line-program header and reference .debug_
line_str. For an LO program the file table is small — one entry per .lo source file in the compi-
lation.
9.4 .debug_info — the DIE tree
.debug_info carries a single compilation unit per LO program (the reference compiler compiles the
whole program as one unit; there is no separate compilation / linking of multiple .debug_info CUs
in the base course). The DIE vocabulary is the following closed set.
9.4.1 The compilation unit
DW_TAG_compile_unit is the root, carrying:
• DW_AT_producer — an identifying string (e.g. loc <version>), for the student who runs readelf
on a reference binary.
• DW_AT_language — the value is DW_LANG_C99, used as the nearest standard code whose value-
formatting conventions (signed decimal ints, byte-sized booleans, C-style pointers) match LO
and that every debugger already knows how to render. A private/user language code was
considered and rejected: off-the-shelf tooling (gdb, readelf) would not know how to format
values, which defeats the “check your work with a real tool” affordance.
• DW_AT_name, DW_AT_comp_dir — the primary source file and the compilation directory. Emit DW_
AT_name as a path the debugger can resolve relative to DW_AT_comp_dir rather than an absolute
build path: the debuggee is typically debugged on a different host from the one it was built
on (the P4 box vs. the build machine), and an absolute build path leaves the debugger able
to resolve line numbers but unable to display source text.
• DW_AT_low_pc / DW_AT_high_pc — the code range of the unit.
• DW_AT_stmt_list — the offset of this unit’s program in .debug_line.
9.4.2 Functions
Each LO method, constructor, and the synthesized main wrapper is one DW_TAG_subprogram child of
the CU:
• DW_AT_name — the source-level name (e.g. bar). Subprograms are flat children of the CU—
a subprogram carries no DWARF parent-type qualifier (the class-type DIEs of §4.4 describe
storage only and contain no method DIEs). The class-qualified identity lives in the link
symbol (the emitter’s mangling scheme, e.g. lometh__Foo__bar). So the debugger resolves
a user’s break Foo.bar through the source name plus DW_AT_decl_file/DW_AT_decl_line (or
directly via the link symbol) — not through a parent DW_TAG_class_type. This is the flat
reading, consistent with “every method is a plain subprogram”; file:line breakpoints (the
primary form) bind directly off .debug_line.
• DW_AT_low_pc / DW_AT_high_pc — the function’s code range. high_pc is emitted as an offset
from low_pc (DW_FORM_data*), per the v5 convention.
• DW_AT_frame_base— DW_OP_call_frame_cfa (a one-byte location expression). All parameter
and local locations are then expressed relative to this base (§5).
• DW_AT_decl_file / DW_AT_decl_line — source location of the declaration.
• DW_AT_type — the return type DIE; absent for a void method (DWARF’s convention for
“returns nothing”).

<!-- PDF page 79 -->

9.4. .DEBUG_INFO — THE DIE TREE 69
• DW_AT_external — emitted as an explicit DW_FORM_flag (0/1). It is 1 only on the synthesized C
entry main (the sole .globl symbol). Every LO method, constructor, and the user’s Main.main
is a file-local symbol in the single-object link, so its flag is 0. (A program thus carries two
subprograms named main — the user’s Main.main method and the synthesized int main()
wrapper — distinguished by their link symbols and DW_AT_external.)
DW_AT_virtuality, DW_AT_vtable_elem_location, and the rest of DWARF’s C++ member-
function apparatus are not emitted. LO-4 dispatch is real (invariant overrides through a vtable),
but the debugger does not need DWARF to model the vtable to set breakpoints, unwind, or read
locals — it treats every method as a plain subprogram and, where it wants the dynamic type of
a receiver, reads the object header at runtime (§7). This keeps the .debug_info for a deep class
hierarchy flat.
9.4.3 Parameters and locals
Direct children of the subprogram DIE, in source order, with no intervening DW_TAG_lexical_block
(flat scoping, §1):
• DW_TAG_formal_parameter for each parameter, including the implicit receiver, which appears
first as a parameter named this, typed as a pointer to the enclosing class, and marked DW_
AT_artificial.
• DW_TAG_variable for each named local (including block-locals, which are hoisted).
Each carries DW_AT_name, DW_AT_type, DW_AT_decl_line, and a DW_AT_location that is a single DW_
OP_fbreg <offset> expression (§5) — never a location list.
9.4.4 Types
LO has a small, closed type vocabulary, so the type DIEs are a fixed table rather than an open-ended
graph. The mapping:
LO type DWARF DIE Key attributes
int DW_TAG_base_type DW_AT_encoding = DW_ATE_signed, DW_
AT_byte_size = 4, DW_AT_name =
"int"
bool DW_TAG_base_type DW_AT_encoding = DW_ATE_boolean,
DW_AT_byte_size = 1, DW_AT_name =
"bool"
void (return) no DIE represented by the absence of DW_AT_
type on the subprogram
String DW_TAG_pointer_type → String class
DW_AT_byte_size = 8; pointee is the
type
String class type below
class type C DW_TAG_pointer_type → C class type DW_AT_byte_size = 8; an LO
reference is always a pointer
The pointee of every class (and String) reference is a DW_TAG_class_type (the semantically
accurate tag for LO’s class-based objects; it pairs naturally with the DW_TAG_inheritance below)
describing the object’s storage layout, consistent with the Runtime ABI chapter §2:
• DW_AT_name = "C", DW_AT_byte_size = <instance_size>.

<!-- PDF page 80 -->

70 CHAPTER 9. DWARF SUBSET REFERENCE
• DW_TAG_member children for the LO-declared fields, each with DW_AT_name, DW_AT_type, and DW_
AT_data_member_location = <offset> — the field’s byte offset measured from the object’s
start, with the 16-byte header included in the addressing. So the first LO field is at
offset 16 (0x10), not 0: a field address is object_pointer + data_member_location directly, no
separate header adjustment. (The consumer — print <obj>.<field> formatting and watch
<obj>.<field> — relies on this. If a future emitter ever made member offsets field-relative,
both would need a +16.)
• For an LO-4 subclass, single inheritance is expressed with one DW_TAG_inheritance child carry-
ing DW_AT_type (the parent structure DIE) and DW_AT_data_member_location = 0 (the parent’s
layout is the prefix of the child’s, after the shared header).
The 16-byte object header (class_descriptor, gc_bits, flags) is not described field-by-field in
the per-class class-type DIE; it is uniform across all objects and the debugger knows its shape from
the Runtime ABI chapter §2 directly (§7). The class-type DIE’s members start at the first LO field.
This keeps the header’s runtime contract in one place (the ABI) rather than copied into every type
DIE.
String is the one exception — its class type is name-only. A String instance is variable-
length (the Runtime ABI chapter §2.2: a u32 length then an inline [u8; length] tail) and has
no LO-declared fields, so its DW_TAG_class_type carries DW_AT_name = "String", no DW_TAG_member
children, and a nominal DW_AT_byte_size = 16 (the header size). The debugger reads a String’s
length/data from the ABI layout by recognizing the pointee class name (§7), not from member
DIEs — so the type DIE describes only enough to identify it. This is the single class whose storage
the type DIE does not fully describe.
9.5 Location expressions — the subset
Because of the debug-friendly code shape (§2), the entire location vocabulary the compiler emits
and the debugger evaluates is three operators:
• DW_OP_call_frame_cfa — the value of DW_AT_frame_base on every subprogram. The debugger
resolves it through the CFI (§6) to the concrete CFA (rbp + 16 in the body).
• DW_OP_fbreg <sleb128 offset> — the location of every parameter and local: its address is
frame_base + offset. Since frame_base is the CFA and locals sit below rbp, these offsets
are negative (e.g. a local at [rbp - 16] is DW_OP_fbreg -32, because CFA = rbp + 16). The
debugger computes the address and reads the value from the debuggee’s memory.
• DW_OP_addr <addr> — the location of program-scope globals the debugger may be asked to
print: the in/out/err singletons and any compile-time-known global the reference compiler
places at a fixed address. Class descriptors and string literals also live at fixed addresses (the
Native x86-64 Back End chapter §3, RIP-relative), but the debugger reaches those by reading
object headers, not by name.
No location lists (DW_AT_location is always a single expression, never a loclistx), no DW_OP_
piece/DW_OP_bit_piece, no DW_OP_reg/DW_OP_breg for named locals (a consequence of stack-homing),
and none of the arithmetic/stack operators (DW_OP_plus, DW_OP_deref, the DW_OP_lit*/DW_OP_const*
family beyond what is implicit in fbreg/addr). If the stack-homing decision (§2) is ever reopened
toward register-allocated locals, DW_OP_reg*/DW_OP_breg* and location lists re-enter the subset; the
rest does not.

<!-- PDF page 81 -->

9.6. CALL-FRAME INFORMATION — .EH_FRAME 71
9.6 Call-frame information — .eh_frame
CFI is what makes backtrace work: at any stopped PC, it tells the debugger how to recover the
CFA, the caller’s rbp, and the return address, and from there walk to the caller’s frame and repeat.
Because every LO function has the same fixed-shape prologue, the CFI for every function is the
same three-state program, and the subset is exactly that program.
A single CIE establishes the defaults (CFA = rsp + 8 at entry, return address is DWARF
register 16, code/data alignment factors for x86-64). Each function’s FDE then records the two
prologue transitions:
at function entry after `push rbp` after `mov rbp, rsp` CFA = rsp + 8, ra at CFA-8 (return addr just pushed by call)
CFA = rsp + 16, rbp saved at CFA-16
CFA = rbp + 16 (def_cfa_register rbp; holds for the whole body)
In DWARF CFA instructions this is DW_CFA_advance_loc to the instruction after push rbp, DW_
CFA_def_cfa_offset 16 + DW_CFA_offset rbp, -16, then DW_CFA_advance_loc to after mov rbp, rsp
and DW_CFA_def_cfa_register rbp. The epilogue needs no extra CFI because the debugger is not
expected to unwind correctly from the single leave instruction’s midpoint — a documented simpli-
fication, sound because LO breakpoints land on statement boundaries (is_stmt rows), never inside
the epilogue.
The DWARF register numbers the CFI and any register references use are the x86-64 System
V psABI assignments:
# reg # reg # reg
0 rax 6 rbp 12 r12
1 rdx 7 rsp 13 r13
2 rcx 8 r8 14 r14
3 rbx 9 r9 15 r15
4 rsi 10 r10 16 return address (RA / rip)
5 rdi 11 r11
(Numbers 17 and up name the SSE/x87/segment/flags registers, none of which are in the LO
target — the Native x86-64 Back End chapter §1.4 — and so never appear here.)
Because frame pointers are guaranteed, a debugger may unwind by simply chasing the rbp
chain ([rbp] is the caller’s rbp, [rbp + 8] the return address) without consulting CFI at all, and
the reference debugger is permitted to do so for its backtrace. The CFI is nonetheless emitted
and specified as the conformant mechanism: it is the path that stays correct at the one PC range
where the rbp chain is not yet valid (between function entry and mov rbp, rsp), and it is what
students who follow Brand’s CFI-driven unwinder will consume. Naming both and recommending
the rbp-chain shortcut for the common case is the deliberate teaching stance.
9.7 The consumer contract — what the debugger reads
The producer side above is also, read backwards, the debugger’s parsing contract: one DWARF 5
CU; a line program with line-granular rows and prologue_end; subprogram DIEs with CFA frame
bases; parameters and locals located by a single DW_OP_fbreg; types drawn from the closed table
of §4.4; and .eh_frame CFI in the three-state shape of §6. A debugger that handles exactly these
constructs handles every LO binary, and the reference debugger is held to no more.
Value formatting is part of the contract because “read a local by name” is only useful if the
value prints sensibly. The debugger formats by the variable’s DW_AT_type:

<!-- PDF page 82 -->

72 CHAPTER 9. DWARF SUBSET REFERENCE
• int — read 4 bytes at the computed address, print as signed decimal.
• bool — read 1 byte, print false for 0 and true otherwise (the byte is the materialized SETcc
result, the Native x86-64 Back End chapter §2.4).
• A class reference — the value is an 8-byte pointer. If null, print null. Otherwise the
debugger may read the object header at the pointee (the Runtime ABI chapter §2): the
class_descriptor at offset 0, then the descriptor’s name/name_len (§2.1), to print the object’s
dynamic class name and address — for example Shape@0x55…f0 even when the static type is
a parent class. This uses the ABI’s fixed header layout directly rather than DWARF, which
is why the header is intentionally absent from the type DIEs (§4.4).
• A String reference — recognized by the pointee class type being the well-known String
class. The debugger reads length (u32 after the header) and then the inline UTF-8 data bytes
(the Runtime ABI chapter §2.2) and prints the string contents. This String special-casing is
the one place the debugger hard-codes knowledge of a specific class’s layout, justified because
String is primitive-equivalent in LO and its rendering is what makes locals readable in
practice.
The debugger never needs to interpret gc_bits or flags, and it never mutates debuggee memory
except through the explicit breakpoint mechanism (int3 plant/restore, the Native x86-64 Back End
chapter §2.6).
9.8 What’s excluded, with reasons
The exclusions are as load-bearing as the inclusions — they are the boundary a student compiler
may rely on not having to cross.
• Location lists (.debug_loclists, DW_AT_location as a list) — excluded by the stack-homing
decision (§2). A named value has exactly one location for the whole function.
• Lexical-block and inlined-subroutine DIEs (DW_TAG_lexical_block, DW_TAG_inlined_
subroutine) — excluded by flat scoping and no inlining (§1).
• C++ member-function / vtable debug apparatus (DW_AT_virtuality, DW_AT_vtable_
elem_location, DW_AT_containing_type) — the debugger models methods as plain subpro-
grams and reads dynamic type from the object header (§4.2, §7).
• Macro, name-index, and pubname sections (.debug_macro, .debug_names, .debug_
pubnames, .debug_pubtypes) — LO has no macros and the single-CU, small-N program does
not need an accelerator index; the debugger scans the CU.
• Split DWARF / DWO, .debug_addr, address indices — single-object, no split.
• DWARF64 — LO binaries are far below the 4 GiB section sizes that would require the
64-bit DWARF format; DWARF32 throughout.
• Range lists beyond contiguous low_pc/high_pc — every LO function is a single contiguous
code range, so DW_AT_ranges/.debug_rnglists are not needed.
• Floating-point and vector type encodings (DW_ATE_float, vector types) — LO has no
such types (the Native x86-64 Back End chapter §1.4).
• Multi-thread / LWP constructs — LO is single-threaded; the debugger is launch-only,
single-thread (no attach, no thread list).

<!-- PDF page 83 -->

9.9. HOW THIS MAPS TO THE PROJECTS 73
9.9 How this maps to the projects
For students, this document is the spec their P2 compiler’s debug-info emission targets (the
optional/extra-credit DWARF path, or the reference-provided debug build) and the spec their
P4 debugger parses. The reference compiler’s emission and the reference debugger are held to it as
the executable oracles: the reference debugger reading reference-compiler DWARF is the standing
proof that the subset is internally suﬀicient — that .debug_line + the §4 DIEs + §6 CFI are
enough to drive every P4 feature (file:line breakpoints, source stepping, backtrace, locals-by-
name, typed value printing) end to end. Hardware watchpoints (dr0–dr3, W13.1) need no DWARF
— they operate on addresses the debugger already has from the location and type machinery above.
