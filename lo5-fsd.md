# LO-5 Feature Specification and Design: Coroutines and Generators

**CS 378H, Fall 2026 - Group 1**

Ravi Tej Guntuku, Arnav Jain, Emily Liang, Abhinav Peri, Oleg Pittman,
and Noah Schell.

## 1. Feature overview

Enable LO-5 with `liveoakc COMMAND -lo5 FILE`. A method declared
`gen T` lazily yields values of type `T`. A method declared `gen (S) T`
can also receive values of type `S` when it resumes. Calling either kind of
method creates a fresh generator without running its body.

```text
class Main () {
    gen int range(int end) {
        int i;
        i = 0;
        while ((i < end)) {
            yield i;
            i = (i + 1);
        }
    }

    gen (int) int echo() {
        int sent;
        sent = yield 0;
        yield sent;
    }

    int main() {
        gen int g;
        gen (int) int e;
        int value, sum;

        e = this.echo();
        value = e.next();    // First yield: 0.
        value = e.send(7);   // Assigns 7 to sent, then yields 7.

        g = this.range(5);
        value = g.next();
        while ((!g.done())) {
            sum = (sum + value);
            value = g.next();
        }
        return sum;
    }
}
```

A resume runs synchronously until the generator yields or finishes. Each
call creates its own generator state and aliases share that state.
Suspension is limited to `yield` statements in the generator's own method
body. LO-5 supplies no stackful suspension, implicit scheduler, or
generator-specific debugger support.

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

Compile-time violations are reported on stderr with the following codes.

| Condition | Code |
|-----------|------|
| `gen void` or `gen (void) T`, including nested types | `E_GEN_OF_VOID` |
| `yield` outside a generator method, including in a constructor | `E_YIELD_OUTSIDE_GENERATOR` |
| Yield operand incompatible with the declared output type | `E_YIELD_TYPE_MISMATCH` |
| `x = yield e;` in a plain `gen T` method | `E_RECEIVE_WITHOUT_INPUT` |
| Sent value cannot be assigned to the receive target | `E_ASSIGN_TYPE_MISMATCH` |
| `return e;` anywhere in a generator body | `E_RETURN_IN_GENERATOR` |
| Discarding a generator call or protocol operation as a standalone statement | `E_NONVOID_CALL_AS_STATEMENT` |
| Calling `send` on a plain generator or using an unknown protocol method | `E_UNKNOWN_METHOD` |
| Wrong number of arguments to a protocol method | `E_ARITY_MISMATCH` |
| Wrong argument type for `send` | `E_ACTUAL_TYPE_MISMATCH` |
| Assignment that violates input or output variance | `E_ASSIGN_TYPE_MISMATCH` |
| Conditional branches with no common generator type | `E_CONDITIONAL_TYPE_MISMATCH` |
| Equality between incomparable generator types | `E_BINOP_TYPE_MISMATCH` |
| Override that changes a generator method's signature | `E_OVERRIDE_SIGNATURE_MISMATCH` |
| Cast with generator target or operand | `E_CAST_TARGET_NOT_CLASS` or `E_CAST_SOURCE_NOT_CLASS` |
| Applying `instanceof` to a generator | `E_INSTANCEOF_SOURCE_NOT_CLASS` |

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

**Completion and defaults.** The last yield still leaves the generator
Suspended. The next resume that reaches the end returns the declared output
type's default and sets Done. Even an empty generator starts Fresh and reaches
Done on its first `next()`. Defaults are `0` for `int`, `false` for `bool`,
`""` for `String`, and `null` for class and generator types. Use `done()`
after resuming to distinguish completion from yielding a default-valued item.
A value sent to a plain `yield e;` in a coroutine is ignored.

**Call evaluation and errors.** Generator factories and `send` evaluate the
receiver and then the arguments, left to right, before checking for a null
receiver. `send` checks the receiver's state after evaluating its argument,
so that argument can itself start the generator. `done()` works in every
non-null state, including Running, and returns true only in Done.

| Runtime condition | Exit status | Stderr contains |
| --- | --- | --- |
| Dispatch on a null receiver | 102 | `cannot dispatch METHOD` |
| `next` or `send` on Done | 103 | `generator is exhausted` |
| `next` or `send` on Running | 104 | `generator is already running` |
| `send` on Fresh | 105 | `cannot send to an unstarted generator` |

Compiled WebAssembly writes the diagnostic and traps. The matching
`wasmrun` host returns the exit status above, so one conformance fixture
checks both the exit status and diagnostic on every execution path.

The body's side effects occur only inside `next` and `send`, up to and
including evaluation of the returned `yield` operand. Given
`gen int one() { out.print_string("a"); yield 1; out.print_string("b"); }`,
the code `x = g.next(); while ((! g.done())) { out.print_string("x"); out.print_int(x); x = g.next(); }`
prints `ax1b`: the `b` is printed by the second `next`, which returns 0 and
sets Done.

**Other effects.** Field reads in the body see values at resume time;
formals and locals are private to each generator. Compiled creation allocates one frame; suspension and resumption themselves
do not allocate. The resumed body can allocate normally. `return` is illegal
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
| Interpreter | substantial | runs `yield` directly with OCaml effects |
| LOIR lowering | minor | generator constructs, a `Suspend` terminator |
| Generator pass | **substantial** | LOIR→LOIR: frame classes, factories, resume functions; see below |
| Wasm codegen | substantial | structures LOIR control flow and repairs irreducible loops |
| Native: isel, MIR liveness, linear scan, frames | none | the pass emits ordinary functions and classes |
| Shared runtime | minor | abort helpers for exits 103–105 (ABI §3.8); the collector traces generator frames as ordinary objects |
| DWARF, debugger | out of scope | generator types and suspended frames are outside the debugger's documented support |

**Where the transformation runs.** On LOIR, between DAST lowering and both
backends. LOIR is a CFG, so suspending ends a block, resuming jumps to the
next, and liveness on `Loir_cfg` finds what crosses a suspension. On DAST
we would have to flatten every loop containing a `yield` by hand and could
only save every local.

**The interpreter.** `interpret -lo5` runs `yield` on DAST with OCaml
effects, storing the captured continuation (§5's $K$) in the generator. It
shares no code with the pass, so it is the semantic reference for comparing the two compiled targets.

**Native-lowering sketch.**

*LOIR lowering.* A `gen` body lowers to an ordinary LOIR function plus one
terminator, `Suspend { value; resume; receive }`. `yield e;` evaluates `e`
into a temp and ends the block with `Suspend` on it, `resume` naming a
fresh block with the rest of the body. `x = yield e;` also sets `receive`
to a fresh var `r`, and the resume block starts with `x = r` (a `Copy`, or
a barriered field store). The body ends in `Ret None`. `g.next()` and
`g.send(a)` become a `Nullcheck` and a `Call_indirect` through the
address stored in the frame's `$resume` field. `send` first aborts with
105 if the state is Fresh. `g.done()` loads and compares the state.

*Frame classes.* Each generator method `C.m` gets a class `lo.gen.C.m`
with no parent or vtable entries (`.` never appears in an LO identifier,
so these names never clash with user names). Each frame starts with the
same fields: `$state` (0 = Fresh), `$pc` (0 = initial entry), and
`$resume` (the resume function address). Plain generators pass a dummy
input so every resume function has the same signature for Wasm
`call_indirect`. The remaining fields hold the captured receiver and
arguments needed at entry and locals needed after a suspension. The
classes join the program's class list so the compiler emits descriptors
and pointer-offset tables as usual.

*Factory.* The original method keeps its symbol and vtable slot, so
dispatch and overriding (Valid 6 in §7) are unchanged. It allocates `lo.gen.C.m`,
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
`state = Suspended`, and returns `value`. The stub reloads them. Pointer slots no longer
needed at the suspension are cleared so they do not retain dead objects. No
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

**LOIR-to-Wasm control flow.** The Wasm emitter consumes post-pass LOIR.
Only pointer values live at a GC safepoint get shadow-stack root slots.
Other vars and temps use Wasm locals. A function with no root slots
omits the shadow-stack frame. Structured control comes from
Ramsey's translation ("Beyond Relooper", ICFP 2022), driven by the
dominator tree (Cooper, Harvey and Kennedy) and `Loir_cfg`'s reverse
postorder: a loop header becomes a `loop`, a block with several forward
predecessors becomes an enclosing `block`, nested in reverse postorder,
and each LOIR branch becomes a `br` to its target's label; `Ret` and
`Abort` leave through the epilogue or the helper's trap. No dispatch
variable or duplicated code is needed for a reducible CFG, and every
ordinary LO function is reducible (only `if`, `while` and `break`). A
resume dispatch can make the CFG irreducible when it jumps into a loop
body past its header. A LOIR→LOIR pass repairs such multi-entry loops
before structured translation, as LLVM's
`WebAssemblyFixIrreducibleControlFlow` does. Each affected loop, outermost
first, gets a new header through which all its entries and back edges pass.
That header branches on an i32 label var set by each predecessor.
Reducible loops need no repair.
Field offsets follow the WASM ABI. On
WASM, the 103–105 helpers write their message, then trap.

## 7. Conformance coverage

The [LO-5 program suite](test/programs/LO-5/) contains
[valid programs](test/programs/LO-5/ValidPrograms/),
[invalid programs](test/programs/LO-5/InvalidPrograms/), and
[runtime aborts](test/programs/LO-5/RuntimeAbortPrograms/).
The [README](README.md#run-the-p5-feature-tests) gives the runner command.
Test numbers below correspond to the filenames within each category.

| Semantics | Category and cases |
| --- | --- |
| Drain a range and distinguish its final yield from completion | Valid 1 and 20 |
| Lazy body, eager actuals, and receiver fields read at resume time | Valid 2, 3, and 19 |
| Cooperative scheduling, nested generators, recursion, and virtual dispatch | Valid 4, 6, 16, and 17 |
| `send`, default input, ignored input, receive into a local or field, and argument evaluation before state validation | Valid 5, 8, 13, 14, 20, and 21 |
| Live references survive suspension, and dead saved pointers are released | Valid 7, 9, and 15. Use the README's 48,000-byte native heap for the reclamation assertion in Valid 15. |
| Covariant output, contravariant input, joins, independent frames, and reference identity | Valid 10 and 18 |
| Resume into nested loops and through distinct yield sites | Valid 11 and 12 |
| All generator-specific diagnostic codes and the affected ordinary type checks in §4 | Invalid 1–22 |
| Null factory receiver or null protocol receiver, including argument effects before the check | Runtime abort 4, 7, 8, and 11 |
| Exhausted, re-entrant, or unstarted resume | Runtime abort 1–3, 5–6, and 9–10 |

## 8. Delivered scope

The original fallback plan would have kept full frames, then cut `send`,
then limited yield types if time ran short. The submission retains all
three parts of the intended feature: liveness-based frame saving,
bidirectional coroutines, and reference and nested generator types. The
interpreter and both compiled targets support the same protocol.
Generator-specific debugging was outside the original scope and remains
outside this release.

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
