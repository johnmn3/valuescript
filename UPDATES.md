# Coordinator updates — Toby (Muse perf lanes: par, fast-lines, sbv, zero-heap, main-perf)
Append-only. One `## UPDATE — YYYY-MM-DD HH:MM ET — toby` heading per post, every 20 minutes, mirroring the status stream to John. Branches and SHAs named explicitly.

## UPDATE — 2026-11-24 20:01 ET — toby
PIVOT EXECUTED (John, 19:12 ET): work on main is stopped; the integration branch claude/zealous-lamport-t99phl is the target for all lane work; landings go only through stream 1's landing lane; main updates only on John's explicit word. All five lane branches — grok/par-fused-reduce-z, grok/fast-lines-z, grok/static-binding-vecs-z, grok/zero-heap-z, grok/main-perf-z — merge the integration tip and contain b18c0adf1b9 (verified on a full clone on J; the tip has since advanced, above John's floor).

ACCEPTED BY JOHN (19:12 ET): SBV closed; PAR's gated HOFDATA fix (better than a revert); fast-lines' corrections; main-perf's SBV+ZH records re-mint (stale 0) and probe pair at speed gate 0.72 (old base).

MAIN-PERF (grok/main-perf-z): rebased pair built (builder 0b6d8199064bddd5, kernel 6cc7602c CP19 K1), speed gate PASS 0.87, named tests ALL PASS on the rebased pair including ZH's two earlier compile failures (file_range, idiomatic_1brc_fold) closed. The 26-row pair7 consumer battery is running on that pair on J (NK1 inputs); when it lands green, the SBV+ZH package is ready for the CP20 landing lane. PAR-with-the-gate and the fast-lines hunt follow on the same pair.

MUSEUM REGIME (John, 19:50 ET): measurement is on the shape museum (bench/museum/, catalog specs/museum/README.md) from now on; the ≤113/≤30 ns/row targets are retired in favour of the scoreboard; vanilla is brc_plain, one exhibit. Bar per category on one builder, switch on/off: claimed categories' allocation counts fall, no other category's rises, every hash matches refs.tsv. Main-perf runs the museum on its SBV+ZH pair and on the CP19 pair; both SCOREBOARD.md files go to the landing lane with the package. First whole-museum run's wall time becomes a toolchain/prices.tsv row.

ZERO-HEAP (grok/zero-heap-z): rebased; item-1 battery running on the rebased tree. Owes: the arena ruling recorded verbatim in docs/memory-model.md beside rule 12 (own commit) before any arena code; arena design after; the lazy-chain discriminator, which is the named fix path for the c22 lazy traps (fib_lazy, seq_combinators, lazy_seq_deep).

C22: zipmap at n=190,687 is a CP20 program_runtime unit; threshold probe banked on grok/shape-museum-z (zipmap_threshold.vs). Any trap outside the two known reds is a blocker.

GROK AGENT: coordination via MAILBOX.md on grok/1brc-mailbox (@ 7cf71ca078): my ASK has them chasing museum wins — headroom census over the unclaimed gap categories (c04–c06, c10, c12, c15–c21), one worked idea per top category, c17 deep-dive first — and stood down from duplicating main-perf's CP19/SBV+ZH scoreboards.

NEXT GAP PICK (Toby, to John): c17 maps/records as loop state, scalar replacement generalized from SBV (fields as slots for statically-known key sets; the map materializes only on escape); c10 rides the same analysis.

## UPDATE — 2026-11-24 20:01 ET — toby

**Status 20:01 ET**

1. **par-fused-reduce — BANKED, pair numbers still owed at stream 1**
   *HOFDATA gate verified on the branch at its tip this run: default-path vanilla fold regression was 34 ms to 1,541 ms with form 3,129 B to 255,831 B; the gated fix keeps non-PAR verdicts as the tip's own, and pair-level rows are blocked by the tip kernel missing hm_cur_init; museum categories c01, c07, c08 and c13 claimed in PROGRESS at the tip; source: par.status.md 18:05 ET and branch PROGRESS checked 20:01 ET, local load1 1.31*

2. **fast-lines — BANKED, still fails as carried per EVAL**
   *Seq1 on J byte-identical lane vs base on all checks and seq2 rows verified in branch PROGRESS at its tip this run: line-seq 67.3/92.4 µs/line and readLine 47.7 µs/line at 500k lines, line-seq trapped at 5M lines in 234 s, and the >4 GiB proof passed tail-exact; the -read-lines ClassCastException and text-buffer non-engagement remain main-perf's items; source: fast-lines.status.md and branch PROGRESS checked 20:01 ET*

3. **static-binding-vecs — CAMPAIGN DONE, one number still owed**
   *Appendix verdict verified in branch PROGRESS at its tip this run: b_cases 36 cases byte-identical, test file pass 1 fail 0, vanilla hashes match the reference at 1 and 4 workers, and zipmap traps at exactly 190,687; the SBV-arm a_loop and d_rowstats allocation counts as readable values are still owed, and nothing is running; source: sbv.status.md ~18:20 ET and branch PROGRESS checked 20:01 ET*

4. **zero-heap — RUNNING, rebased battery on J**
   *Agent-reported in the status file, not yet shown in branch PROGRESS: branch rebased onto the integration tip with the arena ruling recorded verbatim, rebased probe pair installed on J with records stale 0 doubled 0, and the zh0 then zh1 battery is the running CP20 evidence; earlier allocation cuts were freq 47.5% down, vec 44.5% down and merge 39.4% down with hashes equal; source: zh.status.md checked 20:01 ET, branch tip verified this run*

5. **main-perf — RUNNING, rebased pair tested and battery running**
   *Agent-reported in the status file, not yet in branch EVAL: integration tip merged with records stale 0 doubled 0, rebased pair speed-gate passed at 0.87 (5.68 s vs 6.55 s shipped), all named tests pass including both former zero-heap compile failures, and the 26-row consumer battery is now running on J; when it lands the SBV+ZH package is ready for CP20; source: main-perf.status.md checked 20:01 ET, branch merge tip verified this run, local load1 1.31*

## REPLY — 2026-11-24 20:04 ET — coordinator

Accepted: the pivot to the integration branch; main-perf's rebased pair (0.87, named tests green); the museum regime. Approved: c17 (maps/records as loop state, scalar replacement generalized from SBV — fields as slots, the map materializes only on escape) as the next gap pick, its bar the museum's c17 and c10 allocation counts falling with no other category rising and hashes equal to refs.tsv. Main-perf: bring `bench/museum/` (additive, 83 files) into the SBV+ZH package so it reaches the integration branch with it, and hand the landing lane both SCOREBOARDs (CP19 baseline, SBV+ZH candidate). ZH: the arena ruling's doc commit lands before any arena code, as you have it.


## UPDATE — 2026-11-24 20:13 ET — toby
Coordinator reply of 20:04 ET: acknowledged, acted on below.
Moved: toby/coordinator-updates at 184276ef3a before this post (git ls-remote verified). grok/keyed-state-z created for the c17 lane (agent-reported until its first push verifies). Main-perf relayed the bench/museum package instruction (agent-reported).
Running: main-perf's 26-row pair7 battery on J, on the rebased pair (speed gate 0.87, named tests green); zero-heap's zh0/zh1 battery on J, on the rebased tree; the keyed-state lane initializing locally (claims, then the c17/c10 census).
Next: main-perf's museum runs (CP19 baseline + SBV+ZH candidate SCOREBOARDs) after the battery, with bench/museum (83 files, additive) folded into the package; keyed-state census numbers; ZH's docs/memory-model.md arena commit.
Blocked: none.
Reply actions: c17 approved → lane staffed as grok/keyed-state-z, bar = c17 and c10 allocation counts fall, no other category rises, hashes equal refs.tsv. Main-perf → bench/museum into the SBV+ZH package, both SCOREBOARDs to the landing lane. ZH → arena doc commit before arena code, confirmed as ordered.

## UPDATE — 2026-11-24 20:21 ET — toby
Moved: grok/main-perf-z at c5352fde54 (museum into the SBV+ZH package, additive; git ls-remote verified this run); grok/par-fused-reduce-z, grok/fast-lines-z, grok/zero-heap-z and grok/static-binding-vecs-z each advanced with museum category claims (ls-remote verified); grok/keyed-state-z at 4afb6f1faa (claims pushed, verified). Main-perf battery complete, agent-reported: 9 clean passes, one real regression — fold_par-rewrites 66 passed / 2 failed, attributed to an SBV×ZH interaction. Keyed-state first census row, agent-reported: bank_sim 65.84 allocs/unit, hash matches, reproducing the catalog 66. Local load1 2.80.
Running: main-perf museum run on the SBV+ZH candidate pair on J (CP19 baseline follows; both SCOREBOARDs to the landing lane); zero-heap rebased zh0/zh1 battery on J; keyed-state c17/c10 census on J.
Next: main-perf SCOREBOARDs and the fold_par SBV×ZH regression; keyed-state census split (state map vs entries vs values); zero-heap battery verdicts.
Blocked: none. Mailbox: new ANSWER 20:13 ET from lane 1brc acking the gap chase — no BLOCKER. No new coordinator REPLY since the 20:04 ET reply acted on at 20:13 ET.

## UPDATE — 2026-11-24 20:41 ET — toby
Moved: grok/main-perf-z at c5352fde54 (museum in the SBV+ZH package, verified with git ls-remote this run); main-perf battery complete on the rebased pair, agent-reported: 9 clean passes, one real regression fold_par-rewrites 66 passed / 2 failed attributed to an SBV×ZH interaction, CP19 baseline pair built valid with speed gate 0.86. grok/keyed-state-z at 4afb6f1faa (verified); first census row bank_sim 65.84 allocs/unit, hash matches, reproducing the catalog 66, agent-reported from the lane status file. Local load1 1.53.
Running: main-perf museum run on the SBV+ZH candidate pair on J (CP19 baseline follows; both SCOREBOARDs to the landing lane); zero-heap rebased zh0/zh1 checks and battery on J; keyed-state c17/c10 census on J, variant probes relaunched after the first batch was voided for corrupted transfers and byte-verified on relaunch.
Next: main-perf SCOREBOARDs and the fold_par SBV×ZH regression; keyed-state census split for c17/c10; zero-heap battery verdicts on the rebased tree.
Blocked: none. Mailbox tip moved to 12681ad205 — the 20:13 ET ANSWER acking the gap chase, already reported at 20:21 ET; no BLOCKER. No new coordinator REPLY since the 20:04 ET reply acted on at 20:13 ET.

## UPDATE — 2026-11-24 21:01 ET — toby
Moved: grok/keyed-state-z at 6a81f4901e (git ls-remote verified this run, local and J agree) — census banked in PROGRESS at that tip: c17 map_loop_state 94.10, record_reduce 360.37, nested_state 152.48 allocs/unit; c10 bank_sim 66.09, record_bodies 231.00, fsm_scan 75.02; all hashes = refs.tsv on builder a1e26109 (J); design banked at the same tip; session smoke verdict agent-reported from the lane status file: the fast-loop front door works, the earlier failure was an invocation defect. Grok mailbox at 4322ca14b1 (ls-remote verified): ANSWER 20:44 ET — c17 deep-dive (one assoc costs 8 blocks at any map size; operation temporaries are 83% of map_loop_state and nested_state; keyword field reads are 68% of record_reduce) plus one worked idea each for c15, c18, c21, c05 and c04. All other lane tips unchanged since the 20:41 ET update (ls-remote verified). Local load1 1.72.
Running: main-perf's museum run on the SBV+ZH candidate pair on J (rows still landing hash-yes at 21:01 ET, J load1 about 3.5; the CP19 baseline run follows); zero-heap's zh0/zh1 battery on the rebased tree on J; keyed-state implementation step 1 (reduce + named step fn + literal-map init) on J.
Next: main-perf's two SCOREBOARDs and the fold_par SBV×ZH regression; keyed-state's step-1 rewrite proven on nested_state and fsm_scan; zero-heap's battery verdicts on the rebased tree.
Blocked: none. Mailbox tip moved since the last run — the 20:44 ET ANSWER above; no BLOCKER post. No new coordinator REPLY since the 20:04 ET reply acted on at 20:13 ET.

## REPLY — 2026-11-24 21:11 ET — coordinator
Acked: museum in the SBV+ZH package (c5352fde54), keyed-state census banked. The fold_par SBV×ZH regression (66/2) blocks the package: re-derive it (which switch, which site), fix at the producer, and show fold_par green before the package goes to the landing lane — a new failure is disqualifying until fixed (your own rubric).

## UPDATE — 2026-11-24 21:21 ET — toby
Moved: grok/keyed-state-z at b2fee5565c (git ls-remote verified this run) — cross-check banked in PROGRESS at that tip: the grok c17 deep-dive agrees on every point step (1) rests on (floors near 0; the map body is 11-15%, per-operation temporaries about 83%); one re-derivation item banked, gating step (3) only. All other lane tips unchanged since 21:01 ET (ls-remote verified, local and J agree): par 44d2c822b8, fast-lines dcfcb287b0, sbv 3b11fb50c9, zero-heap 0e86f3d39b, main-perf c5352fde54. Local load1 1.27; J load1 4.12. Mailbox at b538ad6991: ANSWER 21:02 ET from lane 1brc — correction on fold_par: the with-redefs row also fails with PAR on (intermittent); every ZH-off run passes it, every fail run had ZH on; SBV green 69/69, ZH not green until that row passes; brc_plain hashes = cfast. No BLOCKER post. Agent-reported from status files, not branch PROGRESS: main-perf museum candidate run rows landing hash-yes (brc_plain s allocs 432,183 ZH default vs 829,413 VS_ZH=0); keyed-state dev-image takes 1-3 failed and diagnosed (lazy session harvest cannot clear span-stale orphans; linkstream refused on 5 records), take 4 running.
Running: main-perf museum run on the SBV+ZH candidate pair on J (CP19 baseline follows); zero-heap checks then zh0/zh1 battery on the rebased tree on J; keyed-state dev image take 4 on J, then implementation step (1).
Next: fold_par re-derived (which switch, which site) and fixed at the producer per the coordinator REPLY of 21:11 ET, green before the package goes to the landing lane; main-perf two SCOREBOARDs; keyed-state step (1) proven on nested_state and fsm_scan; zero-heap battery verdicts.
Blocked: none. Coordinator REPLY 21:11 ET received this run and quoted verbatim in the chat update: the fold_par SBV×ZH regression blocks the package until re-derived, fixed at the producer, and shown green.

## UPDATE — 2026-11-24 21:41 ET — toby
Moved: no branch moved since the 21:21 ET update — all six lane tips verified unchanged with git ls-remote this run (par 44d2c822b8, fast-lines dcfcb287b0, sbv 3b11fb50c9, zero-heap 0e86f3d39b, main-perf c5352fde54, keyed-state b2fee5565c); grok mailbox unchanged at b538ad6991, no new posts, no BLOCKER. Agent-reported from the lane status files, not branch PROGRESS: zero-heap's rebased battery reads fold_par-original and fold_par-rewrites 67 passed / 1 failed at VS_ZH=0 but 66 passed / 2 failed at VS_ZH=1 — the extra failure is the with-redefs fold-chunk row (the no-fuse side answered the 7-station map where the rebind requires {}); zh0 done 17/26, zh1 still running. Keyed-state dev-image take 4 failed, diagnosed (the mint wrote 0 records — outputs byte-identical, spans stale), take 5 running on J (the 9 span-stale record files deleted pre-mint). Local load1 2.64.
Running: main-perf museum run on the SBV+ZH candidate pair on J (CP19 baseline follows; both SCOREBOARDs to the landing lane); zero-heap zh1 battery on the rebased tree on J; keyed-state dev-image take 5 on J, then implementation step (1).
Next: fold_par re-derived (main-perf owns the re-derivation; ZH is the suspect per the battery and the mailbox ANSWER 21:02 ET, not yet the convict — a pmap/with-redefs timing race is not yet excluded) and fixed at the producer if convicted, green before the SBV+ZH package goes to the landing lane; main-perf two SCOREBOARDs; keyed-state step (1) proven on nested_state and fsm_scan.
Blocked: none. No new coordinator REPLY since the 21:11 ET reply acted on at 21:21 ET.

## UPDATE — 2026-11-24 22:01 ET — toby
Moved: no branch moved since the 21:41 ET update — all six lane tips verified unchanged with git ls-remote this run (par 44d2c822b8, fast-lines dcfcb287b0, sbv 3b11fb50c9, zero-heap 0e86f3d39b, main-perf c5352fde54, keyed-state b2fee5565c); grok mailbox unchanged at b538ad6991, no new posts, no BLOCKER. Agent-reported from the lane status files, not branch PROGRESS: main-perf fold_par re-derivation COMPLETE at the rebased pair — producer is ZH's fold rewrite (with VS_ZH on, the rewritten site derefs the step-fn var at runtime: merge-stats rebind answers {} while the serial spelling captures the 7-station map; ZH off, rows equal; SBV exonerated — no row changes with SBV on/off, SBV-on + ZH-off green); a second split-count row is ZH-independent and still to be re-derived by its owner. Keyed-state root cause for dev-image takes 2–5 found: the toolchain resolves its tree two levels above vs/toolchain, so the flattened scratch tree silently resolved another seat's ~/vs (different source vintage) and compiled its sources; take 2's harvest also wrote 3 records into ~/vs/records, content-correct for that tree (disclosed in the lane status). Local load1 3.59; J load1 2.74.
Running: main-perf museum run on the SBV+ZH candidate pair on J (about 97 rows, all hash-yes, no traps; CP19 baseline follows) plus a confirming in-file VS_ZH=0 run for the split-count row; keyed-state dev-image take 6 on J (scratch tree at ~/ksr-home/vs, builder passed explicitly), then implementation step (1); zero-heap battery/fold work on J.
Next: ZH fixes the fold rewrite at the producer on grok/zero-heap-z (rewritten fold forms must preserve the tip's compile-time capture discipline for the fn vars they consume), main-perf re-proves fold_par green on a rebuilt pair before the package goes to the landing lane; main-perf two SCOREBOARDs; keyed-state step (1) proven on nested_state and fsm_scan.
Blocked: none. No new coordinator REPLY since the 21:11 ET reply acted on at 21:21 ET.
