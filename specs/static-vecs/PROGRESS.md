# Static binding vectors (SBV): progress (box, 2026-11-24, updated 1:25 PM ET on grok/static-binding-vecs-z)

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

## Appendix (2026-11-24, Muse SBV seat): item-1 re-verification of the -z port, and the zipmap_big verdict

### The port (eab923d9ca = integration tip 6d7de39c9f78 + the two SBV commits) re-verified

Provenance: worktree of the port branch; fast-loop session in the tip's dev image (builder a1e26109de831770,
wasmtime 45.0.1, wabt 1.0.39 on PATH). The SBV analyzer presented from source: 1,171 forms, zero E rows;
session harvest reads `records.py check` stale 0 · doubled 0 (15,306 definitions). Base arm = the tip's
shipped pair (bin/vs run), SBV arm = the session with the SBV analyzer loaded (all probes + the test file
ran with SES E=0, rc=0 across 11 requests).

- b_cases (36 escape cases): base output byte-identical to the committed b_cases.base.out.
- f_fn: 11 case lines byte-identical to f_fn.base.out; CNT-100k allocs 432,654 · r 300000 on the tip base
  (the old base.out's 586,267 was the pair-13-lineage builder; the tip base is leaner).
- a_loop allocs/100k on the tip base: loop-vec 533,604 · let-vec 568,708 (old-base claims 779,640 /
  691,905; SBV claims 203 / 202 — the SBV-arm counts ride on the session, whose protocol ships no eval
  values as text; the differential is asserted in-guest in the follow-up session and is the one number
  still owed from this seat).
- d_rowstats on NK1 v500k, tip base: ROWSTATS [-486 698 88365110 500000] · allocs 5,988,183
  (old base 6,094,259; SBV claim 4,598,352, same status as a_loop above).
- Test file on the shipped pair: `bin/vs test sbv_static_binding_vecs` files=1 pass=1 fail=0.
- Vanilla (specimen byte-identical; run on J, 4 cores, builder a1e26109 = the tip's shipped builder):
  NK1 hashes = cfast at all four rows — v500k 9259dd6c5f124c92 @1w/@4w, m5 4ca733e3dfa80073 @1w/@4w.
  SBV's rewrite cannot fire on the specimen (no let/loop site where a vector pattern meets a literal
  vector; grep-verified), so these are the SBV rows as well. The pinned input set is on neither box;
  NK1 provenance stands (inputs e1c7fc01… / d425d2ec…).

### The probe-pair route is blocked at the tip — a tip defect, reconciled on two boxes

`linkstream` + `byform-link` on the pristine integration tip fails the template build:
`bake: kernel.hm_cur_init not a kernel export` (RUN-TRIP form 351). Re-derived on the local box and on J
(ssh john@j.slaa.us, fresh clone, identical pin and tools): identical failure. Root cause:
program_runtime.vs imports kernel/hm_cur_init (hamt.vs, lane D3 2026-11-23); hamt.vs has no records in
the tree and the shipped kernel.wasm does not export it — the tip's kernel is one rebuild behind its
kernel-port sources. Not an SBV defect; the kernel leg belongs to the stream-1 landing.

### Museum exhibit zipmap_big — the unreachable at 500k, localized (no fix designed)

Provenance: main @ b14aafbcf9 (contains all four -z branches and the museum), builder a1e26109de831770,
wasmtime 45.0.1, wabt 1.0.39; reproduced via bench/museum/run.sh on the local box and on J.

- CONFIRMED: n=50,000 passes with the baseline's exact hash (6095f601e10e781b) and allocs (821,430);
  n=500,000 traps rc=134 (wasm `unreachable`), empty output. Exhibit threshold exactly n=190,687
  (190,686 passes) for range-built lists.
- It is the KERNEL zipmap (`zipmap_o` in src/vs/kernel/wasm/program_runtime.vs; `zipmap` there is the
  map-literal / program zipmap), not clojure.core's zipmap and not into/transient assoc: a hand-rolled
  `(assoc! m i i)` transient loop passes at 500,000, and a persistent `(into {} (map …) (range …))`
  build passes at 500,000. Not a stack/recursion limit: count / nth / last / into over the same
  500,000-element list all pass; every loop involved is iterative. Trap is inside the build
  (a phase-marked variant never printed its post-build marker).
- Discrimination: zipmap over two vectors passes at 500,000; either side a kernel LIST (from `range`
  or `apply list`) traps; shifted keys (1,000,000…) trap (not key-specific); string keys trap;
  `(set (range 500000))` passes — same items_vec conversion, same pg_hm_assoc_off, same
  retire_tree_diff_free; `(apply hash-map (interleave …))` passes — same zipmap_o but lim=0.
  The lazy path (zipmap_lz) traps too. The one step every trapping arm takes and every passing arm
  lacks is `aord_w`, the array-map order bookkeeping zipmap_o / zipmap_lz call on every assoc at
  lim=8 (hash-map's lim=0 turns aord off at entry; setof never calls it). The threshold is
  construction-dependent (apply-built lists trap at ≤100,000), so the trigger is a size-dependent
  state in that bookkeeping / map-root order state across the array→hash promotion, not an entry-count
  constant. Trap backtrace (both boxes, host-linked module indices): funcs 3172 ← 3168 ← 3167 ←
  19190/19195 ← … — small kernel helpers with shape guards (eqz / ==32 unreachable arms).
- Lane switches: VS_SBV=0, VS_SBV=1, VS_ZH=0, VS_ZH=1 all trap rc=134 at n=500,000. Neither SBV's nor
  ZH's rewrite touches the failing path (it is kernel-side, below the analyzer). No fix designed,
  per the assignment; the fix belongs with whoever owns program_runtime.vs's aord bookkeeping.

## Museum claim (2026-11-24, measurement policy t90u)

The bar is the shape museum (bench/museum, catalog specs/museum/README.md): on one builder, with this lane's switch on
and off (`bench/museum/run.sh <tree> --sets lanes --workers "1 4"`), the claimed categories' allocation counts fall, no
other category's count rises, and every probe's hash matches refs.tsv. Times are information only (with load1).
Vanilla is brc_plain, one exhibit; the 113 / 30 ns/row targets are retired.

Claimed: **c01** (tuple entries only), **c09** literal tuples, **c13** (fannkuch's reduce tuple), **c15** (the pair in
iterate). Switch: VS_SBV.

Next gap claim: **c17 maps / records as loop state**. Analysis: scalar replacement of keyed state, SBV generalized
from vectors to maps and records (fields as slots when every use is a literal-key get / assoc / update and the map
does not escape), on LIN's proof that the state is single-use.

## Probe-pair verification on integration tip (2026-11-29, box)

Provenance: branch `grok/static-binding-vecs-z` merged with `origin/claude/zealous-lamport-t99phl` (`4298018f46`); probe pair built and landed (`valuescript.wasm` `f94ff879e19b41ba`, `valuescript-core.wasm` `76cae31273a470f8`, speed gate `48.23 s` vs `50.91 s`, ratio `0.95 <= 1.036`, PASS); `records.py check` `definitions 18660 · stale 0 · doubled 0 · untagged 0 · unpriced 0`.

1. **Tests & exact output parity:**
   - `sbv_static_binding_vecs_test.vs`: `files=1 pass=1 fail=0 walled=0` in both `VS_SBV=1` and `VS_SBV=0`.
   - `b_cases.vs` vs `b_cases.base.out`: byte-identical.
   - `f_fn.vs` values vs `f_fn.base.out`: exact match; `CNT-100k`: `VS_SBV=1` `164,281` allocs (`180 ms`) vs `VS_SBV=0` `433,211` allocs (`369 ms`).
   - `h_reduce.vs` values vs `h_reduce.base.out`: exact match; `REDUCE-1M`: `VS_SBV=1` `935,621` allocs (`842 ms`) vs `VS_SBV=0` `4,001,157` allocs (`4,499 ms`).
2. **Allocation A/B (`VS_SBV=1` vs `VS_SBV=0`, same probe pair):**
   - `a_loop.vs`: `loop-vec 793 / let-vec 791` allocs/100k (`2 ms / 2 ms` at 1M) vs `534,199 / 569,301` (`6,647 ms / 4,758 ms`).
   - `g1_particles.vs`: `1,159` allocs (`9 ms`) vs `21,640,078` (`11,504 ms`).
   - `g2_welford.vs`: `:loop 2,179,400 / :fn 1,534,480` allocs (`1,334 ms / 786 ms`) vs `2,579,403 / 2,468,937` (`3,081 ms / 1,914 ms`).
   - `d_rowstats.vs` (`v500k`): `4,319,947` allocs (`3,781 ms`) vs `5,754,414` (`9,507 ms`).
3. **Vanilla (`cfast` hashes: `m5` `1574a5dda1af652f...`, `v500k` `5876a4408aec023a...`):**
   - `vanilla_1brc_stream.vs` (`v500k`, `env -u VS_ROW VS_F6=0`): `1w` and `4w`, `VS_SBV=1` and `VS_SBV=0` all match `cfast` (`5876a4408aec023a...`). Note: on `m5.txt`, `vanilla_1brc_stream.vs` (`line-seq *in*`) traps with slab OOM in `prog-h-stream-lines -> lazy-seq*` on this tip regardless of `VS_SBV`/`VS_F6`.
   - `specs/fold-fix/probes/vanilla_stream.vs` (`m5`, `250000` chunk, `VS_ROW` unset): all 8 combinations (`VS_SBV=1/0` x `VS_F6` unset/`VS_F6=0` x `1w/4w`) match `cfast` (`1574a5dda1af652f...`), with `VS_SBV=1`: `def 1w fold-ms 55756 / 4w 20716`; `VS_F6=0 1w 37880 / 4w 30539` (box `load1` ~8-16, non-calm).
4. **Compile wall (`VS_COMPILE_CACHE=0`, `vanilla_stream.vs`):** `VS_SBV=1` `12,451 ms` vs `VS_SBV=0` `12,661 ms`.

## Finish pass (2026-11-29/30, box, same land)

Assertion counts on the landed pair (`VALUESCRIPT_PATH` = land `f94ff879e19b41ba`, `VS_ENGINE=wasmtime`):

- `VS_SBV=1`: `PASS vs/sbv_static_binding_vecs_test.vs (69 passed, 0 failed)`; `VS-TEST: files=1 pass=1 fail=0 walled=0` (24 s, 23:48 ET).
- `VS_SBV=0`: the same 69/69 (18 s). The file is 36 let/loop + 11 fn self-recur + 22 reduce-acc assertions.

`.base.out` rechecked from the saved probe outputs on this land: `b_cases` is byte-identical (773 B). `f_fn` and `h_reduce` value lines are byte-identical to their `.base.out` on both arms (only the `CNT-100k` / `REDUCE-1M` alloc/ms trailers differ).

`cfast` was re-run this turn on the same `v500k.txt` / `m5.txt`. File sha256s: v500k `5876a4408aec023a7a488ed982eedba967ede33c72595f4557aa01f1a6bdc9f3`, m5 `1574a5dda1af652f7dba98435f646bb06466565390fffe46ed4e12f71beb65cb`. Every saved vanilla map line from the 11-29 runs matches the corresponding cfast map.

Compile wall remeasured `00:13–00:14` ET with `VS_COMPILE_CACHE=0` `VS_F6=0` `VS_ENGINE=wasmtime`, still non-calm (`load1` 9.4 → 8.5): `VS_SBV=1` `11,355 ms` vs `VS_SBV=0` `10,153 ms`. The two `vanilla_stream.vs` artifacts are byte-identical (`sha256 0f2a9c51748b4c8b…`, 2,084,950 B; compile receipts `E 781 17851 0 0` match). SBV does not rewrite this specimen (the per-row vector escapes into the map).

Calm-gated timings were not retaken. The gate used this turn was `load1 <= 4.5` for three 20 s samples (relative to this box's idle around 3.3–3.8). A 25-minute wait (23:48–00:13 ET) never held that window: `load1` sat at 5–13 from concurrent W6/W7 and sister 1BRC work (low 4.88 once, then rose). The 11-29 fold-ms figures stay informational (`load1` ~8–16). Speed gate unchanged: `0.95` PASS on this land.
