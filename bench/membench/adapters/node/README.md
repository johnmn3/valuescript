# Node adapter — heap delta (ESTIMATE)

**Quality: `estimate`, permanently.** Node 24 exposes no running allocation
total, so this adapter measures the retained-heap delta (`heapUsed + external`
from `process.memoryUsage()`) across a region, with `global.gc()` forced twice
before and after (`--expose-gc` required). It answers "how much more is
retained after this ran", never "how much was allocated".

## Conformance

- **Pattern 1 (anchor):** retain one `Uint8Array(64 MiB)` — backing store is
  exactly 67,108,864 bytes by construction. **Tolerance ±10%**, justified:
  per-object overhead is amortized to ~0 by the single huge allocation; the
  residual error is GC timing, external-accounting rounding, and fresh-process
  retained churn. An estimate adapter that cannot land inside ±10% on a
  known 64 MiB retention is not measuring anything.
- **Pattern 2 (blindness demo):** churn 200,000 small objects, retain none.
  The adapter must report ~0 retained bytes. This is run and logged on
  purpose: the blindness is part of the adapter's record.

`alloc_count` is always `null` — Node exposes no allocation counter on this
runtime. Any downstream table that prints a Node bytes/op figure from this
adapter must carry the ESTIMATE label and understand it as retained bytes.

Run: `./run-conformance.sh` (writes `evidence/conformance-node.txt`).
