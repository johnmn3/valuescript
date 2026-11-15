# Go adapter — runtime/metrics (exact)

**Quality: `exact`.** The adapter (`adapter.go`) reads the Go runtime's own
allocator counters via `runtime/metrics`: `/gc/heap/allocs:bytes`,
`/gc/heap/allocs:objects`, `/gc/heap/frees:*`, `/gc/heap/live:bytes`, plus
whichever GC pause keys exist on the running Go version (names changed
across versions; the adapter probes and reports the ones found). Sample
buffers are built once and reused so measuring allocates almost nothing.
A `testing.B` benchmark (`adapter_bench_test.go`) provides the same
pattern's B/op + allocs/op as an independent second shape.

## Conformance (`cmd/conformance`)

- **Pattern A:** retain `[]struct{a, b int64}` of 1,000,000 — one backing
  array of exactly 16,000,000 bytes. **Byte tolerance ±1%**: the counter is
  allocator-exact; the only error is bounded harness allocation between the
  two reads (buffers preallocated in the adapter, pattern allocates nothing
  else). Live-bytes delta tolerance ±5% (runtime estimate, moves with GC
  bookkeeping).
- **Pattern B:** 100,000 individual `new(rec)` retained — objects delta
  must be 100,000 ± 10, bytes delta 1,600,000 ± 1%.

**Protocol note (found by conformance, now part of the adapter):**
small-object alloc counts live in per-P cache stats and flush lazily. A
closing read taken immediately after a burst of small allocations
under-counts (first conformance run missed 172 of 100,000 objects —
exactly 172 × 16 bytes). The rule: settle with `runtime.GC()` before the
closing read when the region ends in small allocations and the objects
are retained. Large allocations count immediately.

Run: `./run-conformance.sh` (writes `evidence/conformance-go.txt`,
including the `testing.B` line).
