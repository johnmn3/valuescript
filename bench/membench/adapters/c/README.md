# C adapter — counting allocator via LD_PRELOAD interposition (exact)

**Quality: `exact`.** `count_alloc.c` builds to `count_alloc.so`; preload it
and it interposes `malloc`/`calloc`/`realloc`/`free` (plus the aligned and
strdup family) and counts **requested** bytes: `requested` sums the sizes
programs ask for (realloc adds only growth), `live` tracks the requested
sizes of blocks currently alive via a static pointer→size table, and
`alloc_count` counts allocation events. The hooks never allocate
themselves (static open-addressing table, atomic counters), so there is
no recursion; a bootstrap arena serves `calloc` during `dlsym` setup and
is not counted. The measured program reads counters through
`mb_reset()`/`mb_counts()` (dlsym).

Counting is process-global with relaxed atomics but the size table is not
locked: the adapter is specified for single-threaded measured regions
(multi-threaded regions are Lane A's runner problem — run one measured
thread or accept racy live figures; requested/count stay correct under
atomics, live may drift under concurrent free/alloc of the same slot).

## Conformance (`pattern.c`)

Warm up stdio, `mb_reset()`, then exactly 1,000 × `malloc(4096)` and a
free of 250. Predicted: requested 4,096,000 B, live 4,096,000 → 3,072,000 B,
count 1,000. **Tolerance ±0.1% bytes, ±2 count** — interposition sees every
call, so the band exists only for a possible one-off lazy libc allocation
inside the window on other libc builds; on this box the expectation is
exact equality.

DHAT validation of a subset is run separately when valgrind is available
(see `evidence/`); DHAT reports its own totals for the same pattern and
the two are compared in the lane report — DHAT is a witness, not the
adapter.

Run: `./run-conformance.sh` (writes `evidence/conformance-c.txt`).
