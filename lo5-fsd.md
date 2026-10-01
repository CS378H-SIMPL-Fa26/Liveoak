## 1. Feature overview

A method with return type `gen T` is a *generator*: its body produces a lazy
sequence of `T` values with `yield`, suspending after each and resuming on
demand. With return type `gen (S) T` it is a *coroutine*: each
`x = yield e;` also receives an `S` from the consumer's `send`. LO-4 can only
express this with a hand-written class that stores its loop position in
fields; a generator is written as the loop itself. Example:
`gen int range(int lo, int hi)` is a `while` loop containing `yield i;`, and
the caller drains it with `x = g.next(); while ((! g.done())) { … x = g.next(); }`.

## 2. Reference design

We follow C# iterators for declaration and compilation (the return type
marks the generator; the body becomes a synthesized state-machine class) and
Python generators for the protocol (`next()` sends a default; sending to an
unstarted generator is an error), giving an asymmetric, stackless coroutine
(a *semi-coroutine*). Divergences: `gen T` is a built-in type constructor,
since LO has no generics; `done()` replaces `StopIteration`, since LO has no
exceptions; a value is received only by the statement `x = yield e;`, never
inside an expression, so no temporary is live across a suspension; there is no
`yield break`, since LO has no `return;` form. Stackless beats stackful for
us: the GC finds roots by walking one shadow-stack chain from `current_frame`
(ABI §3.3), so a stackful coroutine's suspended frames would be invisible to
it without per-coroutine chains and assembly context switches in the runtime.
A stackless generator is an ordinary heap object whose locals the GC traces
via `pointer_offsets`, so the runtime is unchanged, and the design stays
portable to WASM, which cannot switch stacks. *Groups 3/5:* a
generator is a closure over one method's whole frame, without first-class
functions; async/await uses our exact transformation but adds a scheduler and
futures, where our consumer resumes synchronously.

## 3. Grammar extensions

| Id | Production | Comments |
|----|------------|----------|
| P17 (modified) | $\langle$*Stmt*$\rangle$ → $\langle$*Var*$\rangle$ `=` (`yield`)? $\langle$*Expr*$\rangle$ `;` | Receive a sent value. |
| P54 (added) | $\langle$*Stmt*$\rangle$ → `yield` $\langle$*Expr*$\rangle$ `;` | Suspend with a value. |
| P55 (added) | $\langle$*Type*$\rangle$ → `gen` ( `(` $\langle$*Type*$\rangle$ `)` )? $\langle$*Type*$\rangle$ | Generator/coroutine type. |

## 4. Static semantics

`gen T` and `gen (S) T` are well-formed iff `T` and `S` are well-formed and not
`void` (so `gen gen int` is legal). `gen T` is output-only; `gen (S) T` also
receives `S`s. Both are reference types: `null` $\le$ both and is their
default. Write `gen [(S)] T` for either, $\Gamma; R \vdash s$ for "statement
$s$ checks in a method with declared return type $R$", and $\le$ for LO-4
assignment compatibility. On any `g : gen [(S)] T`, `g.next() : T` and
`g.done() : bool`; further:

$$\frac{R = \texttt{gen}\,[(S)]\ T \quad \Gamma \vdash e : T' \quad T' \le T}{\Gamma; R \vdash \texttt{yield}\ e\texttt{;}}\ (\text{Yield})
\qquad
\frac{R = \texttt{gen}\,(S)\ T \quad \Gamma \vdash e : T' \quad T' \le T \quad \Gamma \vdash x : U \quad S \le U}{\Gamma; R \vdash x\ \texttt{=}\ \texttt{yield}\ e\texttt{;}}\ (\text{Recv})$$

$$\frac{\Gamma \vdash g : \texttt{gen}\,[(S)]\ T}{\Gamma \vdash g\texttt{.next()} : T}\ (\text{Next})
\qquad
\frac{\Gamma \vdash g : \texttt{gen}\,[(S)]\ T}{\Gamma \vdash g\texttt{.done()} : \texttt{bool}}\ (\text{Done})
\qquad
\frac{\Gamma \vdash g : \texttt{gen}\,(S)\ T \quad \Gamma \vdash a : S' \quad S' \le S}{\Gamma \vdash g\texttt{.send(}a\texttt{)} : T}\ (\text{Send})$$

$$\frac{T \le T'}{\texttt{gen}\ T \le \texttt{gen}\ T'}\ (\text{Gen-Var-Out})
\qquad
\frac{T \le T' \quad S' \le S}{\texttt{gen}\,(S)\ T \le \texttt{gen}\,(S')\ T'}\ (\text{Gen-Var-In})$$

**Covariant output, contravariant input.** Sound because `T`s only flow out
and `S`s only flow in: a `gen (Animal) Dog` used as a `gen (Dog) Animal`
yields only `Animal`s and accepts any `Dog`. In Gen-Var both sides have an
input or neither does. Every `gen` value has one representation, so variance
costs no runtime conversion. Joins: outputs join and inputs meet (the
lower of two related types), recursively; a plain `gen T` joins only with a
plain `gen T'`; otherwise `E_CONDITIONAL_TYPE_MISMATCH`. `=` is reference
equality, legal when one side is $\le$ the other, as for LO-4 classes.
Overrides stay invariant: an override repeats the exact type
(`E_OVERRIDE_SIGNATURE_MISMATCH`).

`E_RETURN_MISSING` exempts `gen` bodies; `E_RECEIVER_NOT_CLASS_TYPE` admits
`gen` receivers; a failed $S \le U$ in Recv or $S' \le S$ in Send is
`E_ASSIGN_TYPE_MISMATCH` or `E_ACTUAL_TYPE_MISMATCH`. Casts and `instanceof` do not admit `gen`: `((gen A) e)`
parses (P29 takes a `Type`) but is `E_CAST_TARGET_NOT_CLASS`, and a `gen`
operand is `E_CAST_SOURCE_NOT_CLASS` or `E_INSTANCEOF_SOURCE_NOT_CLASS`.
Scoping is unchanged. `next`/`done`, and
`send` on a `gen (S) T`, resolve type-directed on a `gen` receiver; any other
name is `E_UNKNOWN_METHOD`.

| Condition | Code |
|-----------|------|
| `gen void` or `gen (void) T` | `E_GEN_OF_VOID` (new) |
| `yield` outside a `gen` method (incl. constructors) | `E_YIELD_OUTSIDE_GENERATOR` (new) |
| `yield e;` with `e`'s type not $\le$ `T` | `E_YIELD_TYPE_MISMATCH` (new) |
| `x = yield e;` in a plain `gen T` method | `E_RECEIVE_WITHOUT_INPUT` (new) |
| `return e;` in a `gen` body | `E_RETURN_IN_GENERATOR` (new) |
| generator call, `g.next()` or `g.send(a)` as a statement | `E_NONVOID_CALL_AS_STATEMENT` |

## 5. Dynamic semantics

A generator is a *frame* and a *state*. The frame holds `this`, the formals
and the locals. The state is Fresh, Suspended(*k*), Running or Done, where
*k* is the `yield` it stopped at. On a null `g`, `next`, `send` and `done`
abort with 102.

- **`o.m(`$a_1,\dots,a_n$`)`, where `m : gen [(S)] T`.** Evaluates `o`, then the
  actuals, left to right (null `o`: abort 102), and allocates the generator:
  `this = o`, formals bound, locals at defaults, Fresh. No body statement runs.
- **`g.send(v)`.** Fresh: abort 105 (nothing to receive); Done: 103
  (exhausted); Running: 104 (re-entry). Suspended(*k*): set Running; if
  yield *k* is `x = yield e;`, assign `v` to `x`; run the body from after
  yield *k*. At the next `yield e;` or `x = yield e;`, set Suspended(that
  yield) and return `e`'s value; if the body completes, set Done and return
  `T`'s default.
- **`g.next()`.** As `send` with `S`'s default (nothing, for a plain `gen T`),
  except that Fresh runs the body from its start instead of aborting.
- **`g.done()`.** `true` iff Done. Runs nothing.

Side effects occur only inside `next` and `send`, up to and including the
evaluation of the returned `yield` operand. Given
`gen int one() { out.print_string("a"); yield 1; out.print_string("b"); }`,
the code `x = g.next(); while ((! g.done())) { out.print_string("x"); out.print_int(x); x = g.next(); }`
prints `ax1b`: the `b` is printed by the second `next`, which returns 0 and
sets Done.

**Other effects.** Field reads in the body see values at resume time;
formals and locals are private to each generator. Each generator call does
exactly one `lo_alloc`; resuming allocates nothing beyond the body's own
`new`s. A live generator keeps `this` and its pointer locals reachable; on
Done it clears them. `yield` may sit inside `while` and `if`; resumption
re-enters the loop mid-iteration. `break` is unchanged; `return` is illegal
(§4), so a body finishes only by running off its end.

## 6. Implementation impact, per component

| Component | Scale | Change |
|----------------|--------|------------------------------------------|
| Lexer | minor | `gen`, `yield` at LO-5 |
| Parser | minor | P17, P54, P55 |
| Type checker | minor | `Ty.Gen`, §4 rules/codes |
| WASM codegen | none | native-only; see below |
| Native: IR lowering | **substantial** | `Suspend` terminator, LOIR→LOIR pass; see below |
| Native: isel, liveness, linear scan, frames | none | the pass emits ordinary functions |
| Shared runtime | minor | abort helpers for exits 103–105 (ABI §3.8); GC unchanged |
| DWARF, debugger | none | not promised |

**Native (IR only).** Lowering emits `yield e;` and `x = yield e;` as a new LOIR
terminator `Suspend {value; target?; resume}`. A new
LOIR→LOIR pass rewrites each generator `C.m` into: (1) a frame class
`lo.gen.C.m` with fields `state`, `this`, formals and locals; (2) a
`resume(input)` function dispatching on `state` to the entry or to the block
after each `Suspend`, which first assigns `input` to that `Suspend`'s target,
with every `Var` access rewritten to a `Field` access and every pointer store
through `Gc_write_barrier`; (3) `next` and `send`, the class's two vtable
slots, which check `state` and call `resume` (`next` with `S`'s default),
while `done` is a load of `state` at an offset shared by all frame classes;
(4) a new `C.m` body that allocates the frame. `yield` is a statement and a
received value goes straight into a variable, so no temporary is live across
a suspension, and everything downstream (instruction selection, liveness,
linear scan, shadow-stack frames) sees ordinary returning functions and is
unchanged.

**WASM: out of scope.** `Emit` works from the typed AST, and structured control
flow cannot re-enter a `loop`, so `resume` would need a second, LOIR→WASM
emitter: the riskiest work in the plan, and irrelevant to the feature's
semantics. The WASM target rejects programs that use `gen` with a compile
error.

## 7. Test plan

1. `range(0, 5)` drained by `next`/`done`; `main` returns the sum → exit 10.
2. The §5 program → `ax1b`.
3. Infinite Fibonacci whose body first prints `start`; `main` prints `made`,
   takes 10 → `made start 0 1 1 2 3 5 8 13 21 34`.
4. Symmetric transfer: `ping` and `pong`, each wrapped in a `Task ( gen Task g; )`
   and yielding the other's `Task`, run by
   `while ((! (t = null))) { t = t.step(); }` → `ping pong ping pong`.
5. A `gen String` that keeps a class-typed local and grows `s = (s + "a")`
   across 10,000 yields, on a heap small enough that every allocation
   collects; `main` compares the last value with `("a" * 10000)` → exit 1.
6. Running total `gen (int) int acc()`, whose loop is
   `x = yield total; total = (total + x);`: `next()`, `send(5)`, `send(3)`
   return `0`, `5`, `8`; `main` returns the last → exit 8.
7. Variance: two `Dog`s drained through a `gen Animal`, then
   `(false ? dogs() : cats())`, calling `speak()` → `woof woof meow meow`; a
   `gen (Animal) int` used as a `gen (Dog) int` sums sent `Dog`s' `legs()` → exit 8.
8. `B` overrides `A`'s `gen int items()` (`1 2` vs. `3 4`), drained through an
   `A` variable → `3 4`; a `gen gen int` yielding `range(0, 2)` and
   `range(5, 7)` → `0 1 5 6`; recursive `countdown(3)` (yield `n`, then drain
   `countdown(n - 1)`) → `3 2 1`.
9. **Compile errors:** `yield` in an `int` method → `E_YIELD_OUTSIDE_GENERATOR`;
   `yield "s";` in a `gen int` → `E_YIELD_TYPE_MISMATCH`; `x = yield 1;` in a
   `gen int` → `E_RECEIVE_WITHOUT_INPUT`; `gen Animal` to `gen Dog` →
   `E_ASSIGN_TYPE_MISMATCH`.
10. **Runtime aborts:** `next()` after Done → exit 103; a generator whose body
    calls its own `next()` through a field → exit 104; `send(1)` before the
    first `next()` → exit 105.

## 8. Scope-cut plan

**Minimum:** `gen int`, `gen bool`; `yield` anywhere in a body;
`next`/`done`; aborts 103 and 104; tests 1--3 and 5 (5 reduced), 9 and 10 without
their `send` and class-typed cases. Cuts, in order:

1. **`send` and `gen (S) T`.** P17 stays unmodified; test 6, test 7's input
   half, test 9's receive case and exit 105 drop.
2. **Class-typed and nested `gen`.** `T` is `int`, `bool` or `String`; tests 4
   and 7, test 8's `gen gen int` case and test 9's last case drop.
3. **`gen String`.** Pointer locals remain, so test 5 survives with the
   growing string held in a local instead of yielded.

## 9. Team member roles

Abhi: Type Checking + logic for IR lowering

## 10. Risk register

1. **P2 back end or LOIR lands late.** The pass is LOIR→LOIR with its own
   `-dump-after` stage and cram tests, testable before instruction selection
   exists; the interpreter using OCaml effect handlers is the output oracle.
2. **A GC root is lost across a suspension.** Frames are ordinary objects with
   `pointer_offsets`; the pass asserts no temporary is live across a
   `Suspend`; test 5 collects on every allocation.
