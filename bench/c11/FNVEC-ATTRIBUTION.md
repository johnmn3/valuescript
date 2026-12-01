# C11 follow-on: mapcat over a named fn that returns a fresh vector — attribution (no fix)

Coordinator 8:00 AM ET 2026-11-30: "the scoreboard's remaining mapcat cost is the fn's own vector (5.68 allocs per
element). Measure whether a mapcat fn returning a fresh vector can be fused without building it, and post the
attribution only."

Pair afc0a7adadce44cd (claude/perf-mapcat-c11 @ 11fbadbc80, the indexed inner), box grok-bot-vm-524857728,
`TMPDIR=/home/box/tmp-c11 VS_PAR=0 VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 VALUESCRIPT_PATH=<pair>
bin/vs run bench/c11/mapcat_fnvec_attr.vs 100000 5`, 8:10 AM ET, load 8.3 (1-min). One process; the allocation counts
are exact counts (vs.core/start-alloc-tracking), not timings, and repeat to the 5th digit across runs.

## The row: `(reduce + 0 (mapcat g (range n)))`, `(defn g [x] [x (inc x)])` — 5.684 allocs an input element

| site | class | allocs/el | evidence (row difference) |
|---|---|---|---|
| g's vector literal: kernel VEC root node | 576 B | 1.000 | a2-call-g − a0-loop (2.0 × 576); same as l2-lit (the literal inline) |
| g's vector literal: its leaf / tail array | 576 B | 1.000 | (the 1,152-B small vector is root + leaf) |
| boxed elements stored into the vector | 32 B | 0.689 | a2 − a0; same 0.689 in l2-lit; the share of x / (inc x) outside the immediate range at n = 100k |
| the fused walk's `(nth c i)`, one box per element read | 32 B | 2.000 | a4-nth0 − a3 = 1.0, a5-nth0+1 − a4 = 1.0 (+0.996 x 32) |
| a 128-B block, one an input element, only when a live vector is read by nth inside the inner counted loop | 128 B | 1.000 | a6-idx-walk 1.000 vs a5 (nth outside a loop) 0.345; b1 (same nested loop, no vector) 0.00002; b2 (literal vector + nested nth loop) 1.000 |
| the call of g itself | — | 0 | a1-call-h − a0 = 0 (a linked defn call, no closure, no args array) |
| g as a closure | — | 0 | a defn; no per-element fn object |
| vector? / count in the fused guard | 64 B | 0.00005 | the hand forms pay 1.0 x 64 (a3), the fused dual walk does not |
| **total** | | **5.684** | row-g 5.68443 (2.684 x 32, 1.000 x 128, 2.000 x 576) |

Every line but the call is caused by the vector existing: with the vector gone there is nothing to box into it, nothing
to nth out of it, and no 128-B block. The hand-written see-through (s0: g's body with x bound, its two elements bound in
order, summed) is **0.00004 allocs/el, 1.36 ns/el** against row-g's **5.684, 5,315 ns/el** — and the literal row the
C11 fix already fuses (row-lit, `(mapcat (fn [x] [x (inc x)]) …)`) is 0.0003, 5.11 ns. So fusing a named fn's vector
saves all 5.68 allocs and ~5.3 µs an element (about 1,000x at this row), i.e. it would make row-g identical to row-lit.

## Fn shapes today (bench/c11/mapcat_fn_shapes.vs, same pair, n = 100k)

| shape | allocs/el | path |
|---|---|---|
| `(fn [x] [x (inc x)])` literal | 0.0003 | -f1-mc-lit (C11 literal inner) |
| `(defn g [x] [x (inc x)])`, `(mapcat g …)` | 5.684 | -f1-mc-dual-walk, vector arm (this attribution) |
| `(fn [x] (let [y (inc x)] [x y]))` let tail | 5.684 | dual walk: -f1-mc-lit takes only a body that IS the vector |
| `(fn [x] (vector x (inc x)))` / `#(vector % (inc %))` | 6.682 | dual walk; `vector` is a call, not a literal (+1.0 x 64 over row-g) |
| `(let [g (fn [x] [x (inc x)])] (mapcat g …))` local fn | **87.64** | NOT fused at all: F1 does not take a mapcat whose fn is a local bound to a fn literal — the unfused lazy mapcat. Larger than row 7's before; a separate finding. |

## Feasibility: can the analyzer see through g so its elements are bound without building it?

Yes, and most of the machinery exists. macros.vs already has the **F5 splice** (O6.2, "the last stage spliced into the
row", macros.vs ~7488–7600: -agg-splice-tails-ok?, -agg-splice-forbidden?, -agg-splice-scope-ok?, -agg-splice-barrier?,
the guard in agg-emit-site): for a P1 site whose last stage is `(map g …)` it moves g's defn body into the site so g's
`[e0 e1]` is never built, with an admission and a runtime guard built for exactly the meaning question. The C11 literal
inner (-f1-mc-lit / -f1-mc-lit-walk) already turns a literal `(fn [p] [e0 … e7])` into bound elements and a counted
pick. The fix is the join: at the unit walk (agg-walk-form, which runs before analysis and holds the unit's noted defs,
verdicts and the agg-shifts / mark-epoch record), rewrite `(mapcat g coll)` to
`(if <g's var is still g's capture def> (mapcat (fn [p] <g's body>) coll) (mapcat g coll))` when g is admitted; F1 then
takes the then-arm through -f1-mc-lit unchanged, and the else-arm is today's call (which now gets the indexed dual walk).
No new escape analysis: the vector is a tail value of a pure body that the walk consumes element-wise, so substitution
alone removes it.

Shapes that would qualify (the F5 admission, reused):
- g is a `defn` (or `(def g (fn …))`) of **this unit**, single arity, ONE plain param (no `&`, no destructuring), noted
  `"pure"`, not `:dynamic`, not twice-defined, not a macro, no `^long`/`^double` prim hint on the param or return.
- g's body is a vector literal of 1–8 elements (what -f1-mc-lit takes). With -f1-mc-lit extended to F5's tail walk
  (let / let* / if-with-else / do down to vector tails), the let-tail shape qualifies too; if arms of different lengths
  need the per-arm count (the counted pick already carries m; it would become per-arm) — second step.
- No recur / loop / fn / letfn / try in the body (-agg-splice-forbidden?), every free symbol keeps its meaning at the
  site (-agg-splice-scope-ok?: not a site local, not a later def, not a unit macro, no meaning shift after g).
- Escape: none to analyze — g's vector is returned to the walk only; any other use of g (passing g elsewhere, calling it
  directly) is untouched because only the mapcat site is rewritten; g keeps its defn.

Shapes that would NOT qualify, and stay on the indexed dual walk (5.68): multi-arity or variadic g; g in another
namespace / unit (no noted body; would need the cross-unit body record); g whose body returns `(vector …)` /
`(conj [] …)` / `(into [] …)` (a call — could be added by treating `(clojure.core/vector e…)` with core `vector`
unshadowed as a literal: same 1–8 rule); g returning a vector it got from elsewhere (a param, a closed-over value, a
lookup) — that vector already exists, so there is nothing to save but the nth boxes; a with-redefs-marked g (refused
outright, F5 clause F1).

Local fn `(let [g (fn …)] (mapcat g …))`: today not fused at all (87.6). Two separate steps: (a) F1 should take the
site with g as an opaque local fn (→ the dual walk, ~5.7); (b) when the local is bound once to a pure fn literal, is
never rebound (locals are immutable) and does not escape the let, the analyzer can substitute the literal at the site
(the cross-binding inlining at analyzer.vs ~6995 is the existing pattern) → -f1-mc-lit, ~0. A local needs no runtime
guard: it cannot be redefined.

Redefs safety: compile-time with-redefs marks refuse (barrier clause F1, the c0ed2a39 measurement in
agg_stage_splice_test.vs); runtime moves of g's var (a later `def`, alter-var-root, a with-redefs analyzed in another
unit) go to the guard's else-arm, which calls g through the walk exactly as today — so a redef is honoured per site
execution. The guard costs one var read and one identical? per site execution (not per element).

What it saves: on row-g all 5.684 allocs/el → ~0.0003 and 5,315 → ~5 ns/el (row-lit's numbers; the see-through by
hand is 1.36 ns, 0.00004). On the scoreboard row it is the difference between mapcat-g-sum 4,990 ns (3-process AFTER of
d4c0ed7fed) and the literal rows' 4.96. Estimated size: the agg-walk rewrite (~60 lines reusing the F5 predicates with
the 2-element rule widened to 1–8) plus a test like agg_stage_splice_test's redef rows. Not started (attribution only).

Probe rows (mapcat_fnvec_attr.vs, VS_PAR=0, n = 100k, ns/el one process, allocs/el):
a0-loop 1.21 · 0.00004; a1-call-h 1.07 · 0.00004; a2-call-g 1,122 · 2.689; a3-vector?+count 2,638 · 3.689;
a4-nth0 2,765 · 4.686; a5-nth0+1 3,708 · 6.029; a6-idx-walk 5,460 · 6.684; l2-lit 1,496 · 2.689; l5-lit-nth 3,056 ·
6.029; s0-see-through 1.36 · 0.00004; row-g 5,315 · 5.684; row-lit 5.11 · 0.0003. p128 rows (scratch, same pair):
b1-nested-loop 0.00004, b2-lit-idx 6.684 (1.000 x 128), b3-lit-nth-nested+ 6.029 (0.345 x 128).
