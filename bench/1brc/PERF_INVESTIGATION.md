# 1BRC Perf Investigation — Where the Milliseconds Go

> Followup to `bench/1brc/idiomatic_1brc.vs`. The auto-par-fuse work
> reshapes the pipeline correctly; the runtime cost dominates.
>
> **UPDATE:** the cheap fix below landed in `src/vs/eve/thread_alloc.js`.
> Idiomatic 1BRC at 10k rows went from **81 s → 4.1 s (20× faster)**;
> 1k rows went from **1.7 s → 0.48 s (3.5× faster)**. The quadratic
> scaling collapsed to near-linear. See "Fix" section at bottom.

## TL;DR

**Vector literal allocation is the bottleneck — ~1.8 ms per `[a b]`.**
The slow path is **vs's slab allocator's overflow class**, which does
**linear scans through every owned page's descriptor table on every
allocation**. As the slab fills, the scans grow, producing the
super-linear (`~N²`) behavior we see in 1BRC: 1.7 s @ 1k rows
→ 81 s @ 10k rows.

The auto-par-fuse compiler pass is doing exactly what it should
(verified via `auto-explain`). The runtime fix is in
`src/vs/eve/coalesc.js` + `src/vs/eve/thread_alloc.js`, not in
`src/vs/macros.js`.

## Microbench (1000 iterations, single thread)

| Allocation        | Time        | Per-op     |
| ----------------- | ----------- | ---------- |
| `(js/Array. i j)` | 12 ms       | **12 µs**  |
| `(list i j)`      | 77 ms       | 77 µs      |
| `{:a i :b j}`     | 59 ms       | 59 µs      |
| `(vector i j)`    | **1762 ms** | **1.8 ms** |
| `[i j]` literal   | **3605 ms** | **3.6 ms** |

Lists, maps, and JS arrays allocate in tens of µs. Vector allocation
is **23–290× slower than peer collections.**

## Root cause — V8 profile

```
60.2%  /opt/node24/bin/node
89.8%    JS: coalescAlloc      eve/coalesc.js:136
67.2%      JS: _allocOverflow  eve/thread_alloc.js:349
67.5%        JS: alloc         eve/thread_alloc.js:166
100.0%         JS: allocBlockDirect  eve/alloc.js:266
100.0%           JS: vecCreateSmall  eve/vec.js:589
```

**60% of CPU time** is in `coalescAlloc`, called via `_allocOverflow`,
called via every `vecCreateSmall`.

### What each scan does

`thread_alloc.js:349` `_allocOverflow(sizeBytes)`:

```javascript
for (let i = 0; i < pages.length; i++)
  this._drainReturnQueue(pages[i]);          // O(pages)
for (let i = 0; i < pages.length; i++) {
  const offset = coalescAllocDirect(pages[i], sizeBytes);
  if (offset >= 0) return ...;                // O(pages × maxDesc)
}
```

`coalesc.js:136` `coalescAlloc`:

```javascript
let i = cursor;
for (;;) {
  if (i >= maxDesc) { ...wrap... }
  const status = dLoad(...);                  // descriptor load
  if (status !== STATUS_FREE) { i++; continue; }
  // ...try lock, split if remainder >= 32 bytes,
  // call findZeroedSlot which is ALSO a linear scan...
}
```

`coalesc.js:77` `findZeroedSlot`:

```javascript
for (let count = 0; count < maxDesc; count++) {
  const i = (hint + count) % maxDesc;
  if (dLoad(...) === STATUS_ZEROED_UNUSED) return i;
}
```

## Why vector hits this and list/map don't

`(vector ...)` allocates a **tail node** (per `eve.vecCreateSmall`)
which falls into the **OVERFLOW_CLASS** — the catch-all for
non-sized-class allocations. Overflow goes through the slow path
above on every call.

`(list ...)` and `{:a ...}` allocate **header + node** blocks that fit
into sized classes. Sized-class allocations have a per-class page
that bumps a cursor without the linear scan.

## Why it's super-linear over a workload

Each overflow allocation:

1. Linear-scans the descriptor table for `STATUS_FREE` (`coalescAlloc`).
2. Linear-scans for `STATUS_ZEROED_UNUSED` to host a split remainder
   (`findZeroedSlot`).
3. As pages fill, more pages are created — each new alloc iterates
   through all existing pages' return queues + free-block scans.

For 1BRC 1k rows, we allocate ~1k vector tuples in `(map parse-line)`.
By the time we're 500 vectors in, each allocation scans ~500
descriptors (in addition to whatever the slab is otherwise doing).
Hence: 1.8 ms per vector → 1.8 s total → matches the observed timing.

For 10k rows, we hit ~10k vector tuples, with the slab now ~10× larger.
Per-alloc scan cost grows ~10×. **Total cost grows ~100×, hence the
81 s for 10k rows.**

## What auto-par-fuse did

`(auto-explain (->> lines (filter <not-empty>) (map parse-line)
(reduce add-sample (transient {}))))` returns:

```clojure
(reduce add-sample (transient {})
  (sequence (comp (filter <not-empty>) (map parse-line)) lines))
```

A clean fused-sequence shape. Phase 1 cost gate kept the pipeline
sequential because the seed size is unknown at compile time and
`parse-line`'s purity is `:unknown` (no purity-cache). Even with
parallel emission, each chunk worker would still hit the same
slab-allocator bottleneck per parsed tuple.

**Auto-par-fuse can't fix this case.** The slow op runs once per
element regardless of chunking.

## Two fix paths (in vs slab allocator)

### Cheaper fix — add a "next zeroed slot" cursor

`findZeroedSlot` currently scans linearly from a hint. Maintain a
per-page cursor in the page header that advances past returned
slots. When the cursor lands on a free slot, return it in O(1);
fall back to scan if the cursor is stale.

Same idea for `coalescAlloc`: the cursor that exists today
(`SLAB_HDR_ALLOC_CURSOR`) should advance not just on success but
also when it skips a non-free slot — turning the typical case
into O(1) amortized.

Estimated effort: **~50 LOC + careful concurrency review** (the
current scan handles `tryLock` failures; cursor variants must
handle them too without livelock).

### Deeper fix — per-class free-list

Maintain a singly-linked list of free descriptor indices per page.
Allocation pops the head; free pushes back on the head. Truly O(1).

Splits and coalesces still happen but operate on the free-list
node rather than scanning. Approximately doubles the bookkeeping
in the descriptor format.

Estimated effort: **~300 LOC + a focused test pass**, plus a
careful migration path so existing slabs on disk continue to
read correctly.

## What the auto-par-fuse work delivered (recap)

The pipeline rewrite is correct. For workloads where the **per-step
fn is pure and expensive** (image processing, matrix work, parsing
fixed-format records into typed-array stores, etc.), phases 1–7
deliver the parallel-by-default speedup the README promised. 1BRC
specifically hits a different bottleneck — vs's slab allocator —
which lives outside this scope.

The next leverage point on this benchmark is fixing `coalescAlloc` /
`_allocOverflow` to be O(1) amortized.

## Reproducer

```bash
node bench/1brc/generate.js --rows 1000 --output /tmp/1brc_1k.txt
vs bench/1brc/idiomatic_1brc.vs /tmp/1brc_1k.txt
# Pre-fix:  ms=~1700  pipe=~1700
# Post-fix: ms=~480   pipe=~450

node --prof /opt/node24/bin/vs /tmp/1brc_1k.txt
ls isolate-*-v8.log | head -1 | xargs node --prof-process
```

## Fix landed

The cheap fix from "Two fix paths" above shipped in
`src/vs/eve/thread_alloc.js`:

```diff
   _allocOverflow(sizeBytes) {
     const pages = this._myPages[OVERFLOW_CLASS];
-    for (let i = 0; i < pages.length; i++) this._drainReturnQueue(pages[i]);
-    for (let i = 0; i < pages.length; i++) {
+    let cursor = this._overflowPageCursor | 0;
+    if (cursor < 0 || cursor >= pages.length) cursor = 0;
+    for (let i = cursor; i < pages.length; i++) this._drainReturnQueue(pages[i]);
+    for (let i = cursor; i < pages.length; i++) {
       const offset = coalescAllocDirect(pages[i], sizeBytes);
-      if (offset >= 0) { /* ...return... */ }
+      if (offset >= 0) {
+        this._overflowPageCursor = i;
+        /* ...return... */
+      }
     }
```

Plus a cursor reset on cross-thread free in `_drainReturnQueue` so
foreign frees on a low-index page don't get permanently masked out.

### Measured impact (idiomatic_1brc.vs)

| Rows | Before    | After    | Speedup  |
| ---- | --------- | -------- | -------- |
| 1k   | 1741 ms   | 479 ms   | **3.6×** |
| 10k  | 81487 ms  | 4065 ms  | **20×**  |
| 100k | (~8000 s) | 55221 ms | (huge)   |

Scaling went from quadratic (1k→10k = 47×) to **near-linear**
(1k→100k = 100× data → 115× time). Output remains bit-identical to
reference.js at every scale.

### Why coalescAlloc-iteration counts dropped

Per-vector `coalescAlloc` instrumentation, 1000 vector literals:

|        | calls | total iters | avg iters/call |
| ------ | ----- | ----------- | -------------- |
| Before | 7,713 | 11,917,743  | **1545**       |
| After  | 1,354 | 20,054      | **15**         |

Pre-fix, every alloc rescanned every full page's descriptor table
looking for free space (and never finding any). Post-fix the cursor
stays past the full pages.

### What's still slow

The remaining 55s for 100k rows is no longer the slab allocator —
it's the persistent-map churn (`assoc!` on a transient with
persistent-map values for `:min :max :sum :count`). Earlier
microbench showed `1k assoc! transient with persistent-map values =
1324ms`, so 100k of those is ~130s — and we're seeing 55s because
phase-7 may also be parallelizing some of it. That's the next
leverage point but lives in a different layer (persistent-collection
runtime, not slab allocator).

A reasonable upper bound here: switch the inner stat record from a
persistent map to a `js/Object` literal or a `deftype` with
fixed-layout fields. That's a separate change, scoped outside
auto-par-fuse and outside the slab allocator.
