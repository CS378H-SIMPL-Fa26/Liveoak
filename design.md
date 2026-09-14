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
liveoak_interp      liveoak_backend (wasm model + codegen/)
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
  language-agnostic model of WebAssembly (`wasm.ml`) and the LO-specific
  lowering (`codegen/`).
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
    --> Interpreter.run  |  Codegen.emit --> Wasm.Assembly --> clang -c --> .o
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

Todo
