# Pipeline benches

The measurements behind `docs/transducers-from-the-ground-up.md` §4 (Tables A, B and C). They were under `bench/xf/`
until the 2026-12-04 cleanup removed `bench/` (`ebbdac9e7`), and were restored here unchanged on 2026-12-11 for the
type-system plan's phase 0 (`docs/type-system/PLAN.md` §8 unit 0) and unit 5 (fused pipelines), which is graded
against them.

Run one with the user's path:

```
bin/vs run test/perf/pipelines/xf_bench.vs
```

Each `ROW` line gives the variant, n, its result, wall ms and the `vs.memstat` lap (allocated, freed, kept, pages).
Receipts: `docs/receipts/2026-12-11-type-system-phase0/`.
