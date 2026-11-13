# LO-5 Feature Specification and Design: Coroutines and Generators

**CS 378H, Fall 2026 - Group 1**

Ravi Tej Guntuku, Arnav Jain, Emily Liang, Abhinav Peri, Oleg Pittman,
and Noah Schell.

**Revised:** November 13, 2026.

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

$$\frac{R = \texttt{gen}\,[(S)]\ T \quad \Gamma \vdash e : T' \quad T' \le T}{\Gamma; R \vdash \texttt{yield}\ e\texttt{;}}\ (\text{Yield})$$

$$\frac{R = \texttt{gen}\,(S)\ T \quad \Gamma \vdash e : T' \quad T' \le T \quad \Gamma \vdash x : U \quad S \le U}{\Gamma; R \vdash x\ \texttt{=}\ \texttt{yield}\ e\texttt{;}}\ (\text{Recv})$$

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
yields only `Animal`s and accepts any `Dog`. Every `gen` value has one
representation, so variance costs no runtime conversion. Joins: outputs join
and inputs meet (the lower of two related types), recursively; a plain `gen T` joins only with a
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

**Well-formed and ill-formed pair.** The following complete program is
well-formed: `yield` occurs in a generator method with output type `int`.

```text
class Main() {
  gen int values() { yield 1; }
  int main() { return 0; }
}
```

The corresponding ordinary method is ill-formed and must be rejected with
`E_YIELD_OUTSIDE_GENERATOR`, as in test 9. Its final return ensures that
missing-return checking is not the reason for rejection.

```text
class Main() {
  int values() { yield 1; return 0; }
  int main() { return 0; }
}
```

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

The generator body's side effects occur only inside `next` and `send`, up
to and including evaluation of the returned `yield` operand. Receiver and
argument expressions are evaluated eagerly when the generator is created;
their own side effects are not deferred. Given
`gen int one() { out.print_string("a"); yield 1; out.print_string("b"); }`,
the code `x = g.next(); while ((! g.done())) { out.print_string("x"); out.print_int(x); x = g.next(); }`
prints `ax1b`: the `b` is printed by the second `next`, which returns 0 and
sets Done.

**Other effects.** Field reads in the body see values at resume time;
formals and locals are private to each generator. Creation performs one
`lo_alloc` for the generator frame, in addition to allocations caused by
evaluating the receiver and arguments. Suspension and resumption themselves
allocate nothing; body expressions and calls may allocate normally. A live
generator keeps `this` and its saved pointer fields reachable; on Done it
clears them. `yield` may sit inside `while` and `if`; resumption
re-enters the loop mid-iteration. `break` is unchanged; `return` is illegal
(§4), so a body finishes only by running off its end.

### Formal execution rules

Let $H$ be the heap and let a generator reference $g$ identify a record
$H(g)=(\rho,q,K,x)$. The environment $\rho$ holds the original receiver,
parameters and locals; $q$ is the state; $K$ is the remaining computation;
and $x$ is the pending receive target, or $\bot$ for a plain `yield`.
The statically known output and input types are $T$ and $S$; for a plain
`gen T`, the input is the dummy value $\bullet$ and is never assigned.
Write $d(U)$ for LO's default of type $U$: 0, false, the empty string, or
null for class and generator references. Define $d(S)=\bullet$ when there
is no input type.

The transition $\langle H;C\rangle\longrightarrow\langle H';C'\rangle$
is one execution step. $\operatorname{run}(g,K)$ executes the generator
body under its saved environment; $\operatorname{result}(v)$ returns to
the caller. Ordinary LO-4 statement steps, calls and expression evaluation
apply unchanged while $q=\mathsf{Running}$. $K$ includes the surrounding
loop/branch continuation, so resuming after a yield does not restart an
enclosing loop. $H[g.q\mapsto q']$ updates only that record's state.
An abort is terminal and propagates through the calling computation.

**Creation.** Evaluate the receiver and then all actuals left to right,
before the null check. Let $K_m$ be the body selected by normal method
dispatch, and let $\rho_0$ bind `this` to $r$, formals to $\bar v$, and
locals to their defaults. The evaluation premise below is ordinary
expression evaluation and does not execute $K_m$.

$$\frac{\operatorname{eval}_{L\to R}(H,o,\bar a)=(H_1,r,\bar v)
\quad r\ne\mathsf{null}\quad g\notin\operatorname{dom}(H_1)}
{\langle H;o.m(\bar a)\rangle\longrightarrow
 \langle H_1[g\mapsto(\rho_0,\mathsf{Fresh},K_m,\bot)];
 \operatorname{result}(g)\rangle}\ (\text{Create})$$

A null receiver instead aborts with 102 after those evaluations. For
`next`, `send` and `done`, evaluate the generator receiver first; for
`send`, also evaluate its argument before applying the state rules below.
Those rules therefore operate on already evaluated references and values.

**First next.** Only `next` may start a Fresh generator. It sets Running
before the first body statement, so a recursive attempt to resume it is
detected.

$$\frac{H(g)=(\rho,\mathsf{Fresh},K,\bot)}
{\langle H;\operatorname{next}(g)\rangle\longrightarrow
 \langle H[g.q\mapsto\mathsf{Running}];\operatorname{run}(g,K)\rangle}
\ (\text{Start})$$

**Resumption.** For a suspended record, let $D(H,g,w)$ set Running and
perform the saved assignment $x:=w$ if $x\ne\bot$; otherwise it ignores
$w$. This assignment follows ordinary LO assignment semantics, including
field stores through the saved original receiver, and clears the pending
target. The two rules differ only in the delivered value.

$$\frac{H(g)=(\rho,\mathsf{Suspended}(k),K,x)
\quad H'=D(H,g,d(S))}
{\langle H;\operatorname{next}(g)\rangle\longrightarrow
 \langle H';\operatorname{run}(g,K)\rangle}\ (\text{Next})$$

$$\frac{H(g)=(\rho,\mathsf{Suspended}(k),K,x)
\quad H'=D(H,g,v)}
{\langle H;\operatorname{send}(g,v)\rangle\longrightarrow
 \langle H';\operatorname{run}(g,K)\rangle}\ (\text{Send})$$

**Yield.** Let $Y$ be `yield e;` with $x=\bot$, or `x = yield e;`
with that receive target. Label this suspension point $k$. Evaluate $e$
exactly once while Running, including all its side effects. If evaluation
produces heap $H_1$ and value $v$, let $\rho_1$ be the resulting saved
environment. The assignment to $x$, if any, waits for the next resume.

$$\frac{H(g).q=\mathsf{Running}\quad
\operatorname{eval}(H,H(g).\rho,e)=(H_1,v)}
{\langle H;\operatorname{run}(g,Y;K)\rangle\longrightarrow
 \langle H_1[g\mapsto(\rho_1,\mathsf{Suspended}(k),K,x)];
 \operatorname{result}(v)\rangle}\ (\text{Yield})$$

**Completion and observation.** Let $\rho_\emptyset$ clear the saved
receiver and all reference-valued parameters and locals. Running off the
end, written $\epsilon$, completes the generator and returns the output
default. `done` reads the state without running the body or changing it.

$$\frac{H(g).q=\mathsf{Running}}
{\langle H;\operatorname{run}(g,\epsilon)\rangle\longrightarrow
 \langle H[g\mapsto(\rho_\emptyset,\mathsf{Done},\epsilon,\bot)];
 \operatorname{result}(d(T))\rangle}\ (\text{Complete})$$

$$\frac{g\ne\mathsf{null}\quad H(g).q=q}
{\langle H;\operatorname{done}(g)\rangle\longrightarrow
 \langle H;\operatorname{result}(q=\mathsf{Done})\rangle}\ (\text{Done})$$

Returning the last yielded value leaves the generator Suspended, not Done.
Completion is observed only when a later resume reaches the end. The
returned default is not a sentinel: callers inspect `done()` to distinguish
completion from a legitimate yielded default value.

**Aborts.** In the first two rules, $R$ is either `next(g)` or `send(g,v)`.
The third rejects every `send` on a Fresh generator, even if its argument
equals the input default. A null `next`, `send` or `done` receiver instead
aborts with the existing null-dispatch signal 102.

$$\frac{H(g).q=\mathsf{Done}}
{\langle H;R\rangle\longrightarrow\operatorname{abort}(103)}
\ (\text{Exhausted})$$

$$\frac{H(g).q=\mathsf{Running}}
{\langle H;R\rangle\longrightarrow\operatorname{abort}(104)}
\ (\text{Reentry})$$

$$\frac{H(g).q=\mathsf{Fresh}}
{\langle H;\operatorname{send}(g,v)\rangle\longrightarrow
 \operatorname{abort}(105)}\ (\text{UnstartedSend})$$

## 6. Implementation impact, per component

| Component | Scale | Change |
|----------------|--------|------------------------------------------|
| Lexer | minor | `gen`, `yield` at LO-5 |
| Parser | minor | P17, P54, P55 |
| Type checker | minor | `Ty.Gen`, §4 rules/codes |
| Shared DAST lowering | **substantial** | synthesize heap-frame classes and ordinary factory/resume functions before layout and LOIR |
| WASM codegen | **substantial** | implement LOIR emission with structured block dispatch |
| Native: LOIR emission | minor | compile the generated ordinary functions and classes |
| Native: isel, MIR liveness, linear scan, frames | none | no suspension reaches these stages |
| Shared runtime | minor | abort helpers for exits 103–105 (ABI §3.8); GC unchanged |
| DWARF, debugger | none | not promised |

**Target commitment.** Both native x86-64 and WASM execution are committed
targets for generators and coroutines. The shared generator transformation
runs on DAST before class layout and LOIR generation. It eliminates `yield`
and generator protocol operations into ordinary classes, calls, field
accesses, conditionals, loops and returns. LOIR needs no `Suspend`
terminator or generator-specific machine instructions.

**Frame and function generation (native-lowering sketch).** Each generator
method becomes a factory that performs ordinary virtual/direct dispatch,
allocates one synthesized frame object, captures the original receiver and
arguments, initializes locals, and records Fresh. Generated resume functions
operate on that object. The object contains the receiver, parameters,
locals, an integer continuation identifier, and running/completed state.
Source `this` and source receiver-field accesses refer to the captured
receiver, not to the synthesized frame's own fields.

The initial implementation stores all source parameters and locals in frame
fields. A later optimization may retain only values required across a
suspension, analyzed on DAST before `yield` is eliminated. Compiler-generated
expression temporaries are confined to one invocation; receiving is allowed
only at a statement boundary. A suspended generator therefore retains no
native stack-frame address or register-resident local. Generated internal
returns implement suspension even though source `return` in a generator is
rejected by §4.

The transformation splits the body into continuation cases, including the
test, body and increment portions of enclosing loops. A resume checks the
protocol state, sets Running, delivers any input, and executes a dispatcher
over those cases using ordinary DAST conditionals and a loop. A yield saves
the continuation after that yield, marks Suspended, and returns its output.
Completion marks Done, clears saved references, and returns the output
default. `next` and `send` share this resume logic; `done` only reads state.
This dispatcher also handles a yield nested inside an `if` or `while`
without restarting preceding statements.

For example, `gen int count(int n)` with body
`i = 0; while ((i < n)) { yield i; i = (i + 1); }` has frame fields
`receiver`, `n`, `i`, `pc` and protocol state. Its Fresh case initializes
`i`; its test case either completes or yields `i`; the saved continuation
increments `i` and returns to the test. Thus repeated resumes produce
0 through `n - 1`, followed by one completing resume. Native codegen then
lowers the generated DAST to ordinary LOIR and uses the existing selection,
liveness, allocation, calling convention and frame machinery unchanged.

**GC and barriers (A3).** Generated frame classes enter normal class layout
and descriptor emission. Their pointer-offset tables include the captured
receiver and every reference-valued saved field, including String and
generator references. A reachable suspended frame keeps these references
reachable through ordinary heap tracing; it leaves no shadow-stack frame
registered after returning. Pointer-field mutations, including received
references and clearing completed frames, use the existing write-barrier
path; scalar state updates use ordinary stores. Initialization follows the
existing allocation/default-field rules. The P3 collector is moving
mark-compact: its barrier currently performs a store, but generated code
still respects the barrier interface.

During creation and resume, the frame reference, receiver, arguments and
other live pointers follow the existing shadow-stack safepoint rules.
After any collecting call, generated code reloads updated object references
and recomputes field addresses; it does not retain interior pointers across
calls or suspension. The yielded pointer remains rooted across any helper
calls before it is returned. On completion, clearing captured references
allows their objects to be collected even when the completed generator
itself remains reachable. No new GC algorithm or object-header format is
needed.

**LOIR-to-WASM control flow.** WASM consumes the same ordinary LOIR as the
native backend, rather than using a separate generator transformation.
Values are stored in WASM locals and loaded onto the operand stack for
operations; managed references additionally obey shadow-stack rooting at
calls. To represent labeled LOIR branches, each function uses a structured
dispatcher loop with a local block identifier. Each case executes one LOIR
block; an unconditional branch selects one successor, and a conditional
branch selects one of two successors before branching back to the dispatcher.
A nested `block`/`br_table` dispatch, or an equivalent conditional ladder,
expresses the cases using legal WASM structured control. Returns leave the
dispatcher through the ordinary function epilogue.

The dispatcher's block identifier exists only during the current function
call; the generator object's continuation identifier persists between
resumes. WASM locals and operand-stack values are not used to preserve
state across yields. Pointer operands are rooted before a later call can
collect, and frame field offsets use the WASM ABI rather than native byte
offsets. Tests 1-10 run on both targets where applicable, with WASM runtime
aborts emitted as documented diagnostics followed by traps.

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
`next`/`done` on both native and WASM; aborts 103 and 104; tests 1-3 and 5
(5 reduced), 9 and 10 without their `send` and class-typed cases. Target
coverage is retained. Cuts, in order:

1. **Frame-size optimization.** Retain all locals and parameters rather than
   minimizing saved fields with suspension liveness. Semantics and tests stay
   unchanged.
2. **`send` and `gen (S) T`.** P17 stays unmodified; test 6, test 7's input
   half, test 9's receive case and exit 105 drop.
3. **Class-typed and nested `gen`.** `T` is `int`, `bool` or `String`; tests 4
   and 7, test 8's `gen gen int` case and test 9's last case drop.

## 9. Team member roles

- Abhinav Peri: type checking and generator-lowering interfaces.
- Oleg Pittman: frontend grammar, parser/lexer and static-error tests.
- Arnav Jain: shared DAST generator lowering and native integration tests.
- Noah Schell: LOIR-to-WASM control-flow emission and coroutine integration.
- Ravi Tej Guntuku: WASM values/rooting and cross-target integration tests.
- Emily Liang: suspension liveness and saved-frame-field optimization,
  with all-fields frame layout as the baseline.

## 10. Risk register

1. **Incorrect continuation state or lost locals across yields.** Mitigation:
   first integrate a two-yield generator with all locals in frame fields;
   inspect transformed DAST and state transitions; then test yields inside
   loops/branches, independent instances, `send`, completion and every abort.
   Small-heap tests force collection while frames retain pointers. Frame-size
   optimization is deferred until this baseline passes.
2. **LOIR-to-WASM migration delays integration.** Mitigation: bring up the
   dispatcher on existing LO-4 arithmetic, branches, loops and calls before
   integrating generators; compare native and WASM outcomes on the same
   transformed programs. Use a conditional dispatcher before optimizing to
   `br_table`, and preserve both targets while cutting optional features in
   §8 if needed.
3. **Schedule conflicts and integration bottlenecks.** Mitigation: agree on
   frame layout, continuation cases and resume interfaces before parallel
   implementation; pair each primary owner with a backup reviewer. Integrate
   the minimal generator on both targets before `send` and saved-field
   optimization, keep runnable test commands in the repository, and record
   scope cuts when decided rather than at the final demo.
