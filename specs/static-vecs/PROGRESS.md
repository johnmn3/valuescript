# Static binding vectors (SBV): progress (box, 2026-11-24 12:50 PM ET)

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
`vs-let-core` and `vs-loop`. `sbv-analyzer.patch` is the same diff against 4be2616de. The driver is `sbv-linux.sh`,
a scoped analyzer.vs mint on pair 13's landing (core_vars never minted).

## Landed (box, w = /workspace/jobs/vol/1brc/wsbv)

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

## What's left

1. **fn self-recur:** `(fn [[a b] x] … (recur [..] ..))` → read the param once on entry, then an SBV loop. Written
   (`pending/sbv_fn_block.vs`, a hook in vs-fn's `:else`), not landed. Its cases (f_fn.vs) are in the test file and
   pass on base.
2. **reduce fn accumulators:** lowering `(reduce (fn [[a b] x] …) [..] coll)` to a seq loop was measured on base and
   doesn't pay. Over 1M: reduce-vec 3,671 ms / 4.0M allocs; hand loop over seq 3,140 ms / 5.0M allocs. It needs the
   fold lowering (F1 sites, item 1) to carry slots instead.
3. **Map-entry values (vanilla's [min sum max count]):** these escape into the map. They need an unboxed value table
   or in-place reuse (item 4 territory).
4. **Not yet run:**
   - the whole `vs test` suite (≈80 min);
   - the user-macro fallback (the CLI can't load user macros);
   - calm-gate timings (load1 < 3).
