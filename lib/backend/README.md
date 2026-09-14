# The back end's model of WebAssembly

`wasm.ml` models what the back end assembles a program from — declarations,
functions, data — printed in the dialect LLVM's assembler reads. A function's
body is the assembly text itself. This note documents which instructions the
back end emits and the production of the WebAssembly Core Specification each
one instantiates, so a reader can check the output against something
normative and see exactly what was left out and why.

## Sources

1. **WebAssembly Core Specification**, Release 3.0 —
   <https://webassembly.github.io/spec/core/>. Two chapters matter:
   - *Structure → Instructions*
     (<https://webassembly.github.io/spec/core/syntax/instructions.html>):
     the abstract syntax the emitted instructions instantiate.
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
   the back end emits. What follows is that subset, plus the three
   instructions `err`'s integer formatter needs (§7.3.4 allows them where
   "the runtime's own string code" would need them).

## The instructions emitted, against the abstract syntax

The specification's instruction grammar (§ Structure → Instructions) is
parameterised by a number type; every alternative below is the `i32` case,
since the course's value model makes every LO value an `i32` (reference
§7.1.2). Left: the text `Emit` emits, which is LLVM's spelling. Right:
the production it instantiates.

### Numeric instructions

```
instr ::= numtype.const num | numtype.unop | numtype.binop | numtype.testop | numtype.relop
binop_iN  ::= add | sub | mul | div_sx | rem_sx | and | or | xor | shl | shr_sx | rotl | rotr
testop_iN ::= eqz
relop_iN  ::= eq | ne | lt_sx | gt_sx | le_sx | ge_sx
```

| emitted | production |
|---|---|
| `i32.const n` | `i32.const n` |
| `i32.add`, `i32.sub`, `i32.mul` | `i32.binop`, binop ∈ {add, sub, mul} |
| `i32.div_s`, `i32.rem_s` | `i32.binop`, binop ∈ {div_s, rem_s} |
| `i32.div_u`, `i32.rem_u` | `i32.binop`, binop ∈ {div_u, rem_u} |
| `i32.and`, `i32.or` | `i32.binop`, binop ∈ {and, or} |
| `i32.eqz` | `i32.testop` |
| `i32.eq`, `i32.lt_s`, `i32.gt_s` | `i32.relop`, relop ∈ {eq, lt_s, gt_s} |

`i32.const <symbol>` is the same production with a symbolic immediate: in
the object, that is `i32.const` plus an `R_WASM_MEMORY_ADDR_SLEB` relocation
the linker resolves to the symbol's address (Linking.md). It is the one
place a number is not known until link time.

Omitted, with the production that would admit them: the `unop_iN` family
(`clz`, `ctz`, `popcnt`, `extend`), the rest of `binop_iN` (`xor`, shifts,
rotates), `ne`/`le`/`ge` and every unsigned `relop`, and all conversion
operators (`cvtop`) — LO has one numeric type, so there is nothing to
convert. `i32.div_u`/`i32.rem_u` appear only in the stderr integer
formatter (reference §7.3.4).

### Variable instructions

```
instr ::= local.get localidx | local.set localidx | local.tee localidx
        | global.get globalidx | global.set globalidx
```

| emitted | production |
|---|---|
| `local.get i`, `local.set i`, `local.tee i` | as named |
| `global.get g`, `global.set g` | as named, the index given symbolically |

The `globalidx` is a name rather than a number because the only global
touched is the linker-synthesized `__stack_pointer`
(`.globaltype __stack_pointer, i32`; reference §7.3.2).

### Memory instructions

```
memarg ::= { align u32, offset u64 }
instr  ::= numtype.load loadop? memidx memarg | numtype.store storeop? memidx memarg | ...
```

| emitted | production |
|---|---|
| `i32.load off` | `i32.load memarg` |
| `i32.store off` | `i32.store memarg` |
| `i32.store8 off` | `i32.store storeop memarg`, storeop = 8 |

Only `memarg.offset` is written; `align` is left at its default,
which the text format defines as the access's natural alignment (§ Text
Format → Memory Instructions). `memidx` is always the module's single
memory (the multi-memory extension is out of scope);
`memory.size`/`memory.grow` and the bulk-memory
instructions are the runtime's business (reference §7.3.4). `i32.store8`
appears only in the stderr formatter.

### Control instructions

```
blocktype ::= typeidx | valtype?
instr ::= nop | unreachable
        | block blocktype instr* | loop blocktype instr* | if blocktype instr* else instr*
        | br labelidx | br_if labelidx | br_table labelidx* labelidx | return
        | call funcidx | call_indirect tableidx typeuse
```

| emitted | production |
|---|---|
| `block` / `block i32` … `end_block` | `block blocktype instr*` |
| `loop` … `end_loop` | `loop blocktype instr*`, blocktype empty |
| `if` / `if i32` … `else` … `end_if` | `if blocktype instr* else instr*` |
| `br d`, `br_if d` | `br labelidx`, `br_if labelidx` |
| `call f` | `call funcidx`, the index given symbolically |
| `call_indirect (i32, …) -> (i32)` | `call_indirect tableidx typeuse` |
| `unreachable` | `unreachable` |

The three bracketing forms are the only instructions with a combinator
(`Wasm.Body.block`, `loop`, `if_`): they take their bodies and emit the
matching `end_*`, so a bracket cannot be left open. Three points of
correspondence are worth stating precisely:

- **The brackets are the text form of a tree.** The specification's
  `block blocktype instr*` nests its body; the flat `block … end` is only
  its serialization, which is what the combinators write, using LLVM's
  `end_block`/`end_loop`/`end_if` where the standard text has a uniform
  `end`.
- **`result` is `blocktype` restricted.** `blocktype ::= typeidx | valtype?`;
  the combinators admit `valtype?` with valtype fixed to `i32` (`~result`).
  A `typeidx` blocktype (multi-value) never arises.
- **`if_` takes both arms**, as the abstract syntax does (`else instr*`,
  possibly empty); the text format lets an empty `else` clause be omitted,
  and the combinator omits it.

`labelidx` is a relative depth: `br d` leaves the `d`-th enclosing block.
`funcidx` and `tableidx` are symbolic: `call` names a function symbol, and
`call_indirect` names no table because the object has exactly one, the
linker-synthesized `__indirect_function_table` (Linking.md; LLVM's dialect
lets the table be omitted when reference types are off).

Omitted: `nop`, `br_table`, and `return`. A return is lowered as a branch
to the function's outermost block instead, so that the frame epilogue runs
once, after that block (see `Frame.define`).

## The other types

| model | specification / LLVM | notes |
|---|---|---|
| `Signature.t` | `functype ::= resulttype -> resulttype` (§ Structure → Types) | both sides `i32*`, so two counts |
| `Body.t` | `expr ::= instr*`, a function's body | the assembly lines themselves |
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
case below names the requirement, where it is stated, and what `Emit`
emits instead. These are the places a one-to-one translation would be
wrong.

**Division and modulo are total; `i32.div_s` and `i32.rem_s` are partial.**
LiveOak-2 chapter §2.3.1 defines `/` and `%` on every operand pair, after
the RISC-V M extension: `x / 0 = -1`, `x % 0 = x`, `INT_MIN / -1 = INT_MIN`,
`INT_MIN % -1 = 0`. The specification makes `i32.div_s` trap on a zero
divisor and on `INT_MIN / -1`, and `i32.rem_s` trap on a zero divisor
(`INT_MIN % -1` is already `0`). Reference §7.3.1 prescribes a guard around
each. `Emit.expr` lowers `Idiv` and `Imod` to calls of two helper functions,
`lo.idiv` and `lo.imod` (`Skeleton.idiv` and `Skeleton.imod`), whose bodies
are those guards:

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
Java and C"). `i32.and`/`i32.or` evaluate both operands, so `Emit.expr` lowers
them with `Body.if_`: `l & r` is `l; if i32 (r) else (0)`, `l | r` is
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
moves objects. So a pointer is never left on the operand stack, where a
collection could not update it: pointer-typed variables live only in
shadow-frame roots (`Frame`), and every operand list — a call's actuals, a
binary operator's sides — is evaluated into temporaries first, a root for
a pointer and a wasm local for a scalar (which must leave the stack too, to
keep its order), and pushed only once all are computed (`Emit.stage`). How
many temporaries a body needs is recorded by the claimed counts during emission;
`Frame.define` uses the final claimed counts to size the frame and declare locals.
The frame itself is registered with `lo_push_frame`
on entry and `lo_pop_frame` on exit (ABI §3.3), carved from the linker's
`__stack_pointer` stack (§7.3.2).

**`return` is a branch, not `return`.** The epilogue must run once, after
the body, so a body is wrapped with `Body.block` and `Return e` is
`e; local.set r; br` to it (`Emit.stmt`), with `local.get r` after the
epilogue. The value travels in a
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
calls the constructor. **Every constructor begins** by storing
`LO_EMPTY_STRING` into each of its class's String-typed fields (ABI §3.1:
`lo_alloc` zero-fills, but a String's default is the empty string, and that
is codegen's job; "before the constructor body executes" is satisfied at
the top of the body, and a delegation or `super(...)` is always the first
statement, so nothing is overwritten).

**Field stores of pointers go through `lo_gc_write_barrier`** (ABI §3.4);
scalar stores are `i32.store` at the field's offset, `12 + 4·index`.

**The preamble is codegen's, not the runtime's** (LO-3 §3.4.6). `in`,
`out`, `err` are static objects in `.data`, outside the collected heap
(safe by the ABI's rule that a collector never touches objects outside its
heap, §2.3); `Input`/`Output` methods are ordinary vtable entries whose
bodies call `lo_read_*`/`lo_print_*`. `err` branches on a hidden stream
field and writes through the host's `host_write_stderr` import, formatting
integers itself (`lo.stderr.int`, defined by `Skeleton.stderr_int`), which
uses `i32.div_u`, `i32.rem_u`, and `i32.store8`.

**`lo_entry`** (§7.7) calls `lo_runtime_init`, then `lo.start`, and returns
its `i32` as the exit status. `lo.start` allocates `Main`, runs its
zero-argument constructor, and calls `main` under a one-root frame.

## How the model becomes text

`Emit` produces instruction lines inside a `Wasm.Assembly.t`.
`Wasm.Assembly.to_string` formats the declarations, functions, and data
into one `.s` file for
`clang --target=wasm32-unknown-unknown -c`, laid out as:

1. **Declarations** (`Decl.to_lines`), one per line, first. LLVM requires a
   function's `.functype` before any `call` of it, so every function the
   object calls or defines is declared here: the runtime entry points
   (`Skeleton.declarations`), the host import with its
   `.import_module`/`.import_name` pair, `.globaltype __stack_pointer, i32`,
   the helpers, `lo_entry`, `lo.start`, and every method and constructor.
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

A body is already text: `Emit` writes each instruction as the line the
assembler reads, and `Func.to_string` indents them two spaces under the
function's header — nesting is expressed by the bracket keywords, not
layout. The only instructions not written literally are the brackets,
which `Body.block`/`loop`/`if_` close (`block` or `block i32` … `end_block`;
`loop` … `end_loop`; `if` or `if i32` … `else` … `end_if`, the `else`
omitted when its arm is empty). Offsets are bare immediates (`i32.load
12`), alignment left to its natural default; `call_indirect` carries its
type and no table operand.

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
§7.3.4 fences off the rest. The tables above are that fence: every
instruction `Emit` emits is in them, and `test/asm.t` and the
conformance runner check that what it emits is what `clang` assembles and
`wasm-ld` links against the runtime archive.
