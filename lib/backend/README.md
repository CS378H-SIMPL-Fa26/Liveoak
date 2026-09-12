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

## Why this restriction is the right one

The value model (reference §7.1.2) collapses LO to one WebAssembly type,
so the parameterised productions collapse to their `i32` instances; the
course's subset (§7.3) then names the instructions codegen may emit, and
§7.3.4 fences off the rest. `Wasm.Instr.t` is that fence made into a type:
the lowering in `codegen/` cannot emit anything outside it, and anything
inside it prints to a form `clang` assembles and `wasm-ld` links against
the runtime archive, as `test/asm.t` and the conformance runner check.
