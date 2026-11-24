# Static binding vectors (SBV) — item 3 of John's t71u order (box, 2026-11-24)

Design: at a let or loop binding site, a literal vector under a vector pattern (no `&`, no `:as`) is never built. A let
binds one temp per element in order, then each pattern name from its temp. A destructuring loop runs over one slot
per pattern element, and every recur hands the elements over as separate values. The recurs are found by walking the
loop's tail positions (do/let/when*/if*/cond/case). The vector is materialized (the old path, unchanged) when the
pattern has `&`/`:as`, the init or a recur arg is not a literal, a recur literal is longer than the pattern, or a tail
holds a user macro or a recur inside a form the walk doesn't read. Source: `src/vs/analyzer.vs` (sbv-* before
`vs-let`; hooks in vs-let-core and vs-loop). sbv-analyzer.patch is the same diff, against 4be2616de.

## Measured (box; builder ef7d4a5d = pair 13 as the base)
- a_loop.vs 4-slot loop: 6,219 ms per 1M iterations, 779,640 allocs per 100k. let-destructure: 3,947 ms per 1M,
  691,905 allocs per 100k.
- The same two loops hand-lowered to scalars (the shape SBV emits): 2 ms per 1M, 203 / 202 allocs per 100k.
- d_rowstats.vs (v500k, [min max sum count] as loop state): 6,094,259 allocs, fold 5,176 ms.
- b_cases.vs (36 escape and semantics cases) base output: b_cases.base.out.

## Status
- Try 1 (builder f591fc84, landed, speed gate 0.98): the SBV path tripped at compile, `X … rem` (the analyzer image
  doesn't resolve clojure.core/rem).
- Try 2 (builder d1be0c90, landed, speed gate 1.00): it tripped the same way, `X … quot`.
- Two failures the same way, so stopped. The fix is in this commit: no core arithmetic in the sbv-* forms (bit-and
  masks; the pair index is carried as a loop variable). It has not been landed or run yet.
