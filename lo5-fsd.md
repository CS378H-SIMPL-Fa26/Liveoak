## 1. Feature overview

A method with return type `gen T` is a *generator*: its body produces a lazy
sequence of `T` values with `yield`, suspending after each and resuming on
demand. LO-4 can only express this with a hand-written class that stores its
loop position in fields; a generator is written as the loop itself. Example:
`gen int range(int lo, int hi)` is a `while` loop containing `yield i;`, and
the caller drains it with `while (g.hasNext()) { … g.next() … }`, even when
the sequence is infinite.

## 2. Reference design

We follow **C# iterators**: the declared return type marks the generator,
`yield` is legal only in its body, and the compiler rewrites the body into a
synthesized state-machine class (stackless, as in C#, Python, C++20, Rust).
From Python we take laziness: calling a generator runs none of its body.
Divergences, each forced by LO: `gen T` is a built-in type
constructor, since LO has no generics; the consumer interface is Java's
`hasNext()`/`next()`, since LO has no properties; there is no `yield break`,
since LO has no `return;` form; there is no `send()` or disposal. We reject
stackful coroutines: WASM cannot switch stacks, and every suspended stack is a
GC root set. *Groups 3/5:* a generator is a closure over one method's whole
frame, without first-class functions; async/await uses our exact
transformation but adds a scheduler and futures, where our consumer resumes
synchronously.

## 3. Grammar extensions

| Id | Production | Comments |
|----|------------|----------|
| **P54** (added) | $\langle$*Stmt*$\rangle$ → `yield` $\langle$*Expr*$\rangle$ `;` | Suspend with a value. |
| **P55** (added) | $\langle$*Type*$\rangle$ → `gen` $\langle$*Type*$\rangle$ | Generator type. |

No LO-4 production is modified or deleted. `gen` and `yield` are LO-5 keywords;
each new production starts with one, so the grammar stays LL(1). Consumers call
`hasNext`/`next` through the existing P19/P23. The cast P29 still takes a class
name, so `((gen A) e)` does not parse.

## 4. Static semantics

`gen T` is well-formed iff `T` is well-formed and not `void`. `T` may be `int`,
`bool`, `String`, a class, or another `gen` type. `gen T` is a reference type:
its default value is `null`. Write $\Gamma; R \vdash s$ for "statement $s$
checks in a method with declared return type $R$", and $\le$ for LO-4
assignment compatibility, extended as follows:

$$\frac{R = \texttt{gen}\ T \quad \Gamma \vdash e : T' \quad T' \le T}{\Gamma; R \vdash \texttt{yield}\ e\texttt{;}}\ (\textsc{Yield})
\qquad
\frac{\Gamma \vdash e : \texttt{gen}\ T}{\Gamma \vdash e\texttt{.hasNext()} : \texttt{bool} \qquad \Gamma \vdash e\texttt{.next()} : T}\ (\textsc{Use})$$

$$\frac{T \le U}{\texttt{gen}\ T \le \texttt{gen}\ U}\ (\textsc{Gen-Cov})
\qquad
\frac{}{\texttt{null} \le \texttt{gen}\ T}\ (\textsc{Gen-Null})$$

**`gen` is covariant.** Sound because `gen T` only outputs `T`s: no operation
takes a `T` as input, so a `gen Dog` used as a `gen Animal` yields only
`Animal`s. Every `gen` value has one representation, so covariance costs no
runtime conversion. Consequences:

- **Join:** $\texttt{gen}\ T \sqcup \texttt{gen}\ U = \texttt{gen}\ (T \sqcup U)$, recursively; no join is
  `E_CONDITIONAL_TYPE_MISMATCH`.
- **`=`:** reference equality; legal when one side is $\le$ the other, as for
  LO-4 class types.
- **Overrides:** still **invariant**; an override repeats the exact `gen T`
  (`E_OVERRIDE_SIGNATURE_MISMATCH`).

**Scoping.** Unchanged; bodies keep flat per-body scoping. `hasNext`/`next`
resolve type-directed on a `gen` receiver; any other name is
`E_UNKNOWN_METHOD`.

| Condition | Code |
|-----------|------|
| `gen void` | `E_GEN_OF_VOID` (new) |
| `yield` outside a `gen` method (incl. constructors) | `E_YIELD_OUTSIDE_GENERATOR` (new) |
| `yield e;` with `e`'s type not $\le$ `T` | `E_YIELD_TYPE_MISMATCH` (new) |
| `return e;` in a `gen` body | `E_RETURN_IN_GENERATOR` (new) |
| `gen`/`yield` as identifiers | `E_RESERVED_KEYWORD_AS_IDENTIFIER` |
| `gen int main()` | `E_MAIN_METHOD_SIGNATURE` |
| generator call or `g.next()` as a statement | `E_NONVOID_CALL_AS_STATEMENT` |

`E_RETURN_MISSING` exempts `gen` bodies; `E_RECEIVER_NOT_CLASS_TYPE` admits
`gen` receivers.

## 5. Dynamic semantics

A generator is (*frame*, *state*, *cached*). The *frame* holds `this`, the
formals and the locals. The *state* is Ready(*k*), Running or Done, where *k*
is a resume point. *cached* is empty or holds one value.

- **`o.m(`$a_1,\dots,a_n$`)`, where `m : gen T`.** Evaluates `o` and then the
  actuals, left to right; a null `o` aborts with 102. It allocates the
  generator: `this = o`, formals bound, locals at their defaults,
  Ready(start), *cached* empty. **No body statement runs.**
- **`g.hasNext()`.** Null `g`: abort 102. *cached* full: `true`. Done:
  `false`. Running: abort 104. Ready(*k*): set Running and run the body from
  *k*; at `yield e;` store `e`'s value in *cached*, set Ready(after this
  yield) and return `true`; if the body completes, set Done and return
  `false`. Repeated calls never advance past a cached value.
- **`g.next()`.** Null `g`: abort 102. If *cached* is empty, perform
  `hasNext()`; if it is still empty, abort 103. Otherwise empty *cached* and
  return its value.

Side effects occur inside `hasNext`, up to and
including the evaluation of the next `yield` operand. Given
`gen int one() { out.print_string("a"); yield 1; out.print_string("b"); }`,
the loop `while (g.hasNext()) { out.print_string("x"); out.print_int(g.next()); }`
prints `ax1b`: the `b` is printed by the second `hasNext`, which returns
`false`.

**Other effects.** Field reads in the body see values at resume time;
formals and locals are private to each generator. Each generator call does
exactly one `lo_alloc`; resuming allocates nothing. A live generator keeps
`this`, its pointer locals and its cached value reachable; on Done it clears
them. `yield` may sit inside `while` and `if`; resumption re-enters the loop
mid-iteration. `break` is unchanged and never crosses a suspension. An abort in
the body terminates the program as usual.

## 6. Implementation impact, per component

| Component | Scale | Change |
|-----------|-------|--------|
| Lexer | minor | `gen`, `yield` at LO-5 |
| Parser | minor | P54, P55 |
| Type checker | minor | `Ty.Gen`, §4 rules/codes |
| WASM codegen | **substantial** | committed; see below |
| Native codegen | **substantial** | see below |
| Shared runtime | minor | two abort helpers; GC, header, allocator unchanged |
| DWARF, debugger | none | not promised |

**Native.** Lowering emits `yield e;` as a new LOIR terminator
`Suspend {value; resume}`. A new LOIR→LOIR pass rewrites each generator `C.m`
into: (1) a frame class `lo.gen.C.m` with fields
*state*, *cached*, a has-cached flag, `this`, formals and locals; (2) a
`resume` function dispatching on *state* to the entry or to the block after
each `Suspend`, with every `Var` access rewritten to a `Field` access and
every pointer store through `Gc_write_barrier`; (3) `hasNext`/`next`, the
class's two vtable slots; (4) a new `C.m` body that allocates the frame.
`yield` is a statement, so no temporary is live across a suspension, and
everything downstream (instruction selection, liveness, linear scan,
shadow-stack frames) sees ordinary returning functions. Call sites use the
existing virtual-call path. Frame classes go into `Layout`, so descriptors and
`pointer_offsets` are emitted normally.

**WASM.** Structured control flow cannot re-enter a `loop`, so `Emit` cannot
produce `resume`. Generator functions alone are emitted from post-transform
LOIR as a `loop` around a `br_table` over the CFG blocks, each edge being "set
`$pc`; `br` to the loop". Everything else keeps `Emit`.

**Runtime.** Per ABI §3.8: `lo_abort_gen_exhausted` (exit **103**) and
`lo_abort_gen_running` (exit **104**), `unreachable` on WASM.

## 7. Test plan

1. `range(0, 5)` drained by `hasNext`/`next`; `main` returns the sum →
   exit 10.
2. The §5 program → `ax1b`.
3. Infinite Fibonacci whose body first prints `start`; `main` prints `made`,
   takes 10 → `made start 0 1 1 2 3 5 8 13 21 34`.
4. Two `range`s interleaved → values in lockstep (frames are independent).
5. `gen String` holding `String` and class-typed locals across 10,000
   yields, collecting via `extern "lo_gc_collect" void collect();` → correct
   output under the moving collector.
6. Covariance: `gen Dog` drained through a `gen Animal` variable;
   `(c ? dogs : cats)` typed `gen Animal`.
7. Overridden `gen int items()` via dynamic dispatch; `gen gen int`; recursive
   `countdown(n)` → expected sequences.
8. **Compile errors:** `yield` in an `int` method → `E_YIELD_OUTSIDE_GENERATOR`;
   `yield "s";` in a `gen int` → `E_YIELD_TYPE_MISMATCH`; `gen Animal` assigned
   to `gen Dog` → `E_ASSIGN_TYPE_MISMATCH`.
9. **Runtime abort:** `next()` on a drained generator → exit 103.
10. **Runtime abort:** a generator whose body calls its own `next()` through a
    field → exit 104.

## 8. Scope-cut plan

**Minimum:** native only; `gen int`, `gen bool`; `yield` anywhere in a body;
`hasNext`/`next`; both aborts; tests 1--5 (5 reduced), 8--10. Cuts, as follows:

1. **Class-typed and nested `gen`.** `T` must be `int`, `bool` or `String`;
   covariance becomes vacuous; tests 6--7 and test 8's last case drop.
2. **WASM.** Native-only, reason: the second emission path. Nothing else is
   lost; the pass and layout are shared.
3. **`gen String`.** *cached* is always scalar. Pointer locals remain, so test
   5 survives with class-typed locals.

## 9. Team member roles

TODO

## 10. Risk register

1. **P2 back end or LOIR lands late.** The pass is LOIR→LOIR with its own
   `-dump-after` stage and cram tests, testable before instruction selection
   exists; the interpreter using OCaml effect handlers is the output oracle.
2. **A GC root is lost across a suspension.** Frames are ordinary objects with
   `pointer_offsets`; the pass asserts no temporary is live across a
   `Suspend`; test 5 runs with a heap small enough that every allocation
   collects.
3. **The WASM emission path.** New code, but confined to generator
   functions, fed by the same LOIR, and scope cut 2.
