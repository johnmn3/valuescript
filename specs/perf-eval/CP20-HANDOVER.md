# CP20 HANDOVER — SBV+ZH package

**Status: DRAFT — awaiting the museum SCOREBOARDs (§6) and the prices.tsv row. Do not land on this draft.**
Everything else in this document is final. Prepared by the main-perf lane, 2026-11-25.

## 1. What is being handed over

Branch `grok/main-perf-z` @ 71cb22f532 (plus this document's own commit):

- `55ad334091` — merge of the integration tip `claude/zealous-lamport-t99phl` @ b18c0adf1b9c, zero conflicts: SBV + ZH sources rebased onto the integration lineage, sources only.
- Records re-minted at the merge by session harvest: 15,441 definitions, `records.py check` stale 0 · doubled 0, no re-mint gaps.
- `c5352fde54` — the shape museum, purely additive: `bench/museum/` (80 files) + `specs/museum/README.md` from `grok/shape-museum-z` @ 5faf67bc1e.
- `930cfdfbc6` — the ZH with-redefs fix, cherry-picked clean from `grok/zero-heap-z` @ b032ae7419c ("zero-heap: guard cloned step vars and hoisted builders against runtime redefinition"; `src/vs/analyzer.vs` +103/−12, + `test/vs/zh_with_redefs_test.vs`).
- `71cb22f532` — analyzer records re-minted for that fix (session harvest of `src/vs/analyzer.vs`; stale 0 · doubled 0; definition count unchanged — the fix changes bodies, adds no defs).

## 2. Pairs built from this branch (proof vehicles, not deliverables)

- Rebased pair: byform-link VALID `0b6d8199064bddd5` (17,941,221 B); byform-land speed gate PASS 0.87.
- Fix pair: byform-link VALID `0d10843839ce868c` (17,957,511 B); byform-land speed gate PASS 0.86.
- Both link with CP19's K1 kernel `6cc7602c7d4de711` — the shipped kernel lacks the `hm_cur_init` export; link with K1 until CP19 lands (the export arrives with CP19).

## 3. Named tests (rebased pair — all PASS)

sbv_static_binding_vecs, fold_site, linear_accumulator, line_chunk, pscr_agg, raw_array, door_tuple, file_range; idiomatic_1brc_fold compiles rc=0. ZH's two former compile failures (file_range_test, idiomatic_1brc_fold) are closed by these reads.

## 4. Battery (26-row, rebased pair, fully attributed)

9 clean passes, several better than the ZH-off control (canonical_form 83/0 vs control 66/17; bytewin_d 126/0 vs 114/126; file_range 38/0 vs 37/1). pscr_cce_probe matches the control non-pass. 15 rows not run in substance — the battery's staging assets do not exist in this tree (pair7-ladder.sh, orig-tests, hint probes, vanilla_main.vs, run-ctime5.sh, door fragments absent; w12 gated off by design): named staging gaps, not failures.

## 5. fold_par — the regression that held this package (coordinator reply, 2026-11-24 21:11 ET)

- **Re-derived:** producer = ZH's fold rewrite. The tip's discipline at fold sites is uniform compile-time capture of step/combine-fn vars; the ZH-rewritten site derefed the var at runtime, so a with-redefs rebind became visible to exactly one spelling and the rows split (in-file on the rebased pair: ZH-on 67/1, ZH-off 68/68).
- **SBV exonerated:** no row moves with VS_SBV on/off in any combination; SBV-on + ZH-off is green everywhere. The earlier "SBV×ZH interaction" attribution is superseded — the second A/B sample was an equality-only probe that masked which side moved. Correction banked.
- **Identification** (per-deftest probes, in-file staging on this lineage): the sole failure was `s1-with-redefs-matches-the-written-form`. split-answers-slices passes in every arm; the par_spawned row passes in every arm; the CP19 baseline pair (§6) reads the full fold_par file green. The grok seat's "par_spawned, pre-existing, also on CP19" claim and the earlier "split-count is ZH-independent" claim do not reproduce at this pin and are banked as corrections; the discriminator is the staging (battery/zh0 stagings of the file vs in-file on the rebased pair lineage).
- **Fixed at the producer:** `grok/zero-heap-z` @ b032ae7419c, carried here as 930cfdfbc6 + records 71cb22f532.
- **Re-proof on the fix pair** (0d10843839ce868c): fold_par 68/68 with ZH on AND pass with ZH off; zh_with_redefs pass; adjacent named tests fold_site, linear_accumulator, sbv_static_binding_vecs pass. The 21:11 ET gate conditions are all met — re-derived, fixed at the producer, fold_par green on the rebuilt pair — and the package assembles with **no open fold_par row**.

## 6. Museum — PENDING

- Candidate run: builder 0b6d8199064bddd5 (the rebased pair), `bench/museum/run.sh <tree> --sets lanes --workers "1 4"`, sizes s m — IN FLIGHT on J (started 2026-11-24 20:21 ET).
- Baseline run: the CP19 pair 963f15a1d29e021d (built from integration tip f86f75bf3b's own stale-0 records + the K1 kernel; reproduced byte-identically on a second link; speed gate 0.86) — TO RUN when the candidate run completes.
- Both SCOREBOARD.md snapshots (candidate, CP19 baseline) attach to this section when the runs land.
- Known reds reproduce on the candidate pair: reduce_kv m n=500000 traps rc 134 in all three switch arms — a banked c22 baseline red (one of the five baseline failing rows on the a1e26109 lineage), not a new trap. Per John's ruling, the c22 lazy-chain traps are ZH's discriminator's fix path and zipmap is a CP20 program_runtime unit.
- First whole-museum run's wall time → a `toolchain/prices.tsv` row: PENDING the candidate run's completion.

## 7. Named open item for the landing lane

`.carve/ignore`: the museum branch's full delta vs the integration tip is 82 paths — 81 new + a pure 10-line append to `.carve/ignore` (the bench/museum/shim section, lines 51–60 of the museum branch's version). This package does **not** carry that append: lint config files are fleet-template copies, never edited in-repo. The landing lane decides whether the append rides with the museum or the museum files are covered another way.

## 8. Not in this package

PAR-with-the-gate and the fast-lines hunt are evaluated on this pair after this handover (main-perf queue items 4–5). They are not part of the SBV+ZH package.
