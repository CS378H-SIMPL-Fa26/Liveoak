# Native x86-64 back end

> Derived text for search and navigation. The PDF is authoritative. Physical
> PDF pages 65–73.

<!-- PDF page 65 -->

Chapter 8
Native x86-64 Back End
This chapter specifies the x86-64 subset that LO toolchains target. It is the contract between
codegen (P2), the runtime (P3), and the debugger (P4). The full architecture — Intel’s Software
Developer’s Manual runs to roughly 5,000 pages across four volumes — is comically larger than the
course needs. The subset here is what LO codegen actually emits, what the runtime actually relies
on, and what the debugger actually inspects. Nothing more, and explicitly nothing less.
The course standardizes on x86-64 only. AArch64 is, in many respects, a cleaner architecture
and a more interesting research target, but matching the architecture of Building a Debugger (Brand
2025) — the primary text for P4 — removes a class of avoidable diﬀiculty in the hardest project of
the semester. The choice is pragmatic, not aesthetic.
The assembly syntax convention is Intel syntax throughout: mov rax, rbx (destination first)
rather than the AT&T movq %rbx, %rax. This matches Brand, the Intel SDM, Microsoft documen-
tation, and most modern teaching material. Students will encounter AT&T in objdump output and
gdb defaults; a brief translation table is in §6.
8.1 Operating mode and registers
8.1.1 Mode
64-bit long mode only. Real mode, protected 32-bit mode, virtual-8086 mode, system management
mode, and compatibility mode are out of scope and never appear in student-emitted code or in the
runtime.
8.1.2 General-purpose registers
Sixteen 64-bit general-purpose registers, addressable as 64-bit (rxx) or 32-bit (exx / r8d-r15d):
rax eax rsp esp r8 r8d
rbx ebx rbp ebp r9 r9d
rcx ecx rsi esi r10 r10d
rdx edx rdi edi r11 r11d
r12 r12d
r13 r13d
r14 r14d
r15 r15d
The 16-bit (ax, bx, …) and 8-bit (al, ah, bl, …) sub-register forms are out of scope for student-
emitted code. LO has no i16 or i8 value types, so partial-register hazards (the ah/al/ax/eax/rax
55

<!-- PDF page 66 -->

56 CHAPTER 8. NATIVE X86-64 BACK END
aliasing trap) never need to appear in codegen. Students will see partial-register references when
reading disassembly of libc or the runtime, and the lecture material mentions them, but no project
requires emitting them.
When a 32-bit operation writes to a 32-bit register form (e.g., mov eax, ebx), the upper 32 bits
of the corresponding 64-bit register are zero-extended automatically. This is the standard x86-64
convention and is what makes MOVZX from 32-bit unnecessary — mov eax, edi already zero-extends
the result into rax. This fact is worth teaching explicitly because students who learned x86-32 first
find it surprising.
8.1.3 Special registers
• rip — the instruction pointer. Not directly readable or writable by general instructions;
modified by control-flow instructions and used as a base for RIP-relative addressing.
• rflags — the status flags register. Only four flags matter for the subset:
– ZF (zero flag) — set when an arithmetic or logical result is zero.
– SF (sign flag) — set when the result’s high bit is set (signed-negative).
– OF (overflow flag) — set when signed arithmetic overflowed.
– CF (carry flag) — set on unsigned overflow / borrow. Mostly relevant for the unsigned
conditional jumps the subset omits, but CF is set by shl/shr and is occasionally inspected.
The remaining flags (PF, AF, DF, TF, IF, IOPL, NT, RF, VM, AC, VIF, VIP, ID) are out of scope.
8.1.4 What’s excluded
• All vector and floating-point registers. No xmm0-xmm15, no ymm, no zmm, no mm0-mm7, no
st0-st7 (x87). LO has no float type and no vector type. SIMD is acknowledged in the W14.1
production-toolchain survey as the source of headline performance numbers in production
compilers, but it is not part of the LO target.
• Segment registers. cs, ds, es, ss, fs, gs. In 64-bit mode most are effectively unused; fs/gs
carry thread-local-storage base pointers, but LO is single-threaded and never references them.
• Control and debug registers. cr0-cr8, dr0-dr7. The debugger project uses dr0-dr3 via the
ptrace API, not by direct instruction; students never emit mov to/from these registers.
• Model-specific registers. Out of scope.
8.2 Instruction subset
The subset is roughly forty instructions, all general-register / general-memory, all teachable. Each
instruction below is given with its syntactic form and one-line semantics. This is not a substitute
for the Intel SDM; it is the closure of what LO codegen emits and the debugger inspects.
8.2.1 Data movement
mov dst, src ; dst ← src (reg-reg, reg-imm, reg-mem, mem-reg, mem-imm)
lea push src pop dst movzx dst, src movsx dst, src reg, [addr-expr] ; reg ← effective address of addr-expr (no memory access)
; rsp -= 8; [rsp] ← src (src is reg or imm)
; dst ← [rsp]; rsp += 8
; dst ← src zero-extended (8→16/32/64 or 16→32/64)
; dst ← src sign-extended (same widths)

<!-- PDF page 67 -->

8.2. INSTRUCTION SUBSET 57
MOV is the workhorse. The reg-imm form with a 64-bit immediate (mov rax, 0x1234567890abcdef)
is supported and is the only way to load a full 64-bit literal in one instruction. All other immediates
are 32-bit and sign-extended.
LEA is used both for genuine address computation (lea rax, [rdi + rsi*8 + 16]) and as a fast
three-operand add (lea rax, [rdi + rsi*4] computes rax = rdi + 4*rsi without touching flags).
Both uses appear in production codegen.
MOVZX is needed when an LO bool (carried as a byte at memory offsets, even though bool registers
are zero-extended on creation) is loaded into a wider register. MOVSX and its longer-form sibling
MOVSXD (32→64 sign extend) are needed at calling-convention boundaries: System V AMD64 says
integer arguments narrower than 64 bits arrive in 32-bit registers with undefined upper bits, and
the callee is responsible for extending if it needs the full 64-bit value. This is a real teaching trap
and is one reason the course requires MOVZX/MOVSX to be in scope.
8.2.2 Integer arithmetic
add dst, src sub dst, src imul dst, src imul dst, src, imm idiv src (64-bit)
cdq cqo neg dst inc dst dec dst ; dst ← dst + src
; dst ← dst - src
; dst ← dst * src (two-operand form)
; dst ← src * imm (three-operand form)
; signed divide; dividend implicit: edx:eax/src (32-bit), rdx:rax/src
; sign-extend eax → edx:eax (before 32-bit idiv; LO int is 32-bit)
; sign-extend rax → rdx:rax (64-bit analog of cdq)
; dst ← -dst
; dst ← dst + 1
; dst ← dst - 1
IMUL’s two- and three-operand forms produce a result of the same width as the destination,
dropping the high half. Students never need the one-operand IMUL (which produces a full double-
width result in rdx:rax), and never need MUL (unsigned), because LO int is signed 32-bit semantically
and signed multiplication of values fitting in 32 bits never overflows the 64-bit register.
IDIV is the one piece of x86-64 arithmetic that earns its reputation. The dividend is implicit,
the divisor is the operand, the quotient lands in the accumulator and the remainder in the data
register. LO int is signed 32-bit, so codegen does 32-bit division: sign-extend with cdq
(eax → edx:eax), then idiv r/m32 (quotient in eax, remainder in edx). This matches LO’s
32-bit semantics and the WASM back end’s i32.div_s. cdq is the 32-bit analog of the 64-bit cqo
(rax → rdx:rax) setup; reach for cqo + 64-bit idiv only when dividing 64-bit values, which LO
does not. Forgetting the sign-extend step (cdq) is the canonical x86-64 codegen bug; students will
hit it. The lecture material flags this explicitly.
Division boundary cases — idiv is partial; LO’s operators are total. idiv raises the
divide-error exception #DE — delivered on Linux as SIGFPE, killing the process — in exactly two
cases: a zero divisor, and a quotient that does not fit the destination width, which for 32-bit
division is precisely INT_MIN / -1. LO instead defines both cases (LiveOak-2 chapter §3.1, RISC-V
M-extension convention): x / 0 = -1, x % 0 = x, INT_MIN / -1 = INT_MIN, INT_MIN % -1 = 0. A
bare cdq; idiv therefore does not implement LO division — codegen must guard both operators:
• a / b: if b == 0, the result is -1; else if b == -1 and a == INT_MIN, the result is INT_MIN; else
cdq; idiv and take eax.
• a % b: if b == 0, the result is a; else if b == -1 and a == INT_MIN, the result is 0; else cdq;
idiv and take edx.

<!-- PDF page 68 -->

58 CHAPTER 8. NATIVE X86-64 BACK END
(The % guard needs the INT_MIN case here even though the mathematical remainder is 0 — the
same idiv executes for / and %, and it faults before any result exists.) Wrap-around +,-
* need
,
no guard: 32-bit add/sub/imul already wrap modulo 2^32, which is LO’s defined overflow behavior.
The two-branch guard is a few instructions of straight-line compare-and-jump; the reference codegen
treats it as part of lowering / and %, not as an optimization concern.
8.2.3 Bitwise
and dst, src or dst, src xor dst, src not dst shl dst, count shr dst, count sar dst, count ; dst ← dst AND src
; dst ← dst OR src
; dst ← dst XOR src
; dst ← bitwise NOT dst
; logical left shift by count (count is imm8 or cl)
; logical right shift
; arithmetic right shift (sign-preserving)
Shift counts are either an 8-bit immediate or the cl register specifically. (cl is the low byte of
rcx; this is the one place 8-bit register names appear in the subset.) shr vs. sar matters for LO
because int is signed: right-shifting a negative value uses sar.
xor reg, reg as the canonical zero-idiom (xor rax, rax to set rax = 0) is permitted and id-
iomatic. It’s shorter than mov rax, 0 and is what every production compiler emits.
8.2.4 Comparison and branches
cmp a, b ; sets flags from (a - b); no register written
test a, b ; sets flags from (a AND b); no register written
je label ; jump if ZF=1 (also: jz)
jne label ; jump if ZF=0 (also: jnz)
jl label ; jump if SF̸=OF (signed <)
jle label ; jump if ZF=1 or SF̸=OF (signed ≤)
jg label ; jump if ZF=0 and SF=OF (signed >)
jge label ; jump if SF=OF (signed ≥)
jmp label ; unconditional jump (label or [reg]/[mem] for indirect)
sete dst8 ; set byte to 1 if ZF=1, else 0 (and analogous setne, setl, ...)
Only the signed conditional jumps are in scope, matching LO’s signed int. The unsigned forms
(jb, ja, jbe, jae) are reserved for runtime internals (string comparisons treat bytes as unsigned)
and are mentioned but not required of student codegen.
SETcc is how booleans are materialized into integer registers: cmp rax, rbx; setl al; movzx
eax, al produces a 0/1 in eax for the LO expression a < b. This is the standard pattern.
JMP has both relative (label) and indirect (register or memory) forms. The indirect form is what
vtable dispatch uses: mov rax, [rdi] (load class pointer), mov rax, [rax + vtable_offset] (load
vtable entry), jmp rax or call rax (dispatch).
8.2.5 Control flow
call target ret ; push rip; jump to target (target: label or indirect)
; pop rip and jump to it
leave ; mov rsp, rbp; pop rbp (epilogue shorthand)
CALL and RET are the standard subroutine pair. Indirect CALL (call rax, call [rax + 8]) is used
for vtable dispatch and for closures.

<!-- PDF page 69 -->

8.3. ADDRESSING MODES 59
LEAVE is permitted as the conventional epilogue shorthand. Its expansion (mov rsp, rbp; pop
rbp) is also acceptable. ENTER (the prologue counterpart) is excluded: it’s slow on modern microar-
chitectures and almost no production compiler emits it. The standard prologue is the explicit
two-instruction push rbp; mov rbp, rsp.
8.2.6 Breakpoint
int3 ; one-byte (0xCC) software breakpoint
Required for P4. The debugger plants int3 at breakpoint addresses, catches the resulting
SIGTRAP via ptrace, restores the original byte for the breakpointed instruction, and steps. This is
covered in detail in Brand chapters 7 and 10.
8.2.7 What’s excluded
The subset deliberately omits the following. Students should know these exist:
• All SIMD and floating-point — XMM/YMM/ZMM, MMX, x87. LO has no float type.
Mentioned in W14.1.
• String / REP instructions— MOVS, STOS, SCAS, CMPS, LODS, with REP/REPE/REPNE prefixes.
The runtime’s lo_string_* helpers handle string operations in the runtime’s host language
(Rust / Zig / C++), not inline assembly.
• LOCK prefix and atomic operations— XADD, CMPXCHG, fences, LOCK-prefixed forms. Out of
scope; LO is single-threaded. An LO-5 feature that introduces concurrency brings the spec
it needs.
• Far jumps, far calls, segment manipulation. Legacy 16-bit / 32-bit holdovers; never
appear in 64-bit user code.
• System instructions— SYSCALL, SYSRET, SWAPGS, INT n other than INT3, I/O instructions.
The runtime makes system calls indirectly through libc; students never emit these.
• BCD instructions, XLAT, LOOP, JCXZ, BSF/BSR, BT/BTS/BTR/BTC, BSWAP, CRC32, POPCNT,
LZCNT/TZCNT, RD* / WR* — assorted special-purpose instructions. None needed for LO.
• XCHG as an effectful instruction. The encoding xchg rax, rax is, by historical accident,
the one-byte nop; that use is fine. XCHG reg, mem is implicitly atomic and out of scope.
8.3 Addressing modes
The general form is:
[ base + index*scale + displacement ]
where base and index are 64-bit general-purpose registers, scale ∈ {1, 2, 4, 8}, and
displacement is a 32-bit signed immediate. Any subset of the four components may be omitted;
the assembler handles the encoding.
Examples and their uses in LO codegen:
[rbp - 16] [rdi] [rdi + 8] [rdi + 16 + rsi*8] [rip + class_String] ; local variable at frame offset -16
; load the class-descriptor pointer from object header
; load gc_bits (class pointer is 8 bytes)
; access field at offset 16, then array element rsi
; RIP-relative reference to a global symbol

<!-- PDF page 70 -->

60 CHAPTER 8. NATIVE X86-64 BACK END
RIP-relative addressing ([rip + disp32], written [rip + symbol] in assembly) is the stan-
dard way to reference global data in 64-bit code. It produces position-independent code automati-
cally and is what LO codegen uses for class descriptors, string literals, and any other compile-time-
known global address. Absolute addressing (mov rax, [0x12345]) is not used.
64-bit immediates are loadable only via mov reg, imm64. All other instruction encodings
sign-extend a 32-bit immediate to 64 bits. This means add rax, 0x1_0000_0000 is not encodable
directly; it’s mov rcx, 0x1_0000_0000; add rax, rcx.
16-bit address-size prefixes are out of scope. Segment overrides (fs:, gs:) are out of scope.
8.4 Calling convention
LO targets the System V AMD64 ABI — the standard convention on Linux. The full specifica-
tion is at https://gitlab.com/x86-psABIs/x86-64-ABI; the summary below is what students need
for codegen.
8.4.1 Argument passing
The first six integer or pointer arguments go in registers, in order:
rdi, rsi, rdx, rcx, r8, r9
Further arguments are pushed on the stack right-to-left (so the seventh argument is at [rsp +
0] after the call, before the callee sets up its frame).
Integer arguments narrower than 64 bits arrive in the corresponding 32-bit register form (edi,
esi, …) with the upper 32 bits undefined. The callee is responsible for extending if it needs the
full 64-bit value. In practice, because LO int is 32-bit, codegen rarely needs to extend on entry —
but pointer arguments are always full 64-bit.
Floating-point argument convention: out of scope (LO has no float type).
8.4.2 Return values
A single integer or pointer result is returned in rax. LO functions return at most one value of those
kinds. Larger return values (multiple-register or memory) are out of scope; LO has no aggregate
return types in the base language.
8.4.3 Register save responsibility
Caller-saved (volatile): rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11
Callee-saved (preserved): rbx, rbp, r12, r13, r14, r15
rsp (preserved by virtue of frame discipline)
Caller-saved means: a function call may clobber these; if the caller cares about the value, it
must save it. Callee-saved means: a callee that uses these must restore them before returning.
For LO codegen, the practical rule is: use caller-saved registers for short-lived values within a
basic block, and use callee-saved registers (with prologue save / epilogue restore) for values that
live across calls. The register allocator (linear scan, in P2) will pick automatically.

<!-- PDF page 71 -->

8.5. STACK DISCIPLINE 61
8.4.4 Stack alignment
rsp must be 16-byte aligned at the point of any call instruction. After the call (which
pushes the 8-byte return address), rsp is 8 mod 16 at function entry. The standard prologue:
push rbp ; rsp now 0 mod 16
mov rbp, rsp
sub rsp, <frame_size> ; <frame_size> chosen so rsp stays 0 mod 16
Forgetting this is another canonical bug — runtime calls into libc via the runtime can fault
inside printf’s SSE-using prologue if rsp is misaligned at the call site, and the symptom is far from
the cause. Lecture material flags this, and the runtime’s printing helpers are written defensively to
catch some misalignment cases.
8.4.5 Red zone
The 128 bytes below rsp are reserved as a red zone: a leaf function may use them as scratch
space without first decrementing rsp. The convention is that signal handlers and the kernel will
not clobber the red zone.
The red zone is permitted but not required in LO codegen. Students may ignore it and sub
rsp, <n> for all stack allocations; this is simpler and is what the reference codegen does. Mentioning
the red zone in lecture is enough.
8.5 Stack discipline
The standard frame layout LO codegen produces:
┌──────────────────────────┐
high addresses │ argument 8 │ [rbp + 24]
│ argument 7 │ [rbp + 16]
│ return address │ [rbp + 8]
│ saved rbp │ [rbp + 0] ← rbp
│ callee-saved registers │
│ local variable 0 │ [rbp - N]
│ local variable 1 │
│ ... │
│ shadow-stack frame │ (see runtime-abi.md §3.3)
│ outgoing arg 8 │ [rsp + 8]
low addresses │ outgoing arg 7 │ [rsp + 0] ← rsp
└──────────────────────────┘
The shadow-stack frame for the current function is allocated as a local — it lives on the C stack,
registered with the runtime via lo_push_frame at function entry and unregistered via lo_pop_frame
at function exit. See the Runtime ABI chapter §3.3 for the layout.
The outgoing-argument area at the bottom of the frame is reserved at function-prologue time,
sized to the largest call this function makes (the outgoing parameter area convention). Arguments
seven and beyond are written to [rsp + 0], [rsp + 8], etc., before each call.
Prologue pattern:
push rbp
mov rbp, rsp

<!-- PDF page 72 -->

62 CHAPTER 8. NATIVE X86-64 BACK END
sub rsp, <frame_size>
; (callee-saved registers used by this function are pushed before sub, or written below rbp)
; (lo_push_frame call happens here, after locals are zero-initialized for shadow-stack roots)
Epilogue pattern:
; (lo_pop_frame call happens here, before tearing down the frame)
mov rsp, rbp
pop rbp
ret
Or equivalently, leave; ret.
<frame_size> is chosen by codegen so that rsp after the sub is 16-byte-aligned at every subse-
quent call.
8.6 Assembly syntax
The course default is Intel syntax throughout. Examples in lectures, project handouts, and
reference code all use Intel. The system assembler invocation that students should target is GNU
as with .intel_syntax noprefix (which permits the unprefixed register names used above). NASM
is also acceptable; teams that prefer it can submit code that builds via nasm.
GDB and objdump default to AT&T syntax, which students will encounter when debugging.
The translation rules are:
Intel AT&T
mov rax, rbx mov rax, [rdi + 8] mov rax, [rdi + rsi*8 + 16] mov rax, 42 add rax, rbx movq %rbx, %rax movq 8(%rdi), %rax movq 16(%rdi, %rsi, 8), %rax
movq $42, %rax addq %rbx, %rax
; operand order reversed
; displacement before paren
; immediate prefix $
Three rules cover almost every case:
1. Operand order is reversed. Intel mov dst, src becomes AT&T mov src, dst.
2. Sigils. AT&T prefixes registers with % and immediates with $.
3. Memory operands are disp(base, index, scale) rather than [base + index*scale +
disp].
Both Brand’s book and the Intel SDM use Intel syntax; the AT&T fluency students need is
reading it (in gdb output, in objdump -d), not writing it.
To configure GDB to display Intel syntax:
set disassembly-flavor intel
Adding this to a project .gdbinit is recommended.

<!-- PDF page 73 -->

8.7. OUT OF SCOPE, WITH POINTERS 63
8.7 Out of scope, with pointers
For students who want to know what they’re not learning (or for LO-5 teams whose feature reaches
into territory the subset omits), the rough map of what’s outside this document:
• SIMD / floating-point — Intel SDM Vol. 1, chapters 10-15. Mentioned in W14.1.
• Atomics and memory model — Intel SDM Vol. 3A, chapter 8. An LO-5 concurrency
feature would need the LOCK-prefix forms and a mental model of x86-TSO.
• System programming — Intel SDM Vol. 3 in its entirety. Not relevant to a user-mode
compiler course.
• Microarchitectural performance — Agner Fog’s optimization manuals at https://www.
agner.org/optimize/. The course teaches the instructions; it does not teach how to make
them fast on a specific microarchitecture. That gap is intentional.
The subset above is the closure of what this course’s projects need. Anything beyond it is a
choice an LO-5 team makes deliberately, and they document the addition in their FSD.
