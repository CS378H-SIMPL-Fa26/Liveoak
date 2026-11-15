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
`void` (so `gen gen int` is legal). Both are reference types: `null` $\le$
both and is their default. Write `gen [(S)] T` for either,
$\Gamma; R \vdash s$ for "statement $s$ checks in a method with declared
return type $R$", and $\le$ for LO-4 assignment compatibility.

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
`gen` receivers; a failed $S \le U$ in Recv is `E_ASSIGN_TYPE_MISMATCH` and
a failed $S' \le S$ in Send is `E_ACTUAL_TYPE_MISMATCH`. Casts and
`instanceof` do not admit `gen`: `((gen A) e)` parses (P29 takes a `Type`)
but is `E_CAST_TARGET_NOT_CLASS`, and a `gen` operand is
`E_CAST_SOURCE_NOT_CLASS` or `E_INSTANCEOF_SOURCE_NOT_CLASS`. Scoping is
unchanged. A method name on a `gen` receiver that no rule above types is
`E_UNKNOWN_METHOD`.

| Condition | Code |
|-----------|------|
| `gen void` or `gen (void) T` | `E_GEN_OF_VOID` (new) |
| `yield` outside a `gen` method (incl. constructors) | `E_YIELD_OUTSIDE_GENERATOR` (new) |
| `yield e;` with `e`'s type not $\le$ `T` | `E_YIELD_TYPE_MISMATCH` (new) |
| `x = yield e;` in a plain `gen T` method | `E_RECEIVE_WITHOUT_INPUT` (new) |
| `return e;` in a `gen` body | `E_RETURN_IN_GENERATOR` (new) |
| generator call, `g.next()` or `g.send(a)` as a statement | `E_NONVOID_CALL_AS_STATEMENT` |

**Example pair.** The first program is well-formed; the second is rejected
with `E_YIELD_OUTSIDE_GENERATOR` (test 9). Its `return 0;` rules out
`E_RETURN_MISSING` as the cause.

```text
class Main() { gen int values() { yield 1; }            int main() { return 0; } }
class Main() { int values()     { yield 1; return 0; }  int main() { return 0; } }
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

The body's side effects occur only inside `next` and `send`, up to and
including evaluation of the returned `yield` operand. Given
`gen int one() { out.print_string("a"); yield 1; out.print_string("b"); }`,
the code `x = g.next(); while ((! g.done())) { out.print_string("x"); out.print_int(x); x = g.next(); }`
prints `ax1b`: the `b` is printed by the second `next`, which returns 0 and
sets Done.

**Other effects.** Field reads in the body see values at resume time;
formals and locals are private to each generator. Creation does one
`lo_alloc`; suspending and resuming allocate nothing. `return` is illegal
(§4), so a body finishes only by running off its end.

### Formal execution rules

**Records.** A generator reference $g$ names a heap record
$H(g)=(\rho,q,K,x)$: environment $\rho$ (`this`, formals, locals), state
$q$, continuation $K$, and pending receive target $x$ or $\bot$. $K$
stands for the prose's suspension point $k$, so the state is written just
$\mathsf{Suspended}$. $T$ and $S$ are the output and input types; $d(U)$ is
LO's default of type $U$ (0, false, the empty string, or null), and
$d(S)=\bullet$, never assigned, for a plain `gen T`.

**Continuations.** $K ::= \epsilon \mid s;K \mid \operatorname{loop}(c,b);K$,
where $\operatorname{loop}(c,b)$ marks the end of an iteration of
`while (c) b`, and $b;K$ prepends block $b$'s statements. Saving the loop
markers in $K$ lets a resumed body re-enter a loop mid-iteration and lets
`break` find its loop.

**Step relations.** $\langle H;C\rangle\longrightarrow\langle H';C'\rangle$
steps a generator operation $C$ on evaluated operands: a creation
$r.m(\bar v)$, $\operatorname{next}(g)$,
$\operatorname{send}(g,v)$, $\operatorname{done}(g)$, or
$\operatorname{run}(g,K)$ (the body of $g$ executing $K$), ending in
$\operatorname{result}(v)$. $\langle H,\rho,K\rangle\Rightarrow\langle
H',\rho',K'\rangle$ is one statement step, with LO-4's meaning for
assignments, call statements and `if`, plus the loop rules below.
$\operatorname{eval}(H,\rho,e)=(H',v)$ is LO-4's left-to-right evaluation;
it never changes $\rho$. Generator operations appear only inside
expressions (§4). $\operatorname{eval}$ evaluates an operation's operands
left to right (receiver, then arguments), then runs it to completion: it
gives $(H',v)$ iff $\langle H;C\rangle\longrightarrow^{*}\langle
H';\operatorname{result}(v)\rangle$, so the rules need no evaluation
context. An abort anywhere, including in a premise, ends the program.

**Loops.** $\operatorname{brk}$ drops everything through the innermost
loop marker: $\operatorname{brk}(s;K)=\operatorname{brk}(K)$,
$\operatorname{brk}(\operatorname{loop}(c,b);K)=K$.

$$\frac{\operatorname{eval}(H,\rho,c)=(H_1,\mathsf{true})}
{\langle H,\rho,\texttt{while}\,(c)\,b;K\rangle\Rightarrow
 \langle H_1,\rho,b;\operatorname{loop}(c,b);K\rangle}\ (\text{E-WhileT})$$

$$\frac{\operatorname{eval}(H,\rho,c)=(H_1,\mathsf{false})}
{\langle H,\rho,\texttt{while}\,(c)\,b;K\rangle\Rightarrow
 \langle H_1,\rho,K\rangle}\ (\text{E-WhileF})$$

$$\frac{}{\langle H,\rho,\operatorname{loop}(c,b);K\rangle\Rightarrow
 \langle H,\rho,\texttt{while}\,(c)\,b;K\rangle}\ (\text{E-Loop})
\qquad
\frac{}{\langle H,\rho,\texttt{break;}\,K\rangle\Rightarrow
 \langle H,\rho,\operatorname{brk}(K)\rangle}\ (\text{E-Break})$$

**Body steps.** $Y$ ranges over `yield e;` (with $x=\bot$) and
`x = yield e;`; $\Rightarrow$ has no step for a $Y$. While Running, the
saved $K_0$ is stale; Yield and Complete replace it.

$$\frac{H(g)=(\rho,\mathsf{Running},K_0,\bot)\quad
 \langle H,\rho,K\rangle\Rightarrow\langle H',\rho',K'\rangle}
{\langle H;\operatorname{run}(g,K)\rangle\longrightarrow
 \langle H'[g.\rho\mapsto\rho'];\operatorname{run}(g,K')\rangle}\ (\text{E-Stmt})$$

**Creation.** $K_m$ is the body of $m$ in the runtime class of $r$ (the
static target for `super.m(...)`); $\rho_0$ binds `this` to $r$, the
formals to $\bar v$, and each local of type $U$ to $d(U)$.

$$\frac{r\ne\mathsf{null}\quad g\notin\operatorname{dom}(H)}
{\langle H;r.m(\bar v)\rangle\longrightarrow
 \langle H[g\mapsto(\rho_0,\mathsf{Fresh},K_m,\bot)];
 \operatorname{result}(g)\rangle}\ (\text{E-Create})$$

**Start and resume.** Start sets Running before the first statement, so a
recursive resume hits E-Reentry. $R$ is $\operatorname{next}(g)$,
delivering $w=d(S)$, or $\operatorname{send}(g,v)$, delivering $w=v$.
$D(H,g,w)$ delivers $w$ to a suspended record
$H(g)=(\rho,\mathsf{Suspended},K,x)$:
$D(H,g,w)=H'[g\mapsto(\rho',\mathsf{Running},K,\bot)]$, where

- $x=\bot$: $\rho'=\rho$, $H'=H$;
- $x$ is a formal or local: $\rho'=\rho[x\mapsto w]$, $H'=H$;
- $x$ is a field $f$: $\rho'=\rho$, $H'=H[\rho(\texttt{this}).f\mapsto w]$.

$$\frac{H(g)=(\rho,\mathsf{Fresh},K,\bot)}
{\langle H;\operatorname{next}(g)\rangle\longrightarrow
 \langle H[g.q\mapsto\mathsf{Running}];\operatorname{run}(g,K)\rangle}
\ (\text{E-Start})
\qquad
\frac{H(g)=(\rho,\mathsf{Suspended},K,x)}
{\langle H;R\rangle\longrightarrow
 \langle D(H,g,w);\operatorname{run}(g,K)\rangle}\ (\text{E-Next, E-Send})$$

**Yield, completion, done.** $\rho_\emptyset$ is $\rho$ with `this` and
every reference-typed formal and local set to null. The default returned
on completion is not a sentinel; callers check `done()`.

$$\frac{H(g)=(\rho,\mathsf{Running},K_0,\bot)\quad
\operatorname{eval}(H,\rho,e)=(H_1,v)}
{\langle H;\operatorname{run}(g,Y;K)\rangle\longrightarrow
 \langle H_1[g\mapsto(\rho,\mathsf{Suspended},K,x)];
 \operatorname{result}(v)\rangle}\ (\text{E-Yield})$$

$$\frac{H(g)=(\rho,\mathsf{Running},K_0,\bot)}
{\langle H;\operatorname{run}(g,\epsilon)\rangle\longrightarrow
 \langle H[g\mapsto(\rho_\emptyset,\mathsf{Done},\epsilon,\bot)];
 \operatorname{result}(d(T))\rangle}\ (\text{E-Complete})$$

$$\frac{H(g).q=q}
{\langle H;\operatorname{done}(g)\rangle\longrightarrow
 \langle H;\operatorname{result}(q=\mathsf{Done})\rangle}\ (\text{E-Done})$$

**Aborts.** The three protocol aborts, then null receivers.

$$\frac{H(g).q=\mathsf{Done}}
{\langle H;R\rangle\longrightarrow\operatorname{abort}(103)}
\ (\text{E-Exhausted})
\qquad
\frac{H(g).q=\mathsf{Running}}
{\langle H;R\rangle\longrightarrow\operatorname{abort}(104)}
\ (\text{E-Reentry})$$

$$\frac{H(g).q=\mathsf{Fresh}}
{\langle H;\operatorname{send}(g,v)\rangle\longrightarrow
 \operatorname{abort}(105)}\ (\text{E-UnstartedSend})$$

$$\frac{C\in\{\mathsf{null}.m(\bar v),\ \operatorname{next}(\mathsf{null}),\
 \operatorname{send}(\mathsf{null},v),\ \operatorname{done}(\mathsf{null})\}}
{\langle H;C\rangle\longrightarrow\operatorname{abort}(102)}
\ (\text{E-Null})$$

## 6. Implementation impact, per component

| Component | Scale | Change |
|----------------|--------|------------------------------------------|
| Lexer | minor | `gen`, `yield` at LO-5 |
| Parser | minor | P17, P54, P55 |
| Type checker | minor | `Ty.Gen`, §4 rules/codes |
| Interpreter | done | runs `yield` directly with OCaml effects (#49) |
| LOIR lowering | minor | generator constructs, a `Suspend` terminator |
| Generator pass | **substantial** | LOIR→LOIR: frame classes, factories, resume functions; see below |
| WASM codegen | **high** | consume LOIR instead of DAST; Ramsey structuring, irreducibility repair; see below |
| Native: isel, MIR liveness, linear scan, frames | none | the pass emits ordinary functions and classes |
| Shared runtime | minor | abort helpers for exits 103–105, provisional until agreed with Group 3 and recorded in `lo-testing/error-codes.md` (ABI §3.8); GC unchanged |
| DWARF, debugger | none | not promised |

**Where the transformation runs.** On LOIR, between DAST lowering and both
backends. LOIR is a CFG, so suspending ends a block, resuming jumps to the
next, and liveness on `Loir_cfg` finds what crosses a suspension. On DAST
we would have to flatten every loop containing a `yield` by hand and could
only save every local.

**The interpreter.** `interpret -lo5` runs `yield` on DAST with OCaml
effects, storing the captured continuation (§5's $K$) in the generator. It
shares no code with the pass, so it is our reference implementation: every
§7 test runs on it and on both targets, and a mismatch implicates the pass
or a backend.

**Native-lowering sketch.**

*LOIR lowering.* A `gen` body lowers to an ordinary LOIR function plus one
terminator, `Suspend { value; resume; receive }`. `yield e;` evaluates `e`
into a temp and ends the block with `Suspend` on it, `resume` naming a
fresh block with the rest of the body. `x = yield e;` also sets `receive`
to a fresh var `r`, and the resume block starts with `x = r` (a `Copy`, or
a barriered field store). The body ends in `Ret None`. `g.next()` and
`g.send(a)` become a `Nullcheck` and a `Call_indirect` through the
`resume` slot of a synthesized root class `lo.gen`; `send` first aborts with
105 if the state is Fresh. `g.done()` loads and compares the state.

*Frame classes.* Each generator method `C.m` gets a class `lo.gen.C.m`
extending `lo.gen` (`.` never appears in an LO identifier, so these never
clash with user names). `lo.gen` has int
fields `state` (0 = Fresh, so a zeroed allocation starts Fresh) and `pc`,
and one vtable slot, `resume(input)`; plain generators pass a dummy input
so every resume has one signature, as WASM's `call_indirect` requires.
`lo.gen.C.m` adds fields for the receiver, formals, locals and receive vars: all
of them in the baseline, only those live into some resume block once
liveness lands. The classes join the program's class list, so
descriptors, vtables and pointer-offset tables are emitted as usual.

*Factory.* The original method keeps its symbol and vtable slot, so
dispatch and overriding (test 8) are unchanged. It allocates `lo.gen.C.m`,
stores the receiver and formals, and returns the frame. Local fields stay
zeroed: the original entry block, which only the first resume runs,
already sets each local to its default.

*Resume function.* `lo.gen.C.m.resume(frame, input)` holds the original blocks.
Its entry aborts with 103 on Done and 104 on Running, sets Running, and
branches on `pc`: case 0 to the original entry, case $k$ to a stub that
loads the saved vars live into resume block $k$ (including the receiver,
which stands for source `this`), copies `input` into suspension $k$'s
receive var, if any, and jumps to the block.

**Where locals live.** Within an activation, in ordinary LOIR vars:
registers or stack homes from linear scan, rooted by the existing
shadow-stack machinery. Across a suspension, only in frame fields: each
`Suspend` stores the vars live into its resume block, writes `pc` and
`state = Suspended`, and returns `value`, and the stub reloads them. No
temp crosses a suspension (§2), so a suspended generator holds no stack
address or register. `Ret None`
becomes completion: `state = Done`, null every pointer field (§5's
$\rho_\emptyset$), return $d(T)$.

**GC and barriers (A3).** A suspended frame is an ordinary heap object:
its pointer-offset table covers the receiver and every saved class,
String or `gen` field. Every
pointer-field store the pass emits (saves, factory stores, clearing at
completion) uses `Gc_write_barrier`; scalars use `Store`. Our sliding
mark-compact barrier is a bare store, but emitting it keeps codegen
collector-independent. LOIR offsets are logical indices, so the moving
collector never sees an interior pointer, and Safepoint spills and
reloads the frame pointer across calls like any root.

**LOIR-to-WASM control flow.** WASM stays a committed target. Its emitter,
which reads DAST today, is rewritten to consume the post-pass LOIR. Vars and temps become WASM locals, pointer-typed ones
rooted in the shadow stack at calls as now. Structured control comes from
Ramsey's translation ("Beyond Relooper", ICFP 2022), driven by the
dominator tree (Cooper, Harvey and Kennedy) and `Loir_cfg`'s reverse
postorder: a loop header becomes a `loop`, a block with several forward
predecessors becomes an enclosing `block`, nested in reverse postorder,
and each LOIR branch becomes a `br` to its target's label; `Ret` and
`Abort` leave through the epilogue or the helper's trap. No dispatch
variable or duplicated code is needed for a reducible CFG, and every
ordinary LO function is reducible (only `if`, `while` and `break`). A
resume function is not: its branch on `pc` enters each loop containing a
`yield` mid-body, bypassing the header. A LOIR→LOIR step repairs this
first, as LLVM's `WebAssemblyFixIrreducibleControlFlow` does: each
multi-entry loop, outermost first, gets a new header through which all
its entries and back edges pass, branching on an i32 label var that each
predecessor sets. Only loops containing a `yield` pay for this dispatch.
Field offsets follow the WASM ABI. On
WASM, the 103–105 helpers write their message, then trap.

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

- Abhinav Peri: type checking and the LOIR lowering of generator constructs
  (`Suspend`, protocol operations).
- Oleg Pittman: frontend grammar, parser/lexer and static-error tests; the
  effects interpreter as the reference implementation.
- Arnav Jain: the LOIR→LOIR generator pass (frame classes, factories,
  resume functions) and native integration tests.
- Noah Schell: LOIR-to-WASM control-flow emission and coroutine integration.
- Ravi Tej Guntuku: WASM values/rooting and cross-target integration tests.
- Emily Liang: liveness on the LOIR CFG to minimize saved frame fields,
  with all-fields frame layout as the baseline.

## 10. Risk register

1. **Lost state across yields.** Mitigation: bring up a two-yield generator
   with every local saved, inspecting the transformed LOIR, and diff every
   compiled run against the effects interpreter. Then add yields in
   loops and branches, independent instances, `send`, completion, every
   abort, and small-heap tests that collect while frames hold pointers.
2. **The LOIR-to-WASM rewrite delays integration.** Mitigation: bring
   Ramsey's translation up on the existing LO-4 programs, all reducible,
   comparing every run against native; then add the irreducibility repair
   and test it on yields in nested loops.
3. **Schedule conflicts and integration bottlenecks.** Mitigation: fix the
   frame layout and resume interface before parallel work starts and land the
   minimal generator on both targets before `send` and liveness.
