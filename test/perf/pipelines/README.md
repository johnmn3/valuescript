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

`par_stop_bench.vs` is not one of those tables. It measures one policy of unit 5: whether a fused site whose reducing
fn stops early (`reduced`, `first`, `some`) is handed to the parallel engine (`docs/type-system/U5-fused-pipelines.md`
§8, PAR). One run holds each such site under both readings, so no switch is set:

```
bin/vs run --max-threads 4 test/perf/pipelines/par_stop_bench.vs
```

Each site has three rows: as written, `-split` (its reducing fn handed in by name, which the engine still splits) and
`-one` (the same site over a list, which the engine's run-time test sends down the one-thread arm). k is where the
site stops (0 the first element, n never). The `-one` rows run first and a `settle` row (a full pass) follows every
row that can stop early, because a split site that stops leaves its abandoned slices running. Its stage builds strings,
because the boxed arithmetic of its first version kept four cores busy and gained nothing from them, and no row laps
`vs.memstat`, because arming its tracking took part of the split's gain (both measured; the header has the rows). Its
header says how to read a run on a pair with and without unit 5; the shipped pair's rows are the receipt's §7.
