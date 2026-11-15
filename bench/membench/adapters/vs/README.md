# VS adapter — vs.memstat bench driver (exact) — the flagship

**Quality: `exact`** — the only adapter whose subject and whose
measuring instrument live in the same runtime. `memstat_driver.vs` is a
compiled VS program that measures itself with `vs.memstat`:

- `lap!` at phase boundaries → per-class blocks allocated/freed since
  the last lap (the kernel's own alloc tracking, classes 0–14 counted,
  class 15 carried as its census's net byte change);
- `lap-bytes` → the lap as bytes, from the class census;
- `snapshot` → the live census (live blocks per class), printed as
  `SNAPSHOT` lines via `vs.memstat/json` for the runner to capture.

Each case prints one interim-contract record: `alloc_bytes` /
`alloc_count` from the lap, `live_bytes` from the census delta across
the build.

## Vehicle

Compile with the **worktree's own toolchain** (`node vs/bin/vs compile`
from the repo root — the recipe in `vs/bench/memcost/opcost.vs`'s
header), run under `wasmtime -W threads=y -W shared-memory=y
-W exceptions=y`. Vehicle finding, found by this lane: the same driver
compiled by this box's installed `vs` (anchored to a different
checkout) RUN-TRIPs at `vs.core/rt-class-block-size` form 1 — the
kernel receipt functions are unreachable in that vehicle's pair —
while the worktree-compiled program runs clean. A vehicle defect, not
a tree defect; the adapter standardizes on the worktree vehicle.

## Conformance (`run-conformance.sh` → `evidence/conformance-vs.txt`)

Predicted from the class census (`block-sizes` on this tree:
class 14 = 10,240 B, class 3 = 32 B — both printed in the evidence):

- **Case A** `(vec (repeat 100000 7))` — the value is a cached small
  int, so the retained bytes are exactly the persistent-vector trie:
  32-way nodes are class-14 blocks; 3,125 leaves + 98 + 4 + root =
  3,228 nodes → **predicted 33,054,720 B**, tolerance ±0.5% (50 bp).
  Measured live delta **33,151,680 B (error 29 bp)**; class-14 delta
  3,233 blocks (+5 over the pure trie = the driver's own in-window
  bookkeeping vectors). Lap: 155,427,664 B allocated / 120,731,392 B
  freed — the transient build churns ~4.7× the retained bytes and the
  retire machinery reclaims the churn inside the window.
- **Case B** `(vec (range 100000))` — the trie plus one class-3 block
  (32 B) per uncached int. Prediction assumed the 0..4095 box cache
  serves 4,096 values → 95,904 int blocks, **predicted 36,123,648 B**,
  tolerance ±1% (100 bp). Measured live delta **36,345,312 B (error
  61 bp)** — inside tolerance, and the class delta refines the model:
  class-3 delta is **99,818 blocks**, i.e. range-built ints are ~99.8%
  freshly boxed (only ~182 cache hits, not 4,096): the box cache serves
  constant/call-site paths, not `range`'s arithmetic path. Recorded
  here as a refinement of the boxing census's cache claim, with the
  per-class deltas in the evidence for re-derivation.

Verdict anchors on the **live census delta** (retained bytes), with the
lap's allocated bytes required to cover it — both cases PASS.
