# Static binding vectors (SBV): progress (box, 2026-11-24, updated 2:10 PM ET on grok/static-binding-vecs-z)

Item 3 of John's t71u order: don't allocate vectors for literal vectors at binding sites.

## Design

When a literal vector meets a vector pattern at a let or loop binding site (no `&`, no `:as`), the vector is never
built. A let binds one temp per element in order, then each pattern name from its temp. A destructuring loop like
`(loop [[a b c d] [..] …] … (recur [p q r s] …))` runs over one slot per element, and every recur passes the elements
as separate values. The compiler finds those recurs by walking the loop's tail positions (do, let, when*, if*, cond,
case). It keeps the old path, building the real vector, if:

- the pattern has `&` or `:as`;
- the init or a recur argument isn't a literal;
- a recur literal is longer than the pattern;
- a tail holds a user macro, or a recur inside a form the walk doesn't read.

Clojure's order holds: every element evaluates before any name binds, a short literal binds nil past its end, and
extra elements still evaluate. Source: the `sbv-*` forms in `src/vs/analyzer.vs` (before `vs-let`), hooked into
`vs-let-core`, `vs-loop`, `vs-fn` (`:else`) and `vs-analyze-list` (`reduce`). `VS_SBV=0` turns every rewrite off
(read once, like `f5-on?`; listed in GUEST_SWITCHES). The old own-pair driver (`sbv-linux.sh`) and the stale patch
were removed: landings go through stream 1.

**fn self-recur (new on -z, not landed):** a fn arity whose params are vector patterns (no `&`, `:as`, metadata)
and whose body recurs: `(fn [[a b] x] … (recur [p q] y))` becomes `(fn [t x] (let [[a b] t] (loop [[a b] [a b] x x]
…)))` (gensyms in the real form), so the SBV loop rewrite carries the state in slots. Only the entry vector is read.

**reduce accumulators (new on -z, not landed):** `(reduce (fn [P X] …) [i…] c)` with P a vector pattern of the
init's width and every tail an exact-width literal (walk: do/let/if/cond with `:else`/case with default) becomes:
evaluate `i…` then `c` (Clojure's order); if `c` is a vector, an index loop with SBV slots and `(nth c k)`, returning
`[g…]` once; otherwise the original `clojure.core/reduce` over `(vector i…)`. A tail that isn't a literal of that
width (`when`, a width change, nil, `reduced`) keeps the old form unchanged. The 1M probe showed a seq loop doesn't
pay but the vector? index loop does (below).

## Port to claude/zealous-lamport-t99phl (t78u)

`grok/static-binding-vecs-z` = 6d7de39c9f7 + cherry-picks of cf5f7b4b3ae (SBV let/loop) and f1a1f163aa1 (progress
report), no conflicts, no 1brc commits needed, no records/. Then on -z: dprint of this file, VS_SBV, fn self-recur,
reduce accumulators, probes g1/g2/h, test file 47 → 67 assertions.

## Landed earlier on the old branch (box pairs, before t78u)

- **Try 1:** builder f591fc84 (speed gate 0.98). The new code tripped at compile with `X … rem`: the analyzer image
  doesn't resolve clojure.core/rem.
- **Try 2:** builder d1be0c90 (speed gate 1.00). It tripped the same way with `X … quot`.
- **Try 3 (current):** builder **f866333bbc50f1c5**, core 62f0fe1d3f61f675, kernel 533eb891, runtime 7173432c,
  speed gate 5.53 s vs 5.57 s (0.99) PASS. Fix: no core arithmetic in the sbv-* forms (bit-and masks; the pair index
  is carried as a loop variable).

## Measured (base = pair 13 builder ef7d4a5d)

The box was loaded the whole time (load1 5–9), above the calm gate (load1 < 3). The ms figures are informational, not
bars. Allocation counts and hashes don't depend on load.

| probe                                                | base                                                 | SBV f866333b                                        |
| ---------------------------------------------------- | ---------------------------------------------------- | --------------------------------------------------- |
| a_loop: 4-slot vector loop state, 1M iterations      | 6,219 ms; 779,640 allocs per 100k                    | 2 ms; 203 allocs per 100k                           |
| a_loop: let-destructure of a literal, 1M             | 3,947 ms; 691,905 allocs per 100k                    | 2 ms; 202 allocs per 100k                           |
| d_rowstats: v500k, [min max sum count] as loop state | 6,094,259 allocs (12.2 per row); 5,036 ms (load1 ~9) | 4,598,352 allocs (9.2 per row); 3,011 ms (load1 ~9) |

The remaining d_rowstats allocations are the parse's substrings and boxed numbers.

**Correctness:**

- b_cases.vs (36 semantics and escape cases): SBV output is byte-identical to base.
- test/vs/sbv_static_binding_vecs_test.vs (47 assertions, expected values from base): 47/47 on ef7d4a5d and 47/47
  on f866333b.
- Consumer battery (pair7-battery-linux.sh) on f866333b: 18/26. Every row matches pair 12's battery line for line
  (same 8 known non-passes: fold_par-original 6 with-redefs rows, agg_splice_barrier-original {:tag long},
  pscr_cce_probe, pscr_agg-removals, file_range 37/1, file_range_row14, canonical_form 66/17, ctime-v4).

**Plain specs/fold-fix/probes/vanilla_stream.vs on f866333b (hashes = cfast at every row):**

| row      | ns/row           | hash             | load1 |
| -------- | ---------------- | ---------------- | ----- |
| v500k 1w | 1,422            | 0dbaefdd9d9be356 | 8.91  |
| v500k 4w | 290              | 0dbaefdd9d9be356 | 8.91  |
| m5 1w    | 50 (fold 143 ms) | 3499125e058dcd12 | 8.91  |
| m5 4w    | 49 (fold 119 ms) | 3499125e058dcd12 | 8.91  |

The fold arms ROW (2 `__row-run`), as on pair 13. SBV doesn't touch vanilla's per-row vector: it is stored in the
map (it escapes).

## Generality probes (non-1BRC; base ef7d4a5d vs f866333b, outputs identical)

| probe                                       | base                         | SBV let/loop (f866333b)      |
| ------------------------------------------- | ---------------------------- | ---------------------------- |
| g1_particles: 2-D particle [x y vx vy] loop | 21,639,530 allocs; 11,888 ms | 611 allocs; 9 ms             |
| g2_welford: [n mean m2] loop                | 2,797,959 allocs             | 2,397,956 allocs             |
| g2_welford: [n mean m2] fn self-recur       | 2,791,828 allocs             | unchanged (needs -z landing) |
| h_reduce: [min max] reduce over a 1M vector | 4,000,612 allocs; 3,836 ms   | needs -z landing             |

Hand-lowered reduce on base (the shape the rewrite emits): 995,916 allocs / 695 ms vs reduce 4,000,019 / 3,709 ms
(load1 9.3). The remaining ~1 alloc per element is the boxed number from `nth`.

## Needs a stream 1 (CP20) landing

analyzer.vs (scoped mint; core_vars untouched). Verify after landing, on one builder:

1. `test/vs/sbv_static_binding_vecs_test.vs` 67/67 (67/67 on base ef7d4a5d); b_cases, f_fn, h_reduce outputs
   byte-identical to their `.base.out`.
2. `VS_SBV=0` vs `1`: a_loop, d_rowstats, g1, g2, h_reduce allocations (allocations first).
3. vanilla_stream m5 / v500k at 1w / 4w = cfast with VS_ROW unset and VS_F6=0.
4. Timings only at load1 < 3; speed gate ≤ 1.034; compile time.

## What's left

1. **fn self-recur and reduce:** written on -z, statically checked (parens, heads already used by the analyzer, ≤8
   params, no rem/quot), not compiled into a builder yet: waiting on the landing above.
2. **Map-entry values (vanilla's [min sum max count]):** these escape into the map. In-place reuse is the zero-heap
   lane's (grok/zero-heap: reduce with an empty-collection init → transient update, VS_ZH). SBV's reduce needs a
   non-empty literal init with a destructured accumulator, so the two rewrites don't overlap. Not duplicated here.
3. **Not yet run:**
   - the whole `vs test` suite (≈80 min);
   - the user-macro fallback (the CLI can't load user macros);
   - calm-gate timings (load1 < 3).
