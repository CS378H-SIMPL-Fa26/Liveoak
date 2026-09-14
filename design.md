# LiveOak compiler: design

The architecture of `liveoakc` and the decisions behind it. `README.md`
covers layout and usage.

## 1. Architecture

### 1.1 Libraries

Six libraries, layered strictly: nothing depends on a layer above it.

```
liveoak_support     loc, nonempty, diag, error_code, pass, sexp
      ^
liveoak_frontend    token, lexer, parser, ast, ast_printer, pretty, string_lit
      ^
liveoak_sema        wellformed, inherit, resolve, symtab, typecheck, typed_ast, entrypoint
      ^
liveoak_ir          layout
      ^                    ^
liveoak_interp      liveoak_backend (wasm, emit, frame, literals, skeleton, abi_constants)
      ^                    ^
bin/main.ml         the liveoakc CLI (Core.Command); assembles the pipeline
```

- `support` is the kernel every layer sees: source locations, diagnostics,
  the error-code vocabulary, the pass framework, and the s-expression
  builder every IR dump renders through. It depends on nothing in the
  project.
- `frontend` turns text into the surface `Ast`. It exports the AST type, a
  dump, and a pretty printer that re-emits source.
- `sema` holds one module per semantic phase. It depends on `frontend` for
  the `Ast` type only, never on the lexer or parser.
- `ir` computes, once, the facts about classes that every consumer of the
  checked program needs at run time: effective fields, vtables, dispatch.
- `interp` and `backend` consume `Typed_ast` and `Layout.t` and know nothing
  of the surface syntax. The backend is further split into a
  language-agnostic model of a WebAssembly object (`wasm.ml`) and the
  LO-specific lowering (`emit.ml` and its helpers; see §8).
- `bin/main.ml` is the only place the whole pipeline is assembled, and the
  only code with dependencies beyond the stdlib.

### 1.2 The pipeline

```
text --lexer--> tokens --parse--> Ast
    --wellformed--> Ast                 (validates, returns input unchanged)
    --inherit-----> Ast                 (validates, returns input unchanged)
    --resolve-----> Ast * Symtab.t      (adds a side table)
    --typecheck---> Typed_ast           (fresh tree; Symtab consumed)
    --entrypoint--> Typed_ast           (validates Main.main)
    --layout------> Typed_ast * Layout.t (adds a side table)
    --> Interpreter.run  |  Emit.program --> Wasm.Assembly --> clang -c --> .o
```

Each arrow after the lexer is a `Pass.t`, and the driver composes them with
a plain pipe.

## 2. The pass system

### 2.1 What a pass is

A pass is a function from one IR to the next, packaged with a name, the
phase's sentinel error code (its `E_*_OTHER`), and optional printers for its
input and output.

The pass type is deliberately first-order. There is no pass registry, no
dependency graph and no automatic ordering; with this few passes that would
be overkill.

### 2.2 Intermediate representations: one concrete module per stage

The pipeline uses four distinct IR types, in the nanopass style: the
surface `Ast`, the surface `Ast` paired with a `Symtab.t` side table,
`Typed_ast`, and `Typed_ast` paired with a `Layout.t` side table. Each tree
is built from concrete OCaml records and variants with no type parameters.
When a pass changes what the tree carries, it builds a fresh tree of the next
type, and constructors that a later phase has no use for simply do not exist
in its tree.

Examples of what this buys:

- `Ast.expr_kind` has `Var of string` and `SuperCall`; `Typed_ast.Expr.kind`
  has `Var of Binding.t` (a resolved local, field or preamble global) and no
  `SuperCall` at all, because a super call is a `MethodCall` whose
  `dispatch` is `Direct`.
- `Typed_ast.Expr.t` carries `ty : Ast.ty` on every node with the documented
  invariant that it is never `TVoid`; `Stmt.CallStmt` holds calls whose
  target returns void, and `Expr.MethodCall` holds calls whose target does
  not.
- Blocks are `Stmt.t Nonempty.t` and locals are hoisted to
  `Method.locals : Var.t list` with frame slots already assigned, so scoping
  is finished before either back end sees the tree.

The cost is a second tree definition of comparable size and a conversion pass
that rebuilds every node. For LO the whole typed tree is about 200 lines of
interface, and the conversion pass *is* the type checker, which would have to
visit every node anyway. Validating passes that add nothing (`wellformed`,
`inherit`, `entrypoint`) return their input unchanged rather than copying it
into a new type; only a pass that establishes new per-node facts earns a new
tree.

### 2.3 Alternatives considered

**A single AST with mutable or optional annotations.** Give every expression a
`ty : Ast.ty option ref` (or a mutable field) that the type checker fills in.
Rejected because the invariant lives in the programmer's head: every consumer
must handle `None`, nothing stops a pass from reading an annotation before it
is written, and structural equality and printing get noisier. The typed tree
makes "this node has a type" a fact of the type system.

**A phase-indexed GADT.** One tree type indexed by a phantom phase:

```ocaml
type parsed and typed
type _ expr =
  | Var       : string -> parsed expr
  | Bound     : Binding.t * ty -> typed expr
  | Binary    : binop * 'p expr * 'p expr -> 'p expr
  ...
```

This looks like it gives the same guarantees in one definition. In practice:

- Any function generic over the phase (a location extractor, a dump, an
  `iter`) needs locally abstract types and polymorphic recursion
  annotations, and exhaustiveness checking turns into a negotiation with
  the compiler about which constructors are "impossible" at which index.
- The type errors are the real problem. A mistake in a match arm reports
  something like `This pattern matches values of type parsed expr but a
  pattern was expected which matches values of type $0 expr; the type
  constructor $0 would escape its scope`. This is a nightmare for a team. 
  This illustrates a further point, which is that GADTs are complex to 
  understand and use correctly for programmers who are relatively new to 
  OCaml. We sacrifice verbosity for a more intuitive design.
- Per-node annotations (a type on every typed expression) do not fit an
  index well; they end up duplicated on every constructor or bolted on as a
  wrapper record anyway, which is what the separate-module approach does
  directly and without the index.

**Trees that grow.** The GHC approach: one tree with an extension point per
constructor, filled by a type family indexed on the phase. OCaml has no type
families, so the emulation is either a type parameter per extension point
(`('var, 'call, 'lit, ...) expr`, which grows with the tree) or a functor
`Ast.Make (X : EXTENSIONS)` with one abstract type per hook, instantiated per
phase. Every traversal then becomes a functor too, every printer must be handed
printers for the extensions, and the type of "an expression" becomes
`Ast.Make(Typed_ext).expr`. That pays off when one large tree is shared by
many independent tools; we have one small tree and a handful of passes we
control, so copying it is cheaper than the abstraction.

**Why the side table for name resolution and not a resolved tree.** LO has
flat per-body scoping: a name in a method body means the same thing at every
occurrence, so resolution is a function of `(body, name)` rather than of the
occurrence. A resolved tree would attach the same binding to every use of a
name. `Symtab.t` holds those per-body scopes plus class and member
signatures, `resolve` returns the unchanged surface tree paired with it, and
`typecheck` bakes each binding into `Typed_ast` when it visits the use. The
table is consumed there and does not survive the pass.

## 3. Lexer

`Lexer.t` is a mutable cursor over the whole source string: position, current
line, and a small lookahead list.

- **Pull-based.** `next`, `peek` and `peek2` scan tokens on demand; nothing
  materializes the token stream. `peek2` exists because the parser needs
  two tokens of lookahead in exactly two places (see §4).
- **Integer literals** are stored as `int32` and checked against
  `2147483647` at lex time; negation is an operator, so the literal itself
  must fit the positive range.
- **String literals** are decoded in the lexer: `\" \\ \n \t \r` and
  `\u{...}` escapes are resolved, `\u{...}` must denote a Unicode scalar
  value (`E_INVALID_UNICODE_ESCAPE` otherwise), raw multi-byte input is
  validated as UTF-8, and a literal may not span source lines. The token
  carries the decoded bytes, so nothing downstream ever sees an escape.
- **Trivia** is whitespace and `//` comments.

All lexical failures carry `E_PARSE_PHASE_OTHER` except the Unicode-escape
case, which has its own code.

## 4. Parser

A straightforward recursive-descent parser over `Lexer.t`, one function per
nonterminal, producing the surface `Ast`.

- **Cast versus grouping is left-factored.** `((T) e)` and `((e) op e)`
  share the prefix `( (`. After consuming it, a type keyword settles it at
  once; a lone identifier followed by `)` is a type exactly when an
  expression start follows.
- **Declaration versus statement** in a block is decided by `starts_decl`:
  a type keyword, or `IDENT IDENT` (a class-typed declaration), using two
  tokens of lookahead.
- **The grammar's `+` closures are `Nonempty.t`** (a block's statements, a
  declaration's names, a class's constructors when the section is present),
  so emptiness is unrepresentable rather than checked.

### 4.1 Surface AST choices

- Method-call receivers are expressions (`MethodCall of expr * string *
  expr list`), so `null.m()` and `(new C()).m()` parse; the type checker
  owns `E_NULL_LITERAL_RECEIVER`. `super` is a receiver form, never a
  value, so `SuperCall` is its own constructor.
- Constructors are `constructor_decl Nonempty.t option` on the class:
  `None` is the implicit field-derived constructor, which the type checker
  synthesizes. Keeping the distinction in the tree means later phases can
  tell "declared no constructors" from "declared an empty one".
- A `var_decl` carries a nonempty list of names (`int a, b, c;`) with a
  location per name, so duplicate-declaration diagnostics point at the
  right one.

## 5. Semantic analysis

One module per phase of the error-code taxonomy, in `lib/sema`, named after
its section of the vocabulary.

### 5.1 Well-formedness (`Ast -> Ast`)

Structural checks that need no names resolved and no types:

- **Flat per-body scopes.** LO hoists every `VarDecl` of a body, however
  deeply nested in blocks, into one namespace shared with the formals.
- **Declaration uniqueness** of classes, fields, methods, and constructor
  arities within a class.
- **Control structure.** `break` only inside a loop; a non-void method
  returns on every path (`E_RETURN_MISSING`, a structural check over
  `if`/`else` and trailing statements); no `return` in a void method or a
  constructor.
- **`void` in illegal positions**: fields, formals, locals.

It returns its input unchanged. It does not resolve names, check expressions,
or synthesize constructors.

### 5.2 Inheritance (`Ast -> Ast`)

Declaration-only checks over the class hierarchy, before any symbol table
exists: parents exist and are user classes, the parent relation is acyclic,
no field is redeclared anywhere below its declaration, overrides keep their
exact signature, an inheriting class declares a constructor section, and
every `super(...)` and `super.m(...)` has a target. `Main` may not extend
anything.

### 5.3 Name resolution (`Ast -> Ast * Symtab.t`)

`resolve` builds the symbol table and validates what can be validated
without expression types: declared class types exist, variables are bound,
reserved names are not reused, constructor delegations name an existing
arity and form an acyclic graph.

`Symtab.t` is a side table (see §2.3 for why), structured as:

- A class scope per class, including the preamble classes `Input` and
  `Output`, with the parent link that lookups follow.
- Per body (method or constructor), a `Method_scope` mapping names to
  `Binding.t = { kind : Formal | Local; slot; ty; loc }`. **One slot space
  per body**: formals first in declaration order, then hoisted locals. Both
  back ends index frames by these slots.
- Fields carry a logical index in object layout. A subclass's own fields
  continue numbering from the parent's, so objects are laid out parent-first
  and an inherited field has one index everywhere.
- `subtype`, `join` (nearest common ancestor), `ancestors`, and
  `lookup_instance` (frame bindings, then own and inherited fields, then the
  preamble globals `in`/`out`/`err`).

### 5.4 Type checking (`Ast * Symtab.t -> Typed_ast`)

The type checker is the one conversion pass. It walks the surface tree with
a context (symbol table, owning class, body scope, expected return type) and
constructs a fresh `Typed_ast`, raising on the first mismatch with the
specific code the vocabulary assigns to that position.

What the typed tree carries, and why:

- **A type on every expression, never void.** `Expr.t = { desc; ty; loc }`.
  Void calls are statements (`Stmt.CallStmt`), non-void calls are
  expressions (`Expr.MethodCall`); `E_NONVOID_CALL_AS_STATEMENT` and
  `E_VOID_CALL_IN_EXPRESSION` are raised while sorting them, and neither
  back end ever sees a discarded value.
- **`null` is typed by context.** A bare `null` takes the class type the
  surrounding assignment, actual, return or conditional branch expects,
  which is how the interpreter and code generator know the static type of
  every slot without a separate "null type".
- **Monomorphic operators.** Surface `Add` becomes `Iadd` or `Sconcat`,
  surface `Mul` becomes `Imul` or `Srepeat`, `Eq` becomes `Ieq`, `Seq` or
  `Req`, and so on; `resolve_binary` is the single table that maps
  `(op, left type, right type)` to an operator and a result type.
- **Resolved references.** `Var of Binding.t` (local slot, field index on
  `this`, or preamble global); assignment targets are the `Target.t` subset
  that excludes globals. Calls carry a `Method_ref.t` (owner, name,
  parameter and return types) and a `dispatch`: `Virtual` for ordinary
  calls, `Direct` for `super.m(...)`, whose implementation is found by
  walking the static parent chain. `new` carries a `Constructor_ref.t`.
- **Casts are classified.** `Cast (Upcast, e)` is the identity;
  `Cast (Downcast, e)` checks the runtime class. Unrelated types are a
  static error. `InstanceOf (e, C)` has type bool.
- **Frames are laid out.** `Method.formals` and `Method.locals` are
  `Var.t` lists with slots, taken from the symbol table in slot order.
  Constructors carry their checked delegation (target and actuals) and a
  body that may be empty.
- **Synthesized and intrinsic members.** A class with no constructor
  section gets a synthesized field-derived constructor before its
  constructors are checked. The preamble classes' methods have
  `Intrinsic` bodies (`Read_int`, `Print_string`, ...), so the interpreter
  and code generator implement I/O by matching on an enumeration rather
  than by name.

### 5.5 Entry point (`Typed_ast -> Typed_ast`)

`Main` must exist, must have a zero-argument constructor, and must declare
`int main()` with no formals. This runs last because it inspects typed
signatures and synthesized constructors.

## 6. Layout (`Typed_ast -> Typed_ast * Layout.t`)

The last pass before execution, in its own library `liveoak_ir` because it
belongs to neither the checker nor a particular consumer. It computes what an
instance of each class looks like and how a method is found from one, once,
for both the interpreter and the code generator.

### 6.1 What it holds

Per class, keyed by name:

- **`ancestors`**, the parent chain nearest first. `subtype` is membership
  in it.
- **`fields`**, the effective fields: the parent's, then the class's own, in
  index order.
- **`vtable`**, implementations in slot order. An inherited method keeps its
  parent's slot and implementation, an override replaces the implementation
  in that slot, and a new method takes the next slot.
- The method and constructor bodies of the class, and `entry`: Main's
  zero-argument constructor and its `main`, which `entrypoint` proved exist.

`dispatch ~runtime_class ~name` is the named entry of the runtime class's
vtable. The interpreter uses it directly; the code generator uses `slot`
and lets the descriptor in memory do the same lookup.

No additional facts are computed here; the information is simply collected
so that any downstream consumer has one authoritative source of truth.

### 6.2 Why a pass and not a helper

It is a `Pass.t` like the others so that `-dump-after layout` prints it. The
dump is the one place the object model is stated in full, and tests assert
vtable slots and field order against it instead of grepping assembly. Also,
since virtually any kind of interesting backend would need some if not all of
the information presented therein, we chose to promote it to be a pass so
that any future backends running afterwards would be forced to at least
accept the above if not use it.

## 7. Interpreter

Todo

## 8. WebAssembly back end

`Emit.program : Typed_ast.t * Layout.t -> Wasm.Assembly.t` lowers the checked
program to one relocatable object, printed as LLVM's wasm32 assembly. The CLI
hands that text to `clang --target=wasm32-unknown-unknown -c`; the grading
contract links the object against the course runtime with `wasm-ld`. The
compiler's responsibility ends at the assembly text. `lib/backend/README.md`
is the reference for the instructions emitted; this section is about the
shape of the code and the decisions behind it.

### 8.1 Modules

```
Emit           one emitter per nonterminal of the typed tree; exports program
  Frame        a function's places (roots, wasm locals, temporaries) and its
               prologue/epilogue
  Literals     the data objects for every string the program can name
  Skeleton     what every object contains regardless of the program
  Abi_constants  the runtime ABI as numbers and symbol names
Wasm           the target: declarations, functions, data; prints itself
```

`Wasm` knows nothing of LO. Everything else knows nothing of assembly syntax
beyond writing instruction lines. `Layout` (§6) supplies field order, vtable
slots and the dispatch targets; the backend adds only the byte-level facts
the interpreter has no use for (offsets, sizes, symbols).

`Emit` is structured as the typed tree is: `expr`, `call`, `stage`, then
`stmt`/`block`/`stmts`, then `method_`, `constructor`, `class_`, `program`.
Reading it top to bottom follows the nonterminals in order, and each emitter
produces the part of `Wasm` its level corresponds to — instruction lines for
expressions and statements, a `Func.t` for a method or constructor, a
function list and a data list for a class, and the `Assembly.t` for the
program.

### 8.2 Modelling the assembly

`Wasm.Body.t` is `string list`: a function body is the assembly, one
instruction per line, exactly as the assembler reads it. The only
constructors are for structured control — `Body.block`, `Body.loop`,
`Body.if_` — which add the matching `end_*` line so a bracket cannot be left
unbalanced. Above bodies the model is the three things an object contains:

- `Decl.t` — a `.functype` for every function the object calls, an
  `Import` from the host (`host_write_stderr`), and the linker's
  `__stack_pointer` global;
- `Func.t` — symbol, signature (a count of `i32` parameters and results,
  since every LO value is an `i32`), extra locals, body;
- `Data.t` — a symbol, its section, and a list of `Int32 | Address | Byte |
  Bytes | Ascii` from which `.size` is derived. `Address sym` is a `.int32
  sym` relocation: the linker fills in a data symbol's address or, for a
  function, its index in the function table.

`Assembly.to_string` prints declarations, then functions, then data. It does
no optimization and no checking; what the emitter writes is what clang sees.

**Alternatives considered.**

*Modeling the instruction set.* The first version had a `Wasm.Instr.t`
variant, one constructor per mnemonic (`Local_get of int | Load of int |
Call of string | If of ... | ...`), and a printer. It was a second, noisier
spelling of the assembly — readers translated `Load 28` back to `i32.load
28` to check the emitter against the reference — and the type guaranteed
nothing clang does not already check. With no passes to run over
instructions, the tree had no consumer but the printer. What stays typed is
what the emitters compose — declarations, functions, data — where a symbol,
a signature or a size can go wrong silently.

*WAT.* WAT has no relocations: a descriptor cannot hold the address of its
vtable, nor a vtable a function's table index, without the compiler laying
out memory itself — memory the separately linked runtime also owns. The
LLVM dialect gives `.int32 sym` and lets `wasm-ld` place both.

### 8.3 Objects and dispatch

Everything is an `i32`: an integer, a boolean (0/1), or a linear-memory
offset (`null` is 0). The runtime ABI fixes the object model and the backend
only reproduces it:

- An instance is a 12-byte header followed by 4-byte fields in `Layout`
  order, so field `i` is at offset `12 + 4i` and an inherited field has the
  same offset in every subclass.
- A class descriptor is a 32-byte `.rodata` object: name, parent, instance
  size, pointer-field offsets (for the collector), and the vtable address.
  `Emit.class_` writes one per user class, from `Layout.fields` and
  `Layout.vtable`.
- A vtable is a `.rodata` array of function-table indices. A virtual call
  loads the receiver's descriptor, its vtable, the slot `Layout.slot` gives
  the method, and `call_indirect`s with the method's signature. A
  `super.m(...)` call (`dispatch = Direct`) is a plain `call` of the
  resolved symbol. `new` calls `lo_alloc` with the descriptor, then the
  constructor's symbol directly.
- `in`, `out` and `err` are static instances in `.data`: a header pointing
  at the preamble class's descriptor, and for `Output` one hidden field
  selecting the stream. The preamble methods are `Intrinsic` bodies
  (§5.4) that branch on that field: stdout through the runtime's
  `lo_print_*`, stderr through the host's `host_write_stderr` import.

Symbols are `lo.user.Owner.m`, `lo.ctor.Owner.arity`, `lo.class.C`,
`lo.vtable.C`, and so on, all derived in `Abi_constants`, so any module can
name a class's descriptor or a method's implementation without a table.

### 8.4 Frames and the collector

The runtime's collector moves objects. It finds live pointers through a
*shadow stack*: each function registers a frame — `{parent; num_roots;
roots[]}` in linear memory, carved off the linker's `__stack_pointer` stack
and 16-byte aligned — with `lo_push_frame`, and releases it with
`lo_pop_frame`. The collector reads and rewrites the roots; it cannot see
wasm locals or the operand stack. That fact drives the whole design of
`Frame`.

**Places.** A variable lives in a *place*: a root slot if its type is a
pointer (`String` or a class), a wasm local otherwise. Both are numbered
`this + slot` from the typed tree's per-body slot (§5.3), so the
interpreter's frame and the compiled frame agree on the index of every
variable; the counterpart index (the root of a scalar, the local of a
pointer) is simply unused. `Frame.read` and `Frame.write` produce the lines
for a place — `local.get fp; i32.load 8+4i` for a root, `local.get i` for a
local — and `Emit` never spells an offset itself.

**Temporaries.** A pointer may never sit on the operand stack across a call,
since every runtime entry point is a safepoint and any method may reach
one; after a collection the value on the stack is stale. So an operand list
(a call's actuals, a binary operator's operands) is *staged*: each operand is
evaluated into a fresh temporary — a root for a pointer, a wasm local for a
scalar, which must leave the stack too to preserve the order — and only
after all are computed are they pushed together (`Emit.stage`). The same
holds for the object under construction in `new`, the receiver of a call
while its actuals are evaluated, and the value of a pointer field store
while `this` is reloaded.

Temporaries are *claimed* during emission. `Frame.temporary frame claimed ty`
returns the next place of that kind and the count after it; `Emit` threads
the count in its `env` record alongside the layout and the frame, so every
emitter has type `env -> ... -> Body.t * env`. After the body is emitted the
final count sizes the frame and the `.local` declaration.

**The function.** `Frame.define frame claimed body` wraps the body: the
prologue carves the frame, writes `num_roots`, initializes every root (the
receiver and pointer formals from their parameters, `String` locals to the
runtime's `LO_EMPTY_STRING`, everything else to null — the collector reads
every root, so none may hold garbage) and calls `lo_push_frame`; the
epilogue pops it and restores `__stack_pointer`. The body sits in a `block`;
a `return` writes the result local and branches to that block, so there is
exactly one exit path and the epilogue is emitted once. (A `br` never carries
a value: LLVM 14, the grading image's assembler, rejects it.)

**Alternatives considered.**

*Pointers in wasm locals, spilled to roots around calls.* The reference
design in many GC'd-to-wasm compilers, and cheaper at run time: no memory
traffic to read a variable. Rejected because every call site would need
spill and reload code for every live pointer, which is the analysis the
backend otherwise avoids entirely, and the interpreter's slot numbering
would no longer describe the compiled frame. LO programs are small; the
extra loads are not where their time goes.

*Every value in a root, scalars included.* One mechanism instead of two.
Rejected because roots must hold null or an object — the collector
dereferences them — so an integer in a root would have to be boxed or
tagged, and the ABI has neither.

*Temporaries as a mutable counter in the frame.* The obvious imperative
design: `Frame.temporary frame ty` bumps a `mutable` field and returns the
place. It works, but makes the emitters' evaluation order load-bearing in a
way nothing in their types shows: two emitters called in the wrong order
silently share a slot. Threading `claimed` through `env` costs a tuple on
every return and in exchange the compiler checks that every claim is
sequenced, and `Frame` has no state at all — `Frame.t` is the function's
facts (symbol, signature, formals, locals) and every index is a pure
function of them.

*A prepass that counts temporaries.* Since claims are deterministic, the
count could be computed by a walk of the typed tree before emission, and
then `Frame` would be complete before `Emit` starts. This is what the code
did for a while. It was removed because the walk restated the emitters'
claiming policy in a second place (one per operand, one for a `new`'s
object, one for a call's receiver, one for a field store's value), which
drifted whenever an emitter changed.

### 8.5 What every object contains

`Skeleton` is a constant `Assembly.t` — declarations, then functions, then
data — that `Emit.program` prefixes to the program's own parts:

- the `.functype` of every runtime entry point, the stderr import, and the
  stack-pointer global;
- `lo_entry`, the exported entry, which initializes the runtime and calls
  `lo.start`; `lo.start`, built through `Frame` like any user function,
  whose one root holds the `Main` object across its constructor before
  `main` is called; `lo.idiv`, `lo.imod`, and `lo.stderr.int`, the
  integer formatter for `err` (the runtime prints only to stdout);
- the three preamble instances and a scratch object.

`lo_entry` has no frame on purpose: the runtime must be initialized before
any frame is pushed, and giving it a frame put `lo_runtime_init` after
`lo_push_frame`.

`Literals` walks the typed tree once and emits one `.rodata` object per
distinct string the program can name: its non-empty string literals, the
method names `lo_abort_null_receiver` prints, and the words `err` prints.
The symbol of a literal is a function of its bytes (`.L.str.` and the bytes
in hexadecimal), so an emitter names a literal without a table and
`Literals` cannot disagree with it. The empty string is the runtime's
`LO_EMPTY_STRING`, never allocated.

### 8.7 Assembling and linking

`liveoakc asm` prints the assembly; `liveoakc compile -o FILE` writes it to a
temporary file and runs `clang --target=wasm32-unknown-unknown -c`. The link
line — `wasm-ld --no-entry --export=lo_entry --allow-undefined` against the
runtime archive — belongs to the contract script and the conformance
runner's constants, not the compiler, since the runtime's location is the
harness's to know.

Two properties of the toolchain shape what the backend tests. LLVM 14 in the
grading image is why branches never carry values (§8.4). `wasm-ld`'s default
64 KiB stack is placed after static data, so a program recursing a few
thousand frames deep overflows the shadow stack into the runtime's own
data and aborts as if out of memory, rather than trapping; raising the stack
(`-z stack-size`) is a link-line decision and is left to the harness.

### 8.8 Verification

`test/asm.t` checks representative assembly, and the conformance runner
(`test/conformance`) compiles, links and runs every course program in
`compile` mode alongside `interpret` mode, so the two back ends are checked
against each other on exit code and output. Because the compiled frame and
the interpreter's frame index variables identically and both dispatch
through `Layout`, a divergence between them points at a runtime-ABI detail
(a default value, an offset, a zero-fill assumption) rather than at the
semantics, which is where the two are most likely to differ.
