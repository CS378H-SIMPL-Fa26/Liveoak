# The back end's model of WebAssembly

`wasm.ml` is a typed model of what the back end emits. Its types are not
invented: each is a restriction of a production in the WebAssembly Core
Specification, printed in the dialect LLVM's assembler reads. This note
documents that correspondence, so a reader can check the model against
something normative and see exactly what was left out and why.

## Sources

1. **WebAssembly Core Specification**, Release 3.0 —
   <https://webassembly.github.io/spec/core/>. Two chapters matter:
   - *Structure → Instructions*
     (<https://webassembly.github.io/spec/core/syntax/instructions.html>):
     the abstract syntax, the grammar `Wasm.Instr.t` restricts.
   - *Text Format → Instructions*
     (<https://webassembly.github.io/spec/core/text/instructions.html>):
     the standard text form, which LLVM's dialect departs from in a few
     spellings noted below.
2. **LLVM's WebAssembly assembler dialect.** No standalone grammar exists;
   the syntax is defined by `WebAssemblyAsmParser.cpp` in the LLVM tree and
   exemplified in its test `llvm/test/MC/WebAssembly/basic-assembly.s`
   (<https://github.com/llvm/llvm-project/blob/main/llvm/test/MC/WebAssembly/basic-assembly.s>).
   That file is the reference for `.functype`, `.globaltype`, `end_block` /
   `end_loop` / `end_if` / `end_function`, `call_indirect`, and the
   `.section` / `.size` / `.int32` / `.int8` data directives.
3. **WebAssembly object files**, tool-conventions `Linking.md`
   (<https://github.com/WebAssembly/tool-conventions/blob/main/Linking.md>):
   the relocatable-object format `clang -c` produces and `wasm-ld` links —
   the symbol table, and the relocation kinds a data symbol's address
   (`R_WASM_MEMORY_ADDR_*`) or a function's table index
   (`R_WASM_TABLE_INDEX_I32`) turn into.
4. **The course reference**, chapter 7 *WebAssembly Back End*, §7.3
   *Instruction subset*: the course's own statement of which instructions
   the back end emits. `Wasm.Instr.t` is that subset, plus the three
   instructions `err`'s integer formatter needs (§7.3.4 allows them where
   "the runtime's own string code" would need them).

## `Wasm.Instr.t` against the abstract syntax

The specification's instruction grammar (§ Structure → Instructions) is
parameterised by a number type; every alternative below is the `i32` case,
since the course's value model makes every LO value an `i32` (reference
§7.1.2). Left: the model's constructor. Middle: the production it
instantiates. Right: how `Instr.to_lines` spells it, which is LLVM's text.

### Numeric instructions

```
instr ::= numtype.const num | numtype.unop | numtype.binop | numtype.testop | numtype.relop
binop_iN  ::= add | sub | mul | div_sx | rem_sx | and | or | xor | shl | shr_sx | rotl | rotr
testop_iN ::= eqz
relop_iN  ::= eq | ne | lt_sx | gt_sx | le_sx | ge_sx
```

| constructor | production | text |
|---|---|---|
| `Const n` | `i32.const n` | `i32.const n` |
| `Add`, `Sub`, `Mul` | `i32.binop`, binop ∈ {add, sub, mul} | `i32.add` … |
| `Div_s`, `Rem_s` | `i32.binop`, binop ∈ {div_s, rem_s} | `i32.div_s`, `i32.rem_s` |
| `Div_u`, `Rem_u` | `i32.binop`, binop ∈ {div_u, rem_u} | `i32.div_u`, `i32.rem_u` |
| `And`, `Or` | `i32.binop`, binop ∈ {and, or} | `i32.and`, `i32.or` |
| `Eqz` | `i32.testop` | `i32.eqz` |
| `Eq`, `Lt_s`, `Gt_s` | `i32.relop`, relop ∈ {eq, lt_s, gt_s} | `i32.eq` … |

`Address symbol` is also `i32.const`, with a symbolic immediate: in the
object, that is `i32.const` plus an `R_WASM_MEMORY_ADDR_SLEB` relocation
the linker resolves to the symbol's address (Linking.md). The model keeps
it distinct from `Const` because it is the one place a number is not known
until link time.

Omitted, with the production that would admit them: the `unop_iN` family
(`clz`, `ctz`, `popcnt`, `extend`), the rest of `binop_iN` (`xor`, shifts,
rotates), `ne`/`le`/`ge` and every unsigned `relop`, and all conversion
operators (`cvtop`) — LO has one numeric type, so there is nothing to
convert. `Div_u`/`Rem_u` are present only for the stderr integer formatter
(reference §7.3.4).

### Variable instructions

```
instr ::= local.get localidx | local.set localidx | local.tee localidx
        | global.get globalidx | global.set globalidx
```

| constructor | production | text |
|---|---|---|
| `Local_get i`, `Local_set i`, `Local_tee i` | as named | `local.get i` … |
| `Global_get g`, `Global_set g` | as named, index given symbolically | `global.get g` |

The model's `globalidx` is a name rather than a number because the only
global touched is the linker-synthesized `__stack_pointer`
(`.globaltype __stack_pointer, i32`; reference §7.3.2).

### Memory instructions

```
memarg ::= { align u32, offset u64 }
instr  ::= numtype.load loadop? memidx memarg | numtype.store storeop? memidx memarg | ...
```

| constructor | production | text |
|---|---|---|
| `Load off` | `i32.load memarg` | `i32.load off` |
| `Store off` | `i32.store memarg` | `i32.store off` |
| `Store8 off` | `i32.store storeop memarg`, storeop = 8 | `i32.store8 off` |

The model carries only `memarg.offset`; `align` is left at its default,
which the text format defines as the access's natural alignment (§ Text
Format → Memory Instructions). `memidx` is always the module's single
memory (the multi-memory extension is out of scope). `Store8` exists for
the stderr formatter; `memory.size`/`memory.grow` and the bulk-memory
instructions are the runtime's business (reference §7.3.4).

### Control instructions

```
blocktype ::= typeidx | valtype?
instr ::= nop | unreachable
        | block blocktype instr* | loop blocktype instr* | if blocktype instr* else instr*
        | br labelidx | br_if labelidx | br_table labelidx* labelidx | return
        | call funcidx | call_indirect tableidx typeuse
```

| constructor | production | text |
|---|---|---|
| `Block (r, body)` | `block blocktype instr*` | `block` / `block i32` … `end_block` |
| `Loop body` | `loop blocktype instr*`, blocktype empty | `loop` … `end_loop` |
| `If (r, yes, no)` | `if blocktype instr* else instr*` | `if` / `if i32` … `else` … `end_if` |
| `Br d`, `Br_if d` | `br labelidx`, `br_if labelidx` | `br d`, `br_if d` |
| `Call f` | `call funcidx`, index given symbolically | `call f` |
| `Call_indirect sig` | `call_indirect tableidx typeuse` | `call_indirect (i32, …) -> (i32)` |
| `Unreachable` | `unreachable` | `unreachable` |

Three points of correspondence are worth stating precisely:

- **Structured control is a tree in the abstract syntax too.** The
  specification's `block blocktype instr*` nests its body, exactly as
  `Block of result * t list` does; the flat `block … end` of the text
  format is only its serialization. `Instr.to_lines` performs that
  serialization, using LLVM's `end_block`/`end_loop`/`end_if` where the
  standard text has a uniform `end`.
- **`result` is `blocktype` restricted.** `blocktype ::= typeidx | valtype?`;
  the model admits `valtype?` with valtype fixed to `i32`, hence
  `result = Unit | I32`. A `typeidx` blocktype (multi-value) never arises.
- **`If` always carries both arms**, as the abstract syntax does
  (`else instr*`, possibly empty). The text format lets an empty `else`
  clause be omitted; the printer omits it.

`labelidx` is a relative depth in both the specification and the model:
`Br d` leaves the `d`-th enclosing block. `funcidx` and `tableidx` are
symbolic: `Call` names a function symbol, and `Call_indirect` names no
table because the object has exactly one, the linker-synthesized
`__indirect_function_table` (Linking.md; LLVM's dialect lets the table be
omitted when reference types are off).

Omitted: `nop`, `br_table`, and `return`. A return is lowered as a branch
to the function's outermost block instead, so that the frame epilogue runs
once, after that block (see `Codegen.Frame.define`).

## The other types

| model | specification / LLVM | notes |
|---|---|---|
| `Signature.t` | `functype ::= resulttype -> resulttype` (§ Structure → Types) | both sides `i32*`, so two counts |
| `Func.t` | `func ::= { type, locals, body }` (§ Structure → Modules) | `.functype` names the type; `.local` the locals; text per LLVM's `basic-assembly.s` |
| `Data.t` | `data ::= { init, mode active { memory, offset } }` | an active segment; LLVM's `.section .rodata.*`/`.data.*`, `.p2align`, `.size`, `.int32`, `.int8`, `.ascii` |
| `Data.Address` | `R_WASM_MEMORY_ADDR_I32`, or `R_WASM_TABLE_INDEX_I32` for a function symbol | Linking.md: a function's "address" in data is its index in the function table |
| `Decl.Functype` | the type section entry for a function the object calls but does not define | LLVM requires `.functype` before use |
| `Decl.Import` | `import ::= { module, name, desc }` | `.import_module` / `.import_name` |
| `Decl.Global` | `global ::= { type, init }`, here imported from the linker | `.globaltype` |
| `Assembly.t` | `module ::= { types, funcs, globals, mems, datas, imports, ... }` | the pieces the linker fills in — memory, table, the type section's numbering — are absent |

## Where LO does not map onto an instruction

The reference is explicit that several LO operations are *not* the wasm
instruction they resemble, and a few more follow from the runtime ABI. Each
case below names the requirement, where it is stated, and what `codegen/`
emits instead. These are the places a one-to-one translation would be
wrong.

**Division and modulo are total; `i32.div_s` and `i32.rem_s` are partial.**
LiveOak-2 chapter §2.3.1 defines `/` and `%` on every operand pair, after
the RISC-V M extension: `x / 0 = -1`, `x % 0 = x`, `INT_MIN / -1 = INT_MIN`,
`INT_MIN % -1 = 0`. The specification makes `i32.div_s` trap on a zero
divisor and on `INT_MIN / -1`, and `i32.rem_s` trap on a zero divisor
(`INT_MIN % -1` is already `0`). Reference §7.3.1 prescribes a guard around
each. `Expr` lowers `Idiv` and `Imod` to calls of two helper functions,
`lo.idiv` and `lo.imod` (`Runtime.helpers`), whose bodies are those guards:

```
lo.idiv a b = if b = 0 then -1
              else if a = INT_MIN & b = -1 then a
              else i32.div_s a b
lo.imod a b = if b = 0 then a else i32.rem_s a b
```

`+`, `-`, `*` and `~` need nothing: `i32.add`/`sub`/`mul` wrap modulo 2^32,
which §2.3.1 defines as LO's overflow behaviour; `~x` is `0 - x`, since
`i32` has no negation instruction.

**`&` and `|` short-circuit** (§2.3.1: "with short-circuit evaluation, as in
Java and C"). `i32.and`/`i32.or` evaluate both operands, so `Expr` lowers
them to an `If`: `l & r` is `l; if i32 (r) else (0)`, `l | r` is
`l; if i32 (1) else (r)`. The conformance suite's `test_43` depends on this.

**Comparisons produce `0`/`1` directly**, so `bool` needs no
materialization (§7.3.1); `!` is `i32.eqz`. Booleans are `i32` 0 or 1
throughout (§7.1.2).

**Strings are runtime calls, never instructions** (§7.2: "Student codegen
never touches string bytes"). `+`, `*`, `~` on strings call
`lo_string_concat`, `lo_string_repeat`, `lo_string_reverse`; `<`, `>`, `=`
call `lo_string_compare` and test its sign (`i32.eqz`, `0 lt_s`, `0 gt_s`
against the result), which is byte-wise, hence code-point, order (§2.3.1).
A non-empty literal is `lo_string_new` on its pooled bytes each time it is
evaluated; `""` is the address of the runtime's `LO_EMPTY_STRING` (ABI
§2.3), never an allocation.

**`null` is the offset 0** (§7.1.2); `=` on class types is `i32.eq` of
offsets.

**Every runtime call is a safepoint** (ABI §1, §3.3), and the collector
moves objects. So: pointer-typed variables live only in shadow-frame roots
(`Frame`), never in wasm locals; and an operand list whose later entries
may collect is staged into temporary roots before any of it is pushed
(`Operands.stage`), because a pointer sitting on the operand stack is
invisible to the collector. The frame itself is registered with
`lo_push_frame` on entry and `lo_pop_frame` on exit (ABI §3.3), carved
from the linker's `__stack_pointer` stack (§7.3.2).

**`return` is a branch, not `return`.** The epilogue must run once, after
the body, so a body is one `Block` and `Return e` is `e; local.set r; br` to
it (`Stmt`), with `local.get r` after the epilogue. The value travels in a
local rather than on the branch because LLVM 14's assembler, the grading
image's, does not credit a `br` with consuming its operand and rejects the
function with "superfluous return values"; a valueless branch is read the
same by every version.

**Method calls** evaluate the receiver, then the actuals left to right
(LO-3 §3.4.3), then check the receiver for null and call
`lo_abort_null_receiver` with the method's name (ABI §3.8), then dispatch
through the receiver's descriptor: `i32.load 0` (the descriptor),
`i32.load 28` (its vtable), `i32.load 4·slot`, `call_indirect` (§7.5).
Constructors and the runtime are direct `call`s.

**`new`** evaluates the actuals first (LO-3 §3.4.1), then `lo_alloc`, then
stores `LO_EMPTY_STRING` into every String-typed field before the
constructor runs (ABI §3.1: `lo_alloc` zero-fills, but a String's default is
the empty string, and that is codegen's job), then calls the constructor.

**Field stores of pointers go through `lo_gc_write_barrier`** (ABI §3.4);
scalar stores are `i32.store` at the field's offset, `12 + 4·index`.

**The preamble is codegen's, not the runtime's** (LO-3 §3.4.6). `in`,
`out`, `err` are static objects in `.data`, outside the collected heap
(safe by the ABI's rule that a collector never touches objects outside its
heap, §2.3); `Input`/`Output` methods are ordinary vtable entries whose
bodies call `lo_read_*`/`lo_print_*`. `err` branches on a hidden stream
field and writes through the host's `host_write_stderr` import, formatting
integers itself (`lo.stderr.int`, `Preamble.helpers`), which is why
`Div_u`, `Rem_u` and `Store8` are in the instruction type at all.

**`lo_entry`** (§7.7) calls `lo_runtime_init`, allocates `Main`, runs its
zero-argument constructor, calls `main`, and returns the `i32` as the exit
status, under a one-root frame of its own.

## How the model becomes text

`Wasm.Assembly.to_string` is the only serializer; nothing in `codegen/`
produces text. The output is one `.s` file for
`clang --target=wasm32-unknown-unknown -c`, laid out as:

1. **Declarations** (`Decl.to_lines`), one per line, first. LLVM requires a
   function's `.functype` before any `call` of it, so every function the
   object calls or defines is declared here: the runtime entry points
   (`Runtime.declarations`), the host import with its
   `.import_module`/`.import_name` pair, `.globaltype __stack_pointer, i32`,
   the helpers, `lo_entry`, and every method and constructor.
2. **Functions** (`Func.to_string`), each in its own section
   `.section .text.<symbol>,"",@`, as `.globl`, `.type <symbol>,@function`,
   the label, `.functype`, `.local i32, …` when there are locals, the body,
   `end_function`.
3. **Data** (`Data.to_string`), each object in its own
   `.section .rodata.<symbol>` or `.data.<symbol>`, `.p2align 2`,
   `.type <symbol>,@object`, the label, its contents, and
   `.size <symbol>, <bytes>` — LLVM refuses a data symbol without a size.
   Sizes are computed from the contents (`Data.size`): 4 per `Int32` or
   `Address`, 1 per `Byte`, the string length per `Bytes`/`Ascii`.

`Instr.to_lines` serializes a body. Each instruction is one line with no
indentation beyond the function's two spaces — nesting is expressed by
the keywords, not layout, which is what the assembler reads. The mapping
is the table above; the structural cases are:

- `Block (r, body)` → `block` or `block i32`, the body's lines, `end_block`;
  `Loop body` → `loop` … `end_loop`; `If (r, yes, no)` → `if` or `if i32`,
  the `yes` lines, then `else` and the `no` lines only if `no` is non-empty,
  then `end_if`. These are LLVM's keywords; the standard text format ends
  all three with `end`.
- `Const n` prints the `int32` in decimal, so `Int32.min_int` prints as
  `-2147483648`; `Address s` prints `i32.const s` and the assembler emits
  the relocation.
- `Load`/`Store`/`Store8 off` print the offset as a bare immediate
  (`i32.load 12`); alignment is left to its natural default.
- `Call_indirect sig` prints `call_indirect (i32, …) -> (i32)` with no
  table operand; the linker supplies `__indirect_function_table`.

Data contents print as `.int32 <n>`, `.int32 <symbol>` (a data address, or
a function's table index when the symbol is a function, as in vtables),
`.int8 <n>`, one `.int8` per byte of a `Bytes` (so UTF-8 and NUL need no
escaping), or `.ascii "…"` for a class name.

What the printer does *not* do: no peephole changes, no reordering, no
dead-code removal. The text is the tree, line for line, which is what lets
`test/asm.t` state expected output and the conformance runner check the
result end to end.

## Why this restriction is the right one

The value model (reference §7.1.2) collapses LO to one WebAssembly type,
so the parameterised productions collapse to their `i32` instances; the
course's subset (§7.3) then names the instructions codegen may emit, and
§7.3.4 fences off the rest. `Wasm.Instr.t` is that fence made into a type:
the lowering in `codegen/` cannot emit anything outside it, and anything
inside it prints to a form `clang` assembles and `wasm-ld` links against
the runtime archive, as `test/asm.t` and the conformance runner check.
