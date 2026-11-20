# c-speed Unit 1 — the written change list (rule 22)

*Written 2026-11-06 (ET) over the WIP snapshots 86fd3e5341..1b4df8592b plus this change. Unit 1 is not built: nothing below
has run on a pair. This file is the frozen list the probe pair must carry; an item found after the probe pair starts is a
new unit, not a tweak. The plan's own list is PLAN.md:624-639; this file adds what Unit 0 (u0/RESULT.md) and the reviews
put on it since.*

## 1. The edits the build carries

Line numbers are at this change's tree.

| # | File:line | What | Tested by |
|---|---|---|---|
| 1 | vs/src/vs/macros.vs:3222 `auto-walk-fold` | F1: arms 1–3, arm 1 as a generated defn, base via `(long (vs.core/rt-addr leaf))` once at loop entry | fold_fusion_test; vanilla IDENTICAL; done-bar 1 |
| 2 | vs/src/vs/analyzer.vs:3824 `auto-walk-has?`; :3885 `f1-on?` (VS_F1) | F1: the shapes, the symbol-resolution check, the purity gate, the switch | fold_fusion_test ("a local named `map` is not rewritten") |
| 3 | vs/src/vs/core.vs:17194-17344 | LineRange `[leaf lo hi lim]`; `line-range?` :17242, `line-range-of` :17287, `bw-view` :17296, `line-range-reduce` :17308, `rt-text-bytes` :17273, `rt-indexed?` :17344 | line_range_seq_test |
| 4 | vs/src/vs/core.vs — the `line-range?` hooks in nine existing fns, **not on PLAN.md's list**: `vs-first` :1905 (hook :1937), `prog-h-pred-seq?` :6539, `prog-h-lzitems` :7129 (:7141), `prog--reduce--3` :7572 (:7590), `prog--reduce--2` :7601 (:7605), `char-count` :12898 (:12903), `prog-h-struct-print` :17175, `prog--count--1` :19899 | a LineRange reads as its lines on first / seq / reduce / count / print | line_range_seq_test |
| 5 | vs/src/vs/jit_wasm.vs:2165-2202 + backend.vs twins | the switches VS_F3a…VS_F3r and VS_RUNG=why (w5-f3-read-mask) | every rung test with each switch at 0 (leave-one-out) |
| 6 | jit_wasm.vs:9751-9791 (F3a, `w5-sc-elide?`); :16426 (F3b, `w5-hold-scalar-node?`); :5020 (F3c, `w5-store-spill?`), backend.vs `d-mmap-store` :1059; :5094 (F3d, `w5-emit-rung-minmax`, ops 65/66); :5137 (F3f, `w5-emit-rung-long-door`), backend.vs `d-rung-long-door` :910-916, and :3609 `w5-rung-nilfold?`; :5103 (F3h, op 67 THE LENGTH READ) | the rung rules | rung_scope_elide_test, rung_store_spill_test, rung_minmax_test, rung_door_long_test; rungsem.vs / b2sem.vs byte-identical |
| 7 | jit_wasm.vs:4646-4800 (F3r THE RANGE PROOF) — **partial**: no loop-carried cursor / accumulator rule (jit_wasm.vs:4657-4658 says so) | an overflow test removed only when overflow is impossible | rung_range_test |
| 8 | jit_wasm.vs:2227-2244 (`w5-rung-undemote-key` -7045, `w5-demote-type`) and :3935-3938 (`w5-guard-try`) — **F3e's emitter half**, which PLAN.md §2.C:331 places in Unit 2; on Unit 1's list as the producer fix for u0/RESULT.md amendment (b) (scan-rows off the rung under bench_mmap.vs:99-124's compare) | the rung body's own slot typing | **rung_undemote_test** (new, this change); bench_mmap done-bar 2 |
| 9 | vs/src/vs/wasm/backend.vs:2145 `(cu/pair (d-rung-test cx node env) 0x7f)` | Unit 0's compile-gap producer fix (u0/RESULT.md:235-241, reproducers u0/gap/mini/) | gap_value_def_test; backend parity UNI-GAP 0 |
| 10 | jit_wasm.vs:2192-2202 `w5-why-frame` / `w5-why-def-set!`, :12645 | the why lines name the def (`<def>/<arity>`) from 'WBUF' slot 49, not the IRFn meta's defName, which the kernel never sets (program_runtime.vs irfnmeta). Only stderr under VS_RUNG=why changes. **The why lines are frame-level only**: an inner fn is not named `<def>/fn/<arity>` | done-bars 2 and 6 read by def name |
| 11 | vs/scripts/vs-wasm-leg (bash, committed as source, not a record): `guest_env_args` :1555-1564, used by compose_argv :1714 and the self-test's argv :3370; the cache key's `switches` line :2512; documented at :376-381 | VS_F1, VS_F3a..VS_F3r and VS_RUNG reach the guest with `--env`, and the compile cache is keyed on them. Before this, System/getenv read nil in the guest and every switch was ignored | `vs-wasm-leg --print-argv compile` with switches set (checked here); `vs-wasm-leg --self-test` case 1 |
| 12 | vs/src/vs/core.vs:8416-8439 — `prog-h-lzpvcells` :8426 (new), `prog-h-lzpartvec` :8433 | **F-C1a** (retention report C1(a)): partition-all over a vector hands each partition as a delayed seq over items [i, e) of the vector itself — plain cells made 32 at a time when walked, the next 32 behind one carrier, no slice and no item copied. Before: `(rt-seq-from (rt-vslice v i e) 1 0)`, a vec_pack copy read into a kernel list, one 576-B block a line when the partition was handed (2.88 GB at 5M). Reads as Clojure's segment `(doall (take n s))`: a LazySeq, `counted?` / `list?` false (the list before answered true for both), map over it one item a step (unchanged) | **partition_all_slice_test** (new). On the shipped pair, 46 passed / 4 failed — exactly the four this item changes: `counted?`, `list?`, the class name, and the 20,000-line partition's blocks (+20,058 before; a user-level copy of the new rows +53, retention/c1b/p13t.out). That run was of the file before review: review removed the block "making the partitions runs nothing" (two asserts that could not fail — its counter was bumped by an eager `mapv` before `partition-all` ran) and added `a-partition-a-future-walked-reads-again` (a future makes the first walk of a held partition; the caller reads it again — the premature-free risk of handing it unrealized), which has not run |
| 13 | vs/src/vs/core.vs:7397-7484 — `prog-h-pmap-count` :7414, `prog-h-pmap-chunks` :7425, `prog-h-pmap-run` :7441 (new); `prog-h-lzpmap-fill` :7447 and `prog--thread-pmap--2` :7466 call them | **F-C1b** (retention report C1(b)): the reference was not the future's closure or the futs vector. It is the first item pushed into a fresh builder, which takes a hold that is never released (tally.vs `tally_store`'s U4 arm, RULEHELD). pmap read coll through three builders: the count of `(take 1025 c)`, partition-all's chunks, and `(mapv f b)`. Now pmap counts with a seq walk, builds its chunk vectors and results with `rt-vconj-lin`, and uses no builder. Realization (the 1,025-element count, each chunk's n elements), order, and the `(+ 2 W)` window are unchanged. Bisected on the shipped pair through a user-level copy (retention/c1b/p12_pmap.vs, its `p12-*.out`): the unit and future kept nothing; a builder push kept the first item; the copy with the three reads replaced kept nothing (e-fixed2, e-fixed2-old) | **pmap_release_test** (new): live blocks measured between top-level forms. On the shipped pair, 17 passed / 3 failed — the three retention bounds (pmap over `(partition-all 2000 lines)`: +20,037 blocks; over `(vec …)`: +20,030; over `(map identity …)`), with the control and every semantics pin green. Added in review, not run: `held-partitions-read-again-after-pmap-walks-them` — pmap's and pmap-sync's futures make the first walk of partitions the caller holds, the caller re-reads them; and `=>>` over a vector against its serial value |

**Known red on this landing:** line_range_seq_test's `line-range-equals-its-lines` (the test's own header, lines 8-10: `=`
and `hash` on a LineRange need a kernel arm, which is Unit 2's). Arm 1 stays off until it passes (PLAN.md §2.C).

**Items 12 and 13 have not run on a pair.** Their tests were run only on the shipped pair, and there they are red in
exactly the asserts these items change (rows 12 and 13). One known limit stays: pmap_release_test's `(vec (partition-all …))`
bound allows ONE partition (under 5,000 blocks). `vec` of a delayed seq reads it through a builder (core.vs `prog--vec--1`'s
`rt-items`), and that builder's first push is the same never-released hold. So whatever pmap does, the caller's `vec`
keeps its first partition: measured as e-fixed2-vec, and as n-vec-count1 against n-vec-count4. The producer is the
kernel's store rule (tally.vs:1559-1580), not core.vs, so it is outside this change. Measured the same way for `vec`,
`mapv` and `count` over a delayed seq (n-vec-count1, n-mapv-direct, e-count): each keeps that seq's first element, plus
every cell that element realizes later.

## 2. The build, in order

1. **Harvest mints**, serially, with `python3 vs/toolchain/mint-records <work> <copy-of-vs/records> --into-existing
   --serial <path>=<logical>` (procedure.md:45-55), one file at a time: core.vs [price:mint-file] 234.5 s; analyzer.vs 173.9 s
   and macros.vs 112.5 s (that row's note); jit_wasm.vs and wasm/backend.vs — no row, **unknown until measured**. Copy only
   the records that changed; `records.py check vs/records` reads `stale 0 · doubled 0`.
2. **One probe pair** [price:probe-pair] 360 s (cited; measured over a cut that no longer exists, so unverified until it
   runs) carrying every record of §1.
3. **On that pair**, the tests: gap_value_def_test, fold_fusion_test, line_range_seq_test, rung_minmax_test,
   rung_store_spill_test, rung_range_test, rung_door_long_test, rung_scope_elide_test, rung_undemote_test,
   partition_all_slice_test, pmap_release_test; the existing pins of rows 12-13's consumers (F-C1a changes what every
   partition-all-over-a-vector consumer receives — an unrealized LazySeq carrier, not a kernel list — and F-C1b replaces
   pmap's count, chunking and run; `=>>` / `=>` / `auto-par>>` emit `(partition-all K coll)` → `pmap-sync`,
   macros.vs:2584-2593, whose `(vec (sequence xf chunk))` walks each carrier inside a future): fin_u6_semantics_test
   (fu6-pmap), pkt_a4_lazy_test (the pinned realization counts, :36-81, and the vector partition-all at :118),
   transient_owner_test (pmap, :68), lazy_map_filter_test (no pmap / partition-all line: the delayed-seq reads the new
   partitions are made of), core-census/par_xf_apply_test, auto-parallel/l06_c10_engine_values_test,
   auto-parallel/auto-par-thread-last-parallel-test, auto-parallel/auto-par-fuse-tree-reduce-test,
   auto-parallel/l06_c8_thread_first_arm_test, auto-parallel/l06_c6_auto_explain_test; the existing
   rung tests; rungsem.vs and b2sem.vs byte-identical; backend parity with UNI-GAP 0. The programs: vanilla,
   bench_mmap.vs, vs/bench/1brc/bench_mmap_plain.vs, u1/line_fold_probe.vs. The done-bar's measurements (PLAN.md Unit 1
   items 1-6), with each switch at 0 once for the leave-one-out.
4. **Freeze**, then the landing [price:landing-records] 786 s.
5. **The universe re-mint** [price:mint-universe] 469 s — ruled yes at b8c2b3cdd0 for emitter-changing landings.

Subtotal with a row: 234.5 + 173.9 + 112.5 + 360 + 786 + 469 = 2,135.9 s, plus the jit_wasm.vs and backend.vs mints
(unknown until measured).
