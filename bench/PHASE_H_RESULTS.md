# Plan #23 Phase H — knc vs eve collection perf

Run: `bash bench/run_phase_h_bench.sh [iters]` (default 800).
Source: `bench/phase_h_knc_bench.mjs` — same Clojure-level ops under the
VS_WASM_RUNTIME flag (knc / kernel-native) vs flag-off (eve / js).

## Snapshot (iter=800, 2026-06-09; ns/op, ratio = knc ÷ eve)

| workload                | eve ns/op | knc ns/op | ratio | winner        |
| ----------------------- | --------: | --------: | ----: | ------------- |
| map assoc (update m100) |   393,008 |   169,587 |  0.43 | knc ~2.3×     |
| map assoc (grow m100)   |   388,597 |   165,630 |  0.43 | knc ~2.3×     |
| map dissoc (m100)       |   377,740 |     8,943 |  0.02 | knc ~42×      |
| map get (hit, m100)     |    19,829 |    10,946 |  0.55 | knc ~1.8×     |
| map contains? (m100)    |    27,211 |    20,051 |  0.74 | knc ~1.35×    |
| into vec (10 from seq)  |   524,982 |   378,384 |  0.72 | knc ~1.4×     |
| map count (m100)        |       838 |     1,410 |  1.68 | eve (cached)  |
| vec count (v100)        |       618 |     1,056 |  1.71 | eve (cached)  |
| set contains? (s100)    |    12,408 |    72,979 |  5.88 | eve           |

(Some write workloads show TRAP at small iters — see caveat below; the
numbers above are from runs where that workload completed.)

## Takeaways

- **knc wins the hot write/read path**: assoc ~2.3×, dissoc ~40×+ (eve
  dissoc is pathologically slow), get ~1.8×, contains? ~1.35×. Good
  evidence the kernel-native path is worth cutting over to.
- **`count` is slower on knc** (~1.7×): eve caches the count in the root
  block; knc walks. Cheap to fix later (cache count in the knc root).
- **`set contains?` is slower on knc** (~5.9×): worth a look before
  cutover, but not a correctness issue.

## CAVEAT — the cutover gate is the allocator, not correctness

Conformance is 88/0 under the flag (correctness is fine). The blocker for
making knc the DEFAULT under sustained load is the **kernel bump-allocator
never frees** (`Slab.free` throws; the design is "bump + kernel-internal
reuse"). Every assoc/conj/dissoc allocates a new persistent collection, and
even reads allocate a transient marshaled key (`toKey`). Under a tight loop
the slab fills and the next allocating call traps (`RuntimeError:
unreachable` in `runtime_keys`/alloc). This is a known kernel limitation,
ORTHOGONAL to Phase H — but it must be addressed (block reuse / GC, or a
scoped arena for transient marshaling) before Stage P flips knc on by
default for long-running workloads.
