# P3: Garbage Collector

## Contributions

- Oleg, Emily - sliding mark-compact collector, heap verifier
- Tej - GC testing, including gc testing meta-language
- Abhinav, Arnav, Noah - P5

## Overview

The runtime is the Rust skeleton, kept as the `runtime` submodule. The collector is a stop-the-world, in-place, order-preserving sliding mark-compact, modeled on the Compressor (Kermany and Petrank, "The Compressor: Concurrent, Incremental, and Parallel Compaction", PLDI 2006) and the IBM compactor it builds on (Abuaiadh, Ossia, Petrank and Silbershtein, "An Efficient Parallel Heap Compaction Algorithm", OOPSLA 2004). From them we take the mark bitmap and per-block offset table, which compute any object's forwarding address without touching the heap. We drop everything they need threads or virtual memory for. We required no changes to our compiler from P2. We chose mark-compact over a generational collector for simplicity: one space, no promotion, and no remembered set.

## Heap layout

The heap is one contiguous region of 8-byte granules with a bump pointer. Every object occupies a whole number of granules and every reference is the address of a granule, so a reference into the heap is a granule index. A block is 64 granules (512 bytes): one word of the mark bitmap and one entry of the offset table.

## Collection

Our cycle has four phases.

1. **Mark.** Clear the bitmap below `top` and trace from the shadow-stack roots with an explicit mark stack. An object is marked when pushed, so it is pushed at most once. A pointer outside `[0, top)` (null, `LO_EMPTY_STRING`, literals, descriptors) is never marked, moved or written.
2. **Plan.** One pass over the bitmap fills the offset table: each block's entry is the number of live granules in all earlier blocks. The running total is the new `top`.
3. **Fix roots.** Every root is forwarded.
4. **Compact.** Walk the bitmap in address order. For each live object, read its layout, copy it down to its forwarded address, then forward its reference fields in place.

Forwarding is `offsets[block(g)] + popcount(bits below g in its block)`. It reads only the tables, never the heap, so an object's fields can be forwarded right after it moves, even if their targets have not moved yet.

### Where we differ from the papers

- **Every granule is marked.** The Compressor sets only the bits of an object's first and last words and has to count live words between pairs. For simplicity, we set every bit of every live object, so "live granules before `g`" is a single masked popcount and the next object is just the next set bit.
- **In place.** The Compressor compacts into a second virtual space, mapping fresh pages and unmapping the old ones, and uses page protection to run concurrently. WASM has no virtual memory and we are single-threaded, so we slide within the one region. That is safe because objects are visited in address order and every destination is at or below its source: a copy only overwrites objects already moved or garbage.
- **No dense-block optimization.** The Compressor leaves nearly full blocks unmoved to save copying; we always compact fully.

## Heap verifier

If turned on, our heap verifier checks the heap before and after every collection. It walks the heap from the bottom to the frontier and records exact object starts in its own bitmap, then checks:

- every descriptor against those recorded at the allocation boundary, before dereferencing it;
- every root and field: null, an exact object start below `top`, or a registered immortal object (interior and free-tail pointers fail);
- zero `gc_bits`, objects that stay inside the frontier, and strings whose length does not overflow;
- the whole free tail, which allocation zeroes and collection fills with `0xEF`, so a stale pointer reads garbage instead of an old object.

## Testing

The testing suite covers a wide variety of cases: repeated allocations that die inside a scope, many parents pointing to same child, string concatenation, UTF-8 string reversal, reachable and unreachable cycles, inherited object fields, recursion, etc. We inserted `out.print_int()` and `out.println()` statements at certain program points to ensure GC correctness (i.e., GC doesn't collect live objects) throughout the execution of the program

Inspired from Dr. Chatterjee's 429 class, we also created a meta-language for specifying memory allocation patterns. This allowed us to create memory stress test workloads without having to worry about weird LO-specific semantics (e.g., allocating N bytes in LO requires "x" \* N, printing out state around every call site, etc.). This meta-language supports string allocations through `alloc N <var_name>`, `function` scopes, setting variables, and calls to functions, which was all that was necessary to test the GC under varying heap sizes, allocation size and count, object lifetimes, and the number of active function frames. Refer to `lo-runtime/gc-test-generator/design.md` for more information.

## Worst bug - stale mark bitmap

Our first version never cleared the mark bitmap. It starts zeroed, so the first collection was correct and every single-collection test passed. Every later collection marked on top of the previous cycle's bits, which describe where objects were before they slid.

A survivor still on its own stale bits reads as marked and is never scanned, so an object only it references, such as one allocated since the last collection, is reclaimed. Forwarding that unmarked object returns where the next live object above it lands, so the survivor's field silently points at an unrelated object: a `Node`'s `next` went from a `String` to another `Node`. Meanwhile, dead objects on stale bits are compacted as live, leaving 96 bytes in use with only 48 live.

The verifier passed throughout, since every symptom is structurally valid. Only a `heap_used` assertion failed, so we forced two collections and had the collector dump its bitmap, offset table and roots after each phase, which showed a survivor whose bit was set before marking began. We plan to add this check to the verifier: the same reachable objects before and after collection, with their total size equal to the new `top`.
