# Rust adapter — counting global allocator (exact)

**Quality: `exact`** — a `GlobalAlloc` wrapper over `std::alloc::System`
counts every allocation's **requested** layout size at the allocator
seam (the pattern of divan's `AllocProfiler` and the `alloc_tracker`
crate; hand-rolled here in pure `std` so the adapter builds offline
with **zero crates** — no crates.io reachability assumption).

Semantics, deliberately identical to the C adapter's interposer:
`alloc_bytes` = sum of requested sizes with **realloc counting growth
only** (an explicit `realloc` override; the trait default would count
a fresh alloc + free), `alloc_count` = allocation calls, `live_bytes`
= requested bytes not yet deallocated. `alloc_zeroed` routes through
`alloc` by default and is counted once.

## Conformance (`run-conformance.sh` → `evidence/conformance-rust.txt`)

- **Pattern A**: `Vec<[u64; 2]>` to exactly 1,000,000 elements after
  `with_capacity` — one backing allocation of exactly **16,000,000 B**,
  retained. Predicted live delta 16,000,000 B.
- **Pattern B**: 100,000 `Box<[u64; 2]>` retained in a pre-sized `Vec` —
  predicted live delta **2,400,000 B** (boxes 1,600,000 + pointer array
  800,000), alloc-count delta **100,001**.

Tolerance: bytes ±1%, count ±10 — the runtime may interleave small
bookkeeping allocations inside a measurement window (same justification
as the Go adapter's count tolerance).

## DHAT validation (`run-dhat-rust.sh` → `evidence/dhat-rust.txt`)

Pattern A reruns under `valgrind --tool=dhat`; DHAT's whole-process
total is compared to the pattern's 16,000,000 B with a ±2% bar (DHAT
also counts Rust runtime and loader allocations; the delta is reported
in the evidence file, not hidden).

Run: `./run-conformance.sh`, `./run-dhat-rust.sh`.
