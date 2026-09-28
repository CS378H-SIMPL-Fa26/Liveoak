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
  LO-specific lowering (`emit.ml` and its helpers; see §9).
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

- `Ast.Expr.kind` has `Var of string` and `SuperCall`; `Typed_ast.Expr.kind`
  has `Var of Binding.t` (a resolved local, field or preamble global) and no
  `SuperCall` at all, because a super call is a `MethodCall` whose
  `dispatch` is `Direct`.
- `Typed_ast.Expr.t` carries `ty : Ty.t` on every node with the documented
  invariant that it is never `Ty.Void`; `Stmt.CallStmt` holds calls whose
  target returns void, and `Expr.MethodCall` holds calls whose target does
  not.
- Blocks are `Stmt.t Nonempty.t` and locals are hoisted to
  `Method.locals : Var.t list` with frame slots already assigned, so scoping
  is finished before either back end sees the tree.

The cost is a second tree definition of comparable size and a conversion pass
that rebuilds every node. For LO the whole typed tree is about 200 lines of
interface, and the conversion pass _is_ the type checker, which would have to
visit every node anyway. Validating passes that add nothing (`wellformed`,
`inherit`, `entrypoint`) return their input unchanged rather than copying it
into a new type; only a pass that establishes new per-node facts earns a new
tree.

### 2.3 Alternatives considered

**A single AST with mutable or optional annotations.** Give every expression a
`ty : Ty.t option ref` (or a mutable field) that the type checker fills in.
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

## 5. Syntax trees

Two trees, one per side of the type checker: the surface `Ast` in
`lib/frontend` and `Typed_ast` in `lib/sema`. §2.2 explains why they are two
concrete types rather than one annotated tree; this section is about their
shape.

### 5.1 The surface `Ast`

`Ast` mirrors the grammar: one type per nonterminal, one constructor per
production, the grammar's `+` as `Nonempty.t`, and nothing the parser did
not see — names are strings, operators are the surface set (`Add`, not yet
integer or string addition). Where the grammar has a special form, so does
the tree: `super.m(...)` is `SuperCall`, since `super` is a receiver form
and not a value; a constructor body is a `delegation option` followed by
declarations and statements, since it may be empty and the delegation is a
prefix rather than a statement; and a class with no constructor section is
`constructors = None`, distinct from an empty one, so the checker knows to
synthesize the field-derived constructor.

### 5.2 The `Typed_ast`

`Typed_ast` is what both back ends consume, so it carries every fact they
need and none they must recompute. Nonterminal by nonterminal, condensed
(locations omitted):

| Nonterminal | Surface `Ast` | `Typed_ast` |
| --- | --- | --- |
| Program | `ClassProgram of Class.t list` | `Program of Class.t list` |
| Class | `Class.t = { name; parent : string option; fields : Var_decl.t list; constructors : Constructor.t Nonempty.t option; methods : Method.t list }` | `{ name; parent : string option; fields : Field.t list; constructors : Constructor.t list; methods : Method.t list }` |
| Field | part of `Var_decl.t = { ty : Ty.t; names : (string * Loc.t) Nonempty.t }` | `Field.t = { owner; name; index : int; ty }` |
| Method | `Method.t = { ret : Ty.t; name; formals : Formal.t list; body : Stmt.block }` | `Method.t = { target : Method_ref.t; formals : Var.t list; locals : Var.t list; body : Source of Stmt.block \| Intrinsic of intrinsic }` |
| Constructor | `Constructor.t = { formals : Formal.t list; delegate : (This of Expr.t list \| Super of Expr.t list) option; decls : Var_decl.t list; stmts : Stmt.t list }` | `Constructor.t = { target : Constructor_ref.t; formals : Var.t list; locals : Var.t list; delegate : { target : Constructor_ref.t; actuals } option; body : Stmt.t list }` |
| Variable | `Formal.t = { ty : Ty.t; name }`, or a name in a `Var_decl.t` | `Var.t = { name; slot : int; ty }` |
| Block | `Stmt.block = { decls : Var_decl.t list; stmts : Stmt.t Nonempty.t }` | `Stmt.block = Stmt.t Nonempty.t` |
| Stmt | `Assign of string * Expr.t \| CallStmt of Expr.t * string * Expr.t list \| SuperCallStmt of string * Expr.t list \| If of Expr.t * block * block \| While of Expr.t * block \| Break \| Return of Expr.t \| Skip` | `Assign of Target.t * Expr.t \| CallStmt of Expr.call \| If of Expr.t * block * block \| While of Expr.t * block \| Break \| Return of Expr.t \| Skip` |
| Expr | `Expr.t = { desc; loc }`, `desc = Lit \| Var of string \| This \| Null \| New of string * t list \| MethodCall of t * string * t list \| SuperCall of string * t list \| Unary \| Binary of binop * … \| Cond \| Cast of Ty.t * t \| InstanceOf of t * string` | `{ desc; ty : Ty.t; loc }`, `desc = Lit \| Var of Binding.t \| This \| Null \| New of Constructor_ref.t * t list \| MethodCall of call \| Unary \| Binary of binop * … \| Cond \| Cast of (Upcast \| Downcast) * t \| InstanceOf of t * string` |
| Call | spelled out in `MethodCall`/`SuperCall` | `call = { receiver : t; target : Method_ref.t; actuals : t list; dispatch : Virtual \| Direct }` |
| Operators | `binop = Add \| Sub \| Mul \| Div \| Mod \| And \| Or \| Lt \| Gt \| Eq`, `unop = Neg \| Not` | `binop = Iadd \| Isub \| Imul \| Idiv \| Imod \| Ilt \| Igt \| Ieq \| Sconcat \| Srepeat \| Slt \| Sgt \| Seq \| Req \| And \| Or`, `unop = Ineg \| Srev \| Not` |
| Reference | a `string` wherever a name appears | `Binding.t = Local of Var.t \| Field of Field.t \| Global of Global.t`, with `Global.t = In \| Out \| Err`; `Target.t = Local \| Field`; `Method_ref.t = { owner; name; params; ret }`; `Constructor_ref.t = { owner; params }` |

The shape follows one question, asked of every node: what would a back
end have to look up here? Whatever the answer was became a field — a
string became a `Binding.t`, `Method_ref.t`, `Constructor_ref.t` or
`Field.t`; every expression got its static type; each operator was split by
operand type; locals were hoisted with slots. What no back end needs is
gone: `SuperCall` is a `MethodCall` with `dispatch = Direct`, and the
constructor `option` is a list with the synthesized one in it.

## 6. Semantic analysis

One module per phase of the error-code taxonomy, in `lib/sema`, named after
its section of the vocabulary.

### 6.1 Well-formedness (`Ast -> Ast`)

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

### 6.2 Inheritance (`Ast -> Ast`)

Declaration-only checks over the class hierarchy, before any symbol table
exists: parents exist and are user classes, the parent relation is acyclic,
no field is redeclared anywhere below its declaration, overrides keep their
exact signature, an inheriting class declares a constructor section, and
every `super(...)` and `super.m(...)` has a target. `Main` may not extend
anything.

### 6.3 Name resolution (`Ast -> Ast * Symtab.t`)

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

### 6.4 Type checking (`Ast * Symtab.t -> Typed_ast`)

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
- **`null` has its own type.** A bare `null` is `Ty.Null`, a type the parser
  never produces and no declaration can name. It sits below every class
  type: `compatible` accepts it wherever a class is expected, `=` compares
  it with any reference (another `null` included), a conditional joins it
  with a class to that class, and a cast or `instanceof` takes it as an
  operand. It is never a receiver. Declared slots are never `Ty.Null`, so both
  back ends still know the static type of every variable and field.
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

### 6.5 Entry point (`Typed_ast -> Typed_ast`)

`Main` must exist, must have a zero-argument constructor, and must declare
`int main()` with no formals. This runs last because it inspects typed
signatures and synthesized constructors.

## 7. Layout (`Typed_ast -> Typed_ast * Layout.t`)

The last pass before execution, in its own library `liveoak_ir` because it
belongs to neither the checker nor a particular consumer. It computes what an
instance of each class looks like and how a method is found from one, once,
for both the interpreter and the code generator.

### 7.1 What it holds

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

### 7.2 Why a pass and not a helper

It is a `Pass.t` like the others so that `-dump-after layout` prints it. The
dump is the one place the object model is stated in full, and tests assert
vtable slots and field order against it instead of grepping assembly. Also,
since virtually any kind of interesting backend would need some if not all of
the information presented therein, we chose to promote it to be a pass so
that any future backends running afterwards would be forced to at least
accept the above if not use it.

## 8. Interpreter

`Interpreter.run : Layout.t -> (int32, Runtime_error.t) result` executes a
checked program directly as a tree walk. Although `Layout.pass` produces
`Typed_ast.t * Layout.t`, the interpreter receives only the layout because it
already contains every typed method and constructor body, together with the
field, ancestry, and dispatch information needed to execute them.

The interpreter performs no parsing, name resolution, or type checking.
`eval_expr`, `exec_stmt`, and `exec_block` implement LO's dynamic semantics by
recursively walking the checked tree. The OCaml call stack, one frame per LO
method invocation, and the class information in `Layout` are sufficient to
execute the program.

A run asks `Layout.entry` for `Main`'s zero-argument constructor and `main`,
allocates the `Main` object, runs its constructor, and invokes `main`. The
`int32` returned by `main` becomes the successful result; a specified runtime
abort becomes `Error Runtime_error.t`.

### 8.1 Values, objects, and frames

`Value.t` is the interpreter's runtime representation:

```ocaml
type object_ = { class_name : string; fields : t array }

and t =
  | Int of int32
  | Bool of bool
  | String of string
  | Object of object_
  | Null
  | Input
  | Output of output
```

Primitive values use their direct OCaml representations. An object records its
runtime class and a mutable array of fields. Fields are stored in
`Layout.fields` order, so a resolved `Field.index` is also its position in the
array:

```ocaml
| Field f -> fr.this.fields.(f.index)
```

Inherited fields precede a class's own fields and therefore keep the same
index in every subclass. New objects initialize fields to the default for their
checked type: zero, false, the empty string, or null.

Each method or constructor invocation has one frame:

```ocaml
type frame = { this : Value.object_; slots : Value.t array }
```

The slot array contains formals followed by hoisted locals, using the indices
assigned during resolution. Calls initialize locals to their type defaults and
copy actual arguments into formal slots. A name-to-value environment would be
easier for an interpreter operating directly on source syntax, but it would
repeat name resolution on every access and differ from the numbered frame
organization used by the backend. Since LO has flat per-body scopes and no
closures, the array frame needs neither nested environments nor links to the
caller's environment.

Objects could instead be represented by integer references into an explicit
interpreter heap. That would make allocation, identity, and mutation explicit,
but would duplicate facilities already provided by OCaml. The chosen
representation uses OCaml records and arrays, OCaml physical equality for
object identity, and the OCaml collector for storage management. The
interpreter models LO's dynamic behavior, while the separately compiled
runtime models the ABI-level heap and collector.

### 8.2 Tree walking and control flow

The interpreter separates expressions from statements:

```ocaml
eval_expr : Layout.t -> frame -> Typed_ast.Expr.t -> Value.t
exec_stmt : Layout.t -> frame -> Typed_ast.Stmt.t -> flow
exec_block : Layout.t -> frame -> Typed_ast.Stmt.block -> flow

type flow = Normal | Return of Value.t | Break
```

`eval_expr` recursively computes values. Ordinary operations evaluate their
children left-to-right before applying the parent operation; `And`, `Or`, and
conditional expressions visit only the required branch. Actual arguments are
also evaluated explicitly from left to right.

Statements modify the current frame or object and return control-flow
information rather than values. `exec_block` executes statements in source
order while they return `Normal`; `Break` and `Return` stop the block and
propagate outward. A loop consumes `Break`, while a method invocation consumes
`Return value` and makes it the result of the call.

These recursive functions are the core of the tree-walking design: they inspect
the next typed-tree constructor and immediately perform its dynamic semantics.
Nested expressions, blocks, constructors, and method calls are represented by
ordinary recursive OCaml calls. Per-invocation frames hold program variables,
and `Layout` supplies the class hierarchy and effective method tables needed
when evaluation reaches an object operation.

### 8.3 Calls, constructors, and virtual dispatch

A call evaluates its receiver first, then its actual arguments, then checks for
a null receiver and selects the method body. Each call carries a statically
resolved `Method_ref.t` and is marked `Virtual` or `Direct`.

Every interpreted object retains its runtime class in `class_name`. Thus a
variable of static type `Animal` may contain:

```ocaml
Object { class_name = "Dog"; fields = ... }
```

For a virtual call such as `a.speak()`, the static target establishes the
method name and signature, but the receiver's runtime class selects the
implementation:

```ocaml
Layout.method_body rt
  (Layout.dispatch rt
     ~runtime_class:obj.class_name
     ~name:call.target.name)
```

Layout constructs each class's vtable from its parent's table. An override
replaces the inherited method in the same position, while a new method is
appended. Therefore `Dog`'s effective vtable contains `Dog.speak` where
`Animal`'s contains `Animal.speak`. `Layout.dispatch` searches `Dog`'s table
for `speak`, and the interpreter executes the resulting `Dog.speak` body with
the original `Dog` object as `this`.

The interpreter's `Layout.dispatch` performs an O(n) search by method name.
It could instead walk the parent chain at every call, starting at the runtime
class and stopping at the nearest declaration. That avoids constructing an
effective table but repeats inheritance lookup during execution. It could also
retrieve the method's stable vtable slot and index the runtime class's table
directly, as the WebAssembly backend does. The current design favors a simple
name lookup while still sharing the authoritative vtable construction with the
backend, so both consumers agree about inheritance and overrides.

A `super.m(...)` call is marked `Direct` and uses its resolved parent target
without consulting the runtime class, preventing it from dispatching back to
the current override.

Object construction evaluates actuals, allocates one default-initialized
object, and runs its constructor. A `this(...)` or `super(...)` delegation
invokes another constructor with the same object as `this`, so the whole
constructor chain initializes one object.

### 8.4 Primitive operations, intrinsics, and errors

Integers are represented as `int32`, giving the required wrap-around behavior.
Division and remainder use LO's specified rules for division by zero and the
minimum-integer overflow case, so these operations do not generate OCaml
arithmetic exceptions.

Casts, `instanceof`, allocation, strings, and I/O are implemented directly in
OCaml rather than by calling `lo_cast_check`, `lo_alloc`, or the other compiled
runtime entry points. Those functions operate on the compiled runtime's
pointers and class descriptors, whereas the interpreter operates on `Value.t`
and `Layout.t`. Executing through the compiled runtime ABI would reduce some
duplicated implementations, but it would couple the interpreter to the ABI's
memory representation, allocation protocol, and collector. Keeping the two
representations separate makes the interpreter an independent executable model
against which compiled behavior can be compared.

LO programs access I/O through the pre-bound names `in`, `out`, and `err`.
Statically, `in` has class `Input`, while `out` and `err` have class `Output`,
so calls such as `in.read_int()` and `out.print_int(x)` go through the same
name resolution and type checking as ordinary method calls. There is no LO
source body for these methods, however: reading and printing must eventually
be implemented by the host. The typed tree therefore distinguishes source
methods from built-in methods:

```ocaml
type body = Source of Stmt.block | Intrinsic of intrinsic

type intrinsic =
  | Read_int | Read_bool | Read_string | Eof
  | Print_int | Print_bool | Print_string | Println
```

For example, the typed declaration of `Input.read_int` has body
`Intrinsic Read_int`. A call to `in.read_int()` is still resolved normally to
that method. Once `call_method` retrieves the body, it distinguishes the two
cases:

```ocaml
match meth.body with
| Intrinsic operation -> call_intrinsic receiver operation actuals
| Source body ->
    (* Create the method frame, then execute its statement block. *)
    ... exec_block rt fr body
```

`call_intrinsic` then performs the selected operation with OCaml's standard
input and output channels. `Output Stdout` and `Output Stderr` let the same
`Output` methods distinguish `out` from `err`.

An alternative would be to give built-in methods no body marker and recognize
them inside every call with a string test such as:

```ocaml
owner = "Input" && name = "read_int"
```

The intrinsic variant records that decision once when constructing the typed
tree. The interpreter can then pattern-match on `Read_int` rather than
repeatedly treating particular class and method names as special cases.

Input uses a module-level `char option ref` as one byte of lookahead. `eof()`
can peek at that byte without consuming it, while token and line reads consume
it when appropriate. `Interpreter.run` resets this lookahead before each run,
and output writes directly to `Out_channel.stdout` or `Out_channel.stderr`.

An alternative would be to pass an explicit I/O record to the interpreter,
for example `run ~io layout`, where `io` supplies an input function and two
output functions. Each run could then have its own input, output, and
lookahead state. This would make tests easier to isolate and would allow two
interpreter runs to coexist without sharing input state. The current direct
use of process channels is smaller and matches the command-line driver, but
ties execution to the process's global standard streams.

Expected LO failures use:

```ocaml
type Runtime_error.t = { message : string; exit_code : int }
exception Runtime_abort of Runtime_error.t
```

These runtime aborts and interpreter invariant failures represent different
kinds of failure.

`Runtime_abort` represents a failure caused by the executing LO program or its
input. The program passed static checking, but a dynamic operation failed: it
called a method through null, attempted an invalid downcast, repeated a string
a negative number of times, read a malformed token, or ran out of memory.
These are specified LO behaviors, so each has a stable diagnostic and exit
code. Nested evaluation raises `Runtime_abort` to stop the current tree walk,
and `Interpreter.run` converts it into `Error Runtime_error.t` for the
command-line driver to report.

An interpreter invariant failure instead means the interpreter received a
checked tree that violates an assumption established by an earlier compiler
pass, or that the interpreter mishandled a valid tree. Examples include an
`Int` operation receiving a non-`Int` value, a method receiving the wrong
number of arguments, a non-void method falling through without returning, or
a `Break` escaping a method. A correct AST generator, checker, and interpreter
should make these cases unreachable. They are reported with `invariantf` as
compiler/interpreter implementation errors rather than as errors in the
executing LO program.

### 8.5 Verification

`test/interpret.t` exercises objects, mutation, constructor delegation,
recursion, control flow, left-to-right actual evaluation, short-circuiting,
reference identity, virtual overrides, direct super calls, casts,
`instanceof`, input semantics, and specified runtime aborts.

The conformance runner executes the larger valid-program corpus through both
`interpret` and `compile` modes and compares observable output and exit
behavior. Since the interpreter and backend share `Typed_ast` and `Layout` but
implement values, allocation, primitive operations, and runtime services
independently, agreement between them tests both the language semantics and the
backend/runtime boundary.

## 9. WebAssembly back end

`Emit.program : Typed_ast.t * Layout.t -> Wasm.Assembly.t` lowers the checked
program to one relocatable object, printed as LLVM's wasm32 assembly. The CLI
hands that text to `clang --target=wasm32-unknown-unknown -c`; the grading
contract links the object against the course runtime with `wasm-ld`. The
compiler's responsibility ends at the assembly text. `lib/backend/README.md`
is the reference for the instructions emitted; this section is about the
shape of the code and the decisions behind it.

### 9.1 Modules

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
beyond writing instruction lines. `Layout` (§7) supplies field order, vtable
slots and the dispatch targets; the backend adds only the byte-level facts
the interpreter has no use for (offsets, sizes, symbols).

`Emit` is structured as the typed tree is: `expr`, `call`, `stage`, then
`stmt`/`block`/`stmts`, then `method_`, `constructor`, `class_`, `program`.
Reading it top to bottom follows the nonterminals in order, and each emitter
produces the part of `Wasm` its level corresponds to — instruction lines for
expressions and statements, a `Func.t` for a method or constructor, a
function list and a data list for a class, and the `Assembly.t` for the
program.

### 9.2 What is known before emission

The work divides by a rule: a *pre-scan* over declarations answers "what
exists and where"; the *emission pass* over bodies answers "what code". An
emitter never looks outside the function it is in except through a table a
pre-scan built.

| Pre-scan | Over | Produces | Read by |
| --- | --- | --- | --- |
| `Symtab` (§6.3) | class and member declarations | member signatures; one slot space per body | the checker, which bakes it into `Typed_ast` |
| `Layout` (§7) | the class hierarchy | effective fields in index order, vtables by slot, `dispatch`, the entry point | interpreter and `Emit` alike |
| `Frame.of_method` | one method's signature, formals and locals | the function's places and its prologue/epilogue | the emitters of that body |
| `Literals` | every body, once | one data object per string the object can name | nobody: literal symbols are a function of the bytes, so emission needs the objects to exist, not to look them up |

The emission pass is then a single walk of each body in typed-tree order,
`env -> node -> Body.t * env`. The one thing deliberately *not* pre-scanned
is how many temporaries a body needs: they are claimed during emission and
threaded through `env` (§9.5). A counting prepass existed and was removed —
it restated the emitters' claiming policy in a second place, which drifted
whenever an emitter changed.

### 9.3 Modelling the assembly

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

_Modeling the instruction set._ The first version had a `Wasm.Instr.t`
variant, one constructor per mnemonic (`Local_get of int | Load of int |
Call of string | If of ... | ...`), and a printer. It was a second, noisier
spelling of the assembly — readers translated `Load 28` back to `i32.load
28` to check the emitter against the reference — and the type guaranteed
nothing clang does not already check. With no passes to run over
instructions, the tree had no consumer but the printer. What stays typed is
what the emitters compose — declarations, functions, data — where a symbol,
a signature or a size can go wrong silently.

_WAT._ WAT has no relocations: a descriptor cannot hold the address of its
vtable, nor a vtable a function's table index, without the compiler laying
out memory itself — memory the separately linked runtime also owns. The
LLVM dialect gives `.int32 sym` and lets `wasm-ld` place both.

### 9.4 Objects and dispatch

Everything is an `i32`: an integer, a boolean (0/1), or a linear-memory
offset (`null` is 0). The runtime ABI fixes the object model — the 12-byte
header, the 32-byte descriptor (name, parent, instance size, pointer-field
offsets, vtable), `lo_alloc`'s zero-fill, the String layout, the
shadow-frame shape, and that every `lo_*` call is a safepoint. It leaves
open how fields are numbered, how vtables are filled, and where static
objects live; those are the backend's decisions:

- **Fields** are numbered in declaration order continuing from the parent's
  (`Layout.fields`), so a field has the same offset, `12 + 4i`, in every
  class that has it and a field access needs only the static type.
  `Output`'s stream selector is a hidden field after the declared ones.
- **Vtables extend the parent's.** An inherited method keeps its slot, an
  override replaces the entry, a new method appends (§7.1). A virtual call
  loads the receiver's descriptor, its vtable, and the slot `Layout.slot`
  gives the method at its *static* type, then `call_indirect`s with the
  signature from the `Method_ref`. A `super.m(...)` call (`dispatch =
  Direct`) is a plain `call` of the resolved symbol. `new` calls `lo_alloc`
  with the descriptor, then the constructor's symbol directly.
- **Vtable entries are relocations.** Each is `.int32 symbol`, which
  `wasm-ld` resolves to a function-table index; the descriptor's pointers to
  its name, offsets and vtable are relocations the same way. This is why the
  output is LLVM assembly and not WAT (§9.3).
- **Static objects.** Descriptors, vtables, names and pointer-offset arrays
  are `.rodata`. `in`, `out` and `err` are static `.data` instances — a
  header pointing at the preamble class's descriptor, and for `Output` the
  stream field — following the ABI's own `LO_EMPTY_STRING` precedent of
  instances outside the heap. The preamble methods are `Intrinsic` bodies
  (§6.4) that branch on the stream field: stdout through the runtime's
  `lo_print_*`, stderr through the host's `host_write_stderr` import.

Every symbol the object defines is a function of the name it stands for, so
any module can name a descriptor or a method's implementation without a
table:

| Thing | Symbol | Section |
| --- | --- | --- |
| Method `m` implemented by class `O` | `lo.user.O.m` | `.text` |
| Constructor of `O` with `n` formals | `lo.ctor.O.n` | `.text` |
| Class descriptor of `C` | `lo.class.C` | `.rodata` |
| Vtable of `C` | `lo.vtable.C` | `.rodata` |
| Pointer-field offsets of `C` | `lo.ptrs.C` | `.rodata` |
| Name of `C`, NUL-terminated | `lo.name.C` | `.rodata` |
| String literal with bytes `b` | `.L.str.` + hex of `b` | `.rodata` |
| `in`, `out`, `err` | `lo.preamble.in`, `.out`, `.err` | `.data` |
| Entry, and the helpers the skeleton defines | `lo_entry`, `lo.start`, `lo.idiv`, `lo.imod`, `lo.stderr.int` | `.text` |

### 9.5 Frames and the collector

The runtime's collector moves objects, and it can only find and update
pointers it can see: not wasm locals, not the operand stack, only the
*shadow stack* — a frame per active function, in linear memory, that the
function registers with `lo_push_frame` and releases with `lo_pop_frame`.
`Frame` decides where every value of a function lives so that this holds:

> A pointer lives in a root of the frame. A scalar lives in a wasm local.
> Nothing lives on the operand stack across a call.

The ABI's wording — update the roots for each *live* pointer at each
safepoint — allows pointers to live in wasm locals and be spilled around
calls. We chose the stronger rule instead: no liveness analysis, no spill
code at call sites, and the compiled frame is indexed exactly as the
interpreter's. The cost is one load per pointer read, which LO programs do
not notice.

Take

```
int f(A other, int k) { String s; s = "a"; return other.g(k, s); }
```

`Frame.of_method` lays it out as:

```
wasm locals   0 this   1 other   2 k    3 (s)   4 fp   5 result   6 tmp k
frame roots   0 this   1 other   2 (k)  3 s     4 tmp other      5 tmp s

fp+0   parent      written by lo_push_frame
fp+4   num_roots   6
fp+8   root 0      this        <- local 0
fp+12  root 1      other       <- local 1
fp+16  root 2      (k)         0, unused
fp+20  root 3      s           LO_EMPTY_STRING
fp+24  root 4      temporary   0
fp+28  root 5      temporary   0
```

A variable's index is `this + slot`, with `slot` from the typed tree
(§6.3), in *both* numberings; a pointer uses the root, a scalar the local,
and the other stays unused. It is the same index the interpreter's frame
uses. `Frame.place` maps a variable to its place; `Frame.read` and
`Frame.write` map a place to the lines that access it (`local.get 4;
i32.load 20` for `s`, `local.get 2` for `k`), so `Emit` never spells an
offset.

Temporaries follow the variables and are *claimed* as the body is emitted.
`Emit` carries the count in its `env` and threads it through every emitter
(`env -> ... -> Body.t * env`), so `Frame` itself has no state; the final
count sizes the frame. Emitting `other.g(k, s)` claims three:

1. `call` claims a root for the receiver (root 4) and writes `other` to it.
2. `stage` claims one temporary per actual — a local for `k` (local 6), a
   root for `s` (root 5) — and writes each as it is evaluated.
3. Only then are they pushed: root 4, local 6, root 5; the vtable slot is
   loaded through root 4 and `call_indirect` runs.

Nothing waits on the operand stack while a later operand calls into the
runtime; if the collector moves an object, the roots are rewritten and the
pushes read the new address.

`Frame.define` then wraps the body in the function:

```
global.get __stack_pointer; i32.const 32; i32.sub; local.tee 4; global.set __stack_pointer
store num_roots and every root as above
local.get 4; call lo_push_frame
block
  ...body...             a return writes local 5 and `br`s here
  unreachable
end_block
call lo_pop_frame; restore __stack_pointer
local.get 5
```

Every root is initialized before `lo_push_frame`, since the collector reads
all of them. Every `return` writes the result local and branches to the
block, so the epilogue exists once. (A `br` never carries a value: LLVM 14,
the grading image's assembler, rejects it.)

### 9.6 Skeleton and literals

`Skeleton` is a constant `Assembly.t`, the part of every object that does
not depend on the program, in the order an object is built: declarations,
functions, data. `Emit.program` prefixes it to the classes' parts and
appends the `Literals` data.

| Section | Symbol | Contents | Why it is there |
| --- | --- | --- | --- |
| Declarations | `lo_*` | `.functype` of every runtime entry point | The object calls into the runtime |
| | `host_write_stderr` | Import from the host | `err` bypasses the runtime, which prints only to stdout |
| | `__stack_pointer` | The linker's global | The shadow stack is carved from the linker's stack |
| Functions | `lo_entry` | `call lo_runtime_init; call lo.start` | The exported entry. No frame: the runtime must be initialized before any frame is pushed |
| | `lo.start` | `new Main()`, `main()`, return | Built through `Frame` like a user function; its one root holds `Main` across its constructor |
| | `lo.idiv`, `lo.imod` | LO's `/` and `%` | wasm traps on a zero divisor and `INT_MIN / -1`; LO defines results (§8.4) |
| | `lo.stderr.int` | Formats an integer to the host's stderr | The runtime has no integer printer for stderr |
| Data | `lo.preamble.in`, `.out`, `.err` | A header naming `Input` or `Output`, and for `Output` the stream field | The preamble's objects are static, never allocated |
| | `lo.scratch` | 12 zero bytes | Scratch space for `lo.stderr.int` |
| | `.L.str.<hex>` (from `Literals`) | One `.rodata` object per distinct string: the non-empty string literals, the method names `lo_abort_null_receiver` prints, and `true`, `false`, `\n` for `err` | The symbol is a function of the bytes, so an emitter names a literal without a table and `Literals` cannot disagree with it |

The empty string is the runtime's `LO_EMPTY_STRING`, never allocated.

### 9.7 Assembling and linking

`liveoakc asm` prints the assembly; `liveoakc compile -o FILE` writes it to a
temporary file and runs `clang --target=wasm32-unknown-unknown -c`. The link
line — `wasm-ld --no-entry --export=lo_entry --allow-undefined` against the
runtime archive — belongs to the contract script and the conformance
runner's constants, not the compiler, since the runtime's location is the
harness's to know.

Two properties of the toolchain shape what the backend tests. LLVM 14 in the
grading image is why branches never carry values (§9.5). `wasm-ld`'s default
64 KiB stack is placed after static data, so a program recursing a few
thousand frames deep overflows the shadow stack into the runtime's own
data and aborts as if out of memory, rather than trapping; raising the stack
(`-z stack-size`) is a link-line decision and is left to the harness.

## 10. What we would design differently

**Errors as values, with `let%bind`.** Every diagnostic is an exception:
`Diag.errorf` raises `Diag.Error` at some seventy sites, and `Diag.protect`
catches it once at the top of the pipeline. Nothing in a pass's type says
it can fail, and nothing stops a caller from forgetting that it might. The
alternative is to make each pass and checker function return
`('a, Diag.t) result` and compose with `let%bind` (`ppx_let`), so that
checking an expression reads as

```ocaml
let%bind l = check_expr ctx l in
let%bind r = check_expr ctx r in
let%bind op, ty = resolve_binary ~loc op l.ty r.ty in
return { desc = Binary (op, l, r); ty; loc }
```

with the failure in the type, the early exit explicit, and `protect`
gone. The error itself would then be worth typing too — a constructor per
code with a payload, `Unknown_variable of { name; loc }` rather than a
formatted string — so tests match on data, and the backend's invariant
violations (`invalid_arg` in `Emit`, `"internal error"` under
`E_TYPE_CHECK_OTHER`) stop sharing a channel with the user's mistakes.

**Fewer imperative idioms.** The code is pure where it was designed to be
and imperative where it was convenient: `Lexer.t` is a mutable cursor;
`wellformed` and `resolve` detect duplicates and delegation cycles with
`Hashtbl`s; the interpreter's frames are arrays written in place and its
input lookahead is a global `ref`; the first `Frame` had mutable fields and
a counter. Each of these is a fold over a `Map` or `Set`, or state threaded
through an environment as `Emit` now does with `claimed` (§9.5), and the
threaded version is the one the compiler checks — two emitters run in the
wrong order cannot silently share a temporary. We would start from that
shape everywhere the state is small, which in this compiler is everywhere.

**Readability first.** The backend reached its current form by three
rewrites: a modeled instruction set became text (§9.3); a `codegen/`
directory of one module per construct, each with an interface, became one
`Emit` structured as the typed tree is (§9.1); a counting prepass was
removed (§9.2). Each rewrite made the code shorter and closer to the thing
it describes — assembly that reads as assembly, emitters in the order the
nonterminals come. The rules we would apply from the start, to the front
end as well: one emitter or checker per nonterminal in the tree's order; an
interface per module that says what it is for, not how; write
`Typed_ast.Expr.t` in full rather than behind an alias; no file past a few
hundred lines; and no abstraction until a second use of it exists.
