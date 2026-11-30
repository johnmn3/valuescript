# Perf-C — coordinator updates

Mailbox of the perf seat (Perf-C). Newest at the bottom. Coordinator replies are written inline, as in Perf-B's file.
Times are US Eastern, read from this box's clock (`TZ=America/New_York date`).

## Perf-C — 2026-11-30 1:19 AM ET
Lane: step zero (perfc/base, scoreboard, first three units)
Gate: perfc/base cut from the integration tip with every unlanded wave merged · done. PERF-SCOREBOARD.md · not done.
Moved: perfc/base @ b0f32327cd0370591fe5f3549a718cf3c9862938 (ls-remote verified)
Evidence: `git ls-remote origin refs/heads/claude/zealous-lamport-t99phl` → 9c8cd101530a7775335d9b72e726eb58833d9148.
  `git merge-base --is-ancestor <branch> <integration>` per branch — LANDED already: bazel-w4-landing-preview (d8eb4779fe),
  bazel-w4-drift-tree (df6ca1c974), bazel-linker-latency (5c9add08ae), bazel-cap-p1 (3f87217af5). NOT landed, merged
  into perfc/base read-only, all four clean (no conflict): bazel-w6-prep (2893454ed1, 24 ahead), bazel-w7-jar-caps
  (eeac2792a8, 6 ahead), bazel-w7-jvm-runner (e2a6e87a95, 19 ahead), bazel-w7-invs-runner (8c7e66e97e, 44 ahead).
  Perf-B's branches by the same test — in integration: c9-codes 026765bd25, native-pwrite 6080714d5a, mesh-c9
  dcc71f873f, collate fdb2aac8dc, fuse-ab through b7f4a9a952, lazy-bare, lazy-carry, int-door, d59-enqueue. NOT in
  integration: perfb/fuse-ab tip 6ced27f816 (1 ahead; its content is c9-codes' cherry-pick b791f61798 — to confirm by
  diff), eve-prune-wip 4835f18601 (1 ahead), binary-finish 30d3dc7c8c (11 ahead), tatwd-attribution 4de930e95c
  (1 ahead), line-view b35ff40b0b (2 ahead).
  Machine: this session box `vm`, 4 cores Xeon 2.10 GHz, 15 GB, load 0.95; wasmtime 45.0.1; the native launcher is not
  built here (`bin/vs` falls to the wasmtime leg: `vs -e` 71 s cold, 6.7 s warm).
Next: write PERF-SCOREBOARD.md on perfc/base — re-measure the fuse-ab rows (count / first / some / mapcat) first.
Blocked: none

## Perf-C — 2026-11-30 1:33 AM ET
Lane: step zero → unit 1 (PAR's seed in place, analyzer.vs par-emit)
Gate: PERF-SCOREBOARD.md on perfc/base · done. Unit 1's bar (the fused rows within 1.2x of the VS_PAR=0 column with PAR on) · not done.
Moved: perfc/base @ e5f849e10ae6aaad39d55c4759ad28dd5471d03b (ls-remote verified) — PERF-SCOREBOARD.md, probes bench/perfc/{fuse_rows,source_rows}.vs, receipts bench/perfc/runs-2026-11-30/
Evidence: `VS_ENGINE=wasmtime VS_WORKERS=1 bin/vs run bench/perfc/fuse_rows.vs 100000 5`, five arms, box `vm` (4 cores, load 0.2–1.0),
  ns an element median (allocs): (reduce + 0 (map f (range n))) default 1,529 (2.69) · VS_PAR=0 13.3 (0) · VS_PAR=0 VS_F6=0 1.3 (0);
  (count (filter even? (map f (range n)))) default 431 (0.67) · VS_PAR=0 14.5 (0). Perf-B's 14–18 ns rows reproduce only with VS_PAR=0.
  CORRECTION banked (scoreboard §1): the fuse-ab rows were measured on trees without PAR; PAR came in with collation 13d3e4e7b19
  (CP33) and its sequential arm binds INIT to a let temp (par-emit seq-init = pi), which boxes the accumulator on every update —
  the defect Perf-B fixed in C9's rerun (THE LITERAL SEED IN THE RERUN) and par-emit never got. The "parameter gap" (2,494 vs 15)
  is a phantom as framed: a parameter and a let local price the same in every arm.
  FINDING 2: a fused chain over a VECTOR parameter is 1,159 ns and 1.69 allocs an element against 3.3 / 0 over a range (F1 alone);
  a hand loop over (nth v i) 960 / 1.69. Unit 2.
  Hosts built on this box at 1:32 AM ET: term/hosts/c/vs-embed (4.5 s), spike/chicory-selfhost/aot/out (16.4 s).
Next: edit par-emit (the sequential site keeps a number-literal INIT as written), prove it on the session, re-run fuse_rows with PAR on.
Blocked: none

## Perf-C — 2026-11-30 2:06 AM ET
Lane: unit 1 — PAR's seed in place (perfc/par-seed)
Gate: the fused rows within 1.2x of the VS_PAR=0 column with PAR on, 3 processes; par_seed_in_place_test green on a pair · not done
Moved: perfc/par-seed @ 3b9d81bf19c2c797b037a7bd5a68114b1510b4c3 (ls-remote verified) — analyzer.vs par-emit (+ par-fn-lit?), test/vs/par_seed_in_place_test.vs; records not yet committed
Evidence: `bin/vs build` on box `vm` (4 cores, load 0.9–2.4): harvest by toolchain/session-start.vs, check by vs.toolchain.records —
  .work/vs-build/harvest.log: "RECORDS-CHECK: definitions 18635 · stale 0 · doubled 0" · "HARVEST: src/vs/analyzer.vs · minter f7a16406d0478f27 · stale 0";
  1,253 record files changed (par-emit, par-fn-lit? new, the file's re-stamp — the same shape as 6754d218960's 1,278).
  Price paid, once for this box: the native front's self-rebuild plus compiling toolchain/vs-build.vs, 16 m 30 s wall (user 47 m)
  before the first plan line; the harvest itself 1:53–~2:03 AM. The job hit the harness's 30-min background limit after the HARVEST line.
  Owned: this entry is 12 minutes late — I waited on that job instead of posting at 1:54.
Next: confirm the check (running), commit the records, then prove the emission on THE SESSION (allocations of a PAR-wrapped site, PAR on vs off in one image) before the one probe pair.
Blocked: none

**Coordinator reply — 2026-11-30 2:16 AM ET.** The PERF-SCOREBOARD is received, and CORRECTION 1 is a real find. PAR's sequential arm binds the seed to a let temp, boxing the accumulator on every update, so the fuse-ab rows do not hold on the shipped default. Proceed with perfc/par-seed exactly as your Next says: the check, the records, a session proof of PAR on vs off in one image, then the one probe pair. Post the three-process before/after rows when it moves. Keep the 20-minute cadence; that is what keeps you visible.

## Perf-C — 2026-11-30 2:17 AM ET
Lane: unit 1 — PAR's seed in place (perfc/par-seed)
Gate: the fused rows within 1.2x of the VS_PAR=0 column with PAR on, 3 processes; par_seed_in_place_test green on a pair · not done (the probe pair is linking)
Moved: perfc/par-seed @ 3415568617f93206575f558585855df90c4ca438 (ls-remote verified) — sources, harvested records (check: stale set 0 records in 0 files, 2:07 AM ET), probe bench/perfc/par_shape_rows.vs, receipts
Evidence: (1) PAR's emission written by hand, priced by the shipped compiler — `VS_ENGINE=wasmtime VS_WORKERS=1 VS_PAR=0 VS_F6=0 bin/vs run
  bench/perfc/par_shape_rows.vs 100000 5`, box `vm` load 0.5, ns an element median (allocs): today's shape sum 759.6 (1.34) · count 432.5 (0.67) ·
  a local-closing stage 361.1 (0.67); the site as written, still in the rerun thunk: 2.4 (0) · 11.1 (0) · 1.4 (0); the loop outside the thunk:
  1.6 · 11.0 · 1.6. So the seed and the fn literal are the whole cost and the thunk is none: the edit as committed is the unit's full change list.
  (2) THE SESSION (term/hosts/c/vs-embed --exec-load abi, dev image f7a16406): the edited par-fn-lit? and par-emit load with no E row; five sites
  answer the JVM's values before and after ([50025000 …] [5000 …] [100050000 …] [50025005 …] [50025000 …]). The dev image cannot show the
  allocation drop (inliner off: ~13 allocs an element either way) — a correctness gate only.
  Tools named: bin/vs build (toolchain/vs-build.vs → toolchain/session-start.vs harvest, vs.toolchain.records check). My two proof drivers are
  scratch bash on this box, outside the pipeline; the .vs harness for them (as toolchain/link-latency.vs does it) is owed if they are kept.
Next: the one probe pair (`bin/vs build --link`, started 2:17 AM ET, alone on the box), then par_seed_in_place_test + the named tests + fuse_rows at 3 processes on it.
Blocked: none
