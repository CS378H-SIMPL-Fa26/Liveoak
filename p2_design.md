# P2: x86 Codegen and IR Design

## Brief architecture recap

Our compiler works as a system of nanopasses. In P1, it had the pipeline of AST -> typed AST -> (WASM | interpreter). It extended to P2 without issue; the pipeline is now:

```
AST -> typed AST -> DAST -+-> interpreter
                          +-> WASM
                          +-> LOIR -> MIR -> x86
```

## Goal of DAST

We originally did not have desugaring as an explicit step; however, the resulting LOIR, WASM and interpreter then had to special-case, e.g. string concat/repeat/reverse, string `<`/`>`/`==`, upcasts, downcasts and `instanceof`, which led to increased potential for bugs and code duplication.

DAST is our attempt at centralizing these cases into one place as opposed to having them be scattered across backends. Everything that needs the runtime becomes a `Prim`: string comparisons turn into `String_compare` against 0, and upcasts are erased.

One might ask why we didn't do this in the typechecker. In all likelihood, we could have; there was already precedent for, as an example, converting `&&`/`||` into their if-then forms. However, we didn't want to further disturb the pieces we knew to work and are planning to centralize desugaring into one place down the road anyway. A separate pass seemed like a good step for that.

## LOIR

We chose a typed, three-address IR for LOIR because we want evaluation order and control flow to be easy to follow. Nested expressions become sequences of simple instructions; instruction selection can still combine those operations later. Functions are divided into basic blocks ending in a branch, return or abort, which gives us a CFG to work with for analyses and, eventually, generator lowering.

Calls, null checks and GC write barriers also have their own instructions, making it clear where ordering matters. String operations become runtime calls rather than adding more special cases to LOIR. We leave field and vtable offsets as logical indices because WASM and x86 need different byte layouts (since we plan reusing for both). We also distinguish object references (`TPtr`) from raw addresses (`TAddr`): the collector needs to track the former but should not treat a function or vtable address as an object. LOIR carries the class metadata, vtables, and pooled literals alongside the functions while leaving machine instructions and register constraints to MIR.

We keep integer division and remainder as LOIR binops rather than lowering them to runtime calls. This keeps LOIR independent of how a target implements those operations: WASM uses `lo.idiv`/`lo.imod`, while x86 emits the guarded division sequence inline. Runtime ABI declarations also belong to the backend, which knows the target's calling conventions and declaration requirements.

We chose non-SSA to keep lowering simple. Operations produce fresh temporaries, while local variables can be reassigned. Both arms of a conditional expression write to the same result variable, so we do not need phi nodes or passes to construct and eliminate SSA. The tradeoff is that analyses must handle variables with multiple definitions.

## MIR

MIR is x86-64 instructions over unlimited virtual registers, produced from LOIR by instruction selection. It is the only IR that knows which machine it targets.

### Why a separate IR

For P5 we are committed to supporting generators in every mode of execution: interpreter, WASM, and x86. The interpreter is easy, since OCaml's effects give us suspension for free. x86 gets them as a transformation on LOIR. WASM is the awkward one: as long as it consumes DAST, we would have to write the same transformation twice, once on the tree and once on LOIR. So WASM moves onto LOIR as well. WASM is a stack machine: if LOIR carried virtual registers and x86 instructions, WASM would have to undo these transformations before code emission. Keeping LOIR machine-neutral and putting everything register-shaped in MIR leaves LOIR usable by both.

### Instruction selection

We select by maximal munch: LOIR blocks are regrown into expression trees, and at each node the rule covering the most nodes wins, ties going to catalog order.

### Liveness

Liveness runs on MIR because the register allocator allocates MIR's vregs, not LOIR's names. It reuses the LOIR CFG, since selection keeps every block, label and edge. We originally had liveness on LOIR and deleted it once allocation moved to MIR, as we had a difficult time reconciling LOIR's temps with MIR's vregs: a folded temp never gets a register, and a tile's intermediates have no LOIR name. We expect a form of liveness on LOIR to return for P5, if perhaps with different use/def sets. Live ranges keep their holes, at the granularity of an operation's reads and writes, so that a register can be handed on within one instruction.

### Register allocation

We originally implemented classic Poletto-Sarkar: whole intervals over positions in RPO, holes ignored, spilling the interval that ends last. Two contributed spill tests failed it. In `loop_carried_20_1`, every loop-carried value is live up to the back edge, so all intervals end at the same position and the furthest-end rule falls to its tie-break, which spilled `i`, the most-read value. In `pending_call_results_1`, the traffic was mostly call overhead rather than allocation: an unused `this` was given a root slot, which forced a shadow frame, and with it a return slot, onto the callee `id`.

We now use linear scan with interval splitting, following the splitting rules discussed in lecture. Positions follow block layout rather than RPO: RPO placed a loop's exit before its body, so a value read after the loop looked nearer than the loop's next iteration and won its register. A value with a single definition is stored to its slot at that definition, so leaving its register later costs nothing; every other value is treated as dirty, which spares us a forward analysis of which slots are current.

A piece that crosses a call may only hold a callee-saved register, so we never emit caller-save code; a parameter counts as crossing one when the prologue pushes a shadow frame. `rax`, `rdx`, `r10` and `r11` are never allocated: `rax`/`rdx` are left to division, returns and the parallel moves of calls and splits, and `r10`/`r11` serve as scratch for operands in memory within a single instruction, so a spill never needs another round of allocation.

### GC roots

As per usual, we need to address the shadow stack. WASM keeps every pointer in its slot for its whole life, since anything on the operand stack is invisible to the collector. On x86, pointers live in registers, and only those live at some call get a slot; a function with none pushes no shadow frame and returns straight in `rax`. A spilled root uses its slot as its home. Live roots in registers are stored before a call and reloaded after it. A dead root's slot must hold null at every call; rather than clearing every dead slot at every call, we clear a slot where its root dies after an operation or on a CFG edge. Since the prologue clears every slot and a slot is written only while its root is live, it is guaranteed that dead slots are null without any further analysis.

### Emission

This is perhaps the least interesting of all the transformations on MIR:

- To keep division total, x86 inlines the guards around `idiv` where WASM calls `lo.idiv`.
- A runtime bool comes back in al with the rest of rax undefined, so it is zero-extended before use.
- Null checks on `this` are dropped, as the receiver of the running method is never null.                

