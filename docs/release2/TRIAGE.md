# RELEASE 2 — branch triage (draft for the coordinator seat)

Scope: every branch in `release2/census.txt` (123 branches with commits not on main by
rev-list; main = be02501046), plus the two unowned branches the coordinator named
(release/vs, release/vs-collation — they do not appear in the census, for the reason
given in their section). Sources reconciled: the census; jolt-clj-body's BRANCH-MAP.md
(`bazel-grok/jolt-clj-body-consolidate:docs/bazel-plan-consolidation/BRANCH-MAP.md`,
62 branches, snapshot 2026-11-30 02:13 ET); ds-lanes' pre-main + post-main dropped-work
audit (`claude/bazel-main-merge-preview:docs/close-out/ITEM-15-MAIN-MERGE-PREVIEW.md`,
post-main run 13:45 ET — the authority for batch A: **0 of the 8 must-land items are in
main by content**); firsthand ancestry/cherry checks in `~/workspace/1brc-merge/repo`
where noted. Verdicts: LAND-A / LAND-B / LAND-C / SUPERSEDED / WIP / ABANDON? /
MAILBOX / PLAN-DOCS.

## LAND-A — Bazel fixes + must-land (the audit's 8 items, +1 companion)

- claude/fix-run-cache-key — LAND-A (must-land #1, run cache) — eve-release's fix; verified firsthand: the fix commit 864ccb3094 is the branch tip and is **not** in integration (integration 6aff6fd6b5 is an ancestor of the branch, not the reverse) — the mailbox claim "on integration" does not hold by ancestry; post-main audit: content absent from main, merge-tree clean.
- bazel-grok/jolt-clj-body-w7 — LAND-A (must-land #2, W7-A jar consumer side) — Wave 7 landed the producer side only; jar_consumer_caps_test.vs absent from main (audit: 1/183 added lines present); conflicts in generated files only, resolve by regenerating.
- bazel-grok/compiled-hosts-rules-vs — LAND-A (must-land #3, W3-C VS Layer-1 tagger) — gate declared GREEN in Wave 3 but never reached integration (audit: 0/1077 lines, test suites absent); merge-tree clean.
- claude/bazel-w4c-go-jank — LAND-A (must-land #4, W4-C venue fixes: JankCpp HOME, em-dash, lint) — content absent from main (audit); one stale-copy conflict (cas-standin glojure.edn) — resolve as integration's W3-D body + W4-C's :w4c-pin block (BRANCH-MAP).
- claude/bazel-w4-basilisp-grant — LAND-A (must-land #5, W4-B stray `{:vs/lang true}` removal) — all five test files still carry the stray marker in main (audit); merge-tree clean.
- claude/bazel-w6-host-dispatch — LAND-A (must-land #6, W6-B `toolchain/w6b-parse-bep.vs` + JOB W6B-1) — tool file absent from main (audit); merge-tree clean.
- claude/bazel-w6b-bep-rehearsal — LAND-A, conditional (must-land #7, Bazel 8 real-BEP reading + fixtures) — content absent (audit: 19/281 lines); **real conflicts** in src/vs/build_dispatch.vs + its test vs w6-prep's producer fix, and the producing lane was cancelled at 7:15 AM ET — lands only if the lane is reopened or the composition is done by hand (see open questions).
- claude/bazel-w2-session — LAND-A (must-land #8, session follow-on incl. John's core select-keys) — content absent from main (audit: 0/30 core.vs lines); merge-tree clean; touches core + records, so it takes effect only with the train's closing pair relink — land it last in batch A.
- claude/bazel-session-hook-fix — LAND-A (companion to #8) — the build-gen session_hook tier-label fix (declared sister-leg targets are not overrides); audit lists it as landing-pending, reassigned to 1brc.

## LAND-B — perf (via Perf-C's compose; Perf-C is running batch B triage itself)

- perfc/compose-2 — LAND-B — Perf-C's active Composition 2 (merging p1-generic-paths et al.); lands as Perf-C's composed tip.
- perfc/wave8-scope — LAND-B — audit: partly landed (347/347 lines), 14 files (RUNBOOK/plans) absent; Perf-C owns the remainder.
- perfc/p1-generic-paths — LAND-B — audit: content absent, landing pending via Perf-C CPs (also feeding compose-2).
- perfc/p2-raw-reads — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/p3-numbers — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/p4-scopes — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/p4b-call-views — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/p5-seal — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/interop-long — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/kernel-u2-p5 — LAND-B — audit: absent, pending Perf-C CPs.
- perfc/dispatch-cost — LAND-B — PAR light-step records; perf stream, Perf-C owns.
- claude/perf-museum — LAND-B — audit: bench/museum work absent, landing pending (perf stream).
- claude/perf-museum-vs-runner — LAND-B — audit: museum .vs-runner work absent, landing pending.
- claude/perf-native-rows — LAND-B — audit: absent, landing pending (perf stream).
- claude/perf-jar-points — LAND-B — audit: absent, landing pending (perf stream); regenerates bazel/gen at its producer.
- claude/perf-endive-jit-teavm — LAND-B — audit: Track B design/build absent, landing pending (perf stream).
- perfb/tatwd-attribution — LAND-B — TATWD attribution banked (D59 named); the enqueue fix rides the perf stream (CP28 route).
- claude/determined-thompson-4gk3bm — LAND-B — verified firsthand: 1 patch not on main (museum: every run names its workers, 2026-11-27); museum work, perf stream.

## LAND-C — release DX (R1–R7; each lands only once its fresh-checkout walkthrough is green)

- release/r1-cli — LAND-C (R1) — active today; bazel/gen regenerated at its producer on the branch.
- release/r2-dev-loop — LAND-C (R2) — active today; integration merged in; 1brc reports the R2 walkthrough running.
- bazel-grok/jolt-clj-body-r3-lib — LAND-C (R3) — R3 library work in progress (audit: landing pending); walkthrough receipts on the branch.
- bazel-grok/jolt-clj-body-r3-lib-int — LAND-C (R3) — R3 composed on the Wave 7 tip; checks green per its head commit (gen-fresh PASS x2, caps-drift GREEN).
- release/r4-dist — LAND-C (R4) — DISTRIBUTION.md + runnable-jar rows + walkthroughs on the branch.
- bazel-grok/jolt-clj-body-r5-installer — LAND-C (R5) — INSTALLERS.md re-derived on the universal C launcher (vs-aot).
- release/r6-examples — LAND-C (R6) — examples + lint receipts on the branch.
- claude/bazel-invs-engine — LAND-C (R7) — the in-VS engine with the stand-in removed on purpose (audit: landing pending); gate is cohost's real engine under R4, per the R0 plan.

## LANDED-INTEGRATION — goes to main in push #2

- claude/zealous-lamport-t99phl — the integration branch itself — main + the endive-JIT landing (6aff6fd6b5); push #2 fast-forwards main to it after batches A–C compose.
- claude/perf-endive-jit — LANDED-INTEGRATION — content landed on integration at 6aff6fd6b5 (landing receipts on perfc/land-endive-jit); the branch tip has since advanced with further emitter commits — Perf-C to say whether those ride batch B or a later train.

## PLAN/DOCS

- toby/bazel-plan — PLAN/DOCS — the campaign plans incl. the R0 release plan (docs/release/PLAN.md, pushed 2026-11-30); docs-only by design, never merged to main.
- claude/bazel-plan-w0a-corrections — PLAN/DOCS, FOLD-INTO-PLAN — 4 commits of §0 census corrections to IMPL-PLAN.md; Toby folds them into toby/bazel-plan (close-out item 13).
- claude/bazel-main-merge-preview — PLAN/DOCS — ds-lanes' item-15 preview/audit branch; its only delta is the audit document, which is the deliverable (refreshed post-main 13:45 ET).

## MAILBOX — living comms branches, not code

- toby/coordinator-updates — MAILBOX — the coordinator feed (UPDATES.md).
- toby-coord — MAILBOX — coordinator reply branch.
- toby-coordinator-updates — MAILBOX — the old coordinator-updates branch, superseded as a feed by toby/coordinator-updates.
- bazel-grok/1brc — MAILBOX — seat mailbox (carries the R2 gate status posts; R2 code is on release/r2-dev-loop).
- bazel-grok/cohost — MAILBOX — seat mailbox.
- bazel-grok/compiled-hosts — MAILBOX — seat mailbox.
- bazel-grok/ds-lanes — MAILBOX — seat mailbox.
- bazel-grok/eve-release — MAILBOX — seat mailbox (carries the run-cache must-land post; the fix is on claude/fix-run-cache-key).
- bazel-grok/jolt-clj-body — MAILBOX — seat mailbox.
- bazel-grok/teavm-driver — MAILBOX — seat mailbox.
- perfb/coordinator-updates — MAILBOX — Perf-B feed.
- perfc/coordinator-updates — MAILBOX — Perf-C feed (carries the batch B triage posts).
- grok/1brc-mailbox — MAILBOX — lane mailbox.
- grok-mb — MAILBOX — lane mailbox.
- grokmb — MAILBOX — lane mailbox (Nov 25 census check-ins).
- landing-mb — MAILBOX — coordinator-reply mailbox branch.
- claude/modest-franklin-h788yi — MAILBOX — coordinator session branch; verified firsthand: its 5 commits not on main are coordinator replies / merge announcements, and its code merges already landed on integration (the pure-VS tool deletions came in through them, per the audit).

## SUPERSEDED — content carried by a named landing, rework or branch

- claude/bazel-w2-engine — SUPERSEDED — own-digest/set-action keys reworked onto integration (03e7d13d69, 4595bf99f2); BRANCH-MAP + audit.
- claude/bazel-w2-gate — SUPERSEDED — real-fixture EXPECTED keys reworked onto integration (audit).
- claude/bazel-w3-engineb-keys — SUPERSEDED — ENGINE-B key table landed as bazel/rules_vs/docs/evidence + toolchain/check-key-table.vs (BRANCH-MAP).
- claude/bazel-w3-genfresh — SUPERSEDED — generated build/targets.edn only; regenerated since (BRANCH-MAP + audit).
- claude/bazel-w3-fixture — SUPERSEDED — audit classes it superseded; BRANCH-MAP notes one unlanded fixture-keys test — owner re-cuts it onto main only if still wanted.
- claude/bazel-w6-gate — SUPERSEDED — the Wave 6 gate tree; Wave 6 landed on main via integration (audit).
- claude/bazel-w7-jvm-runner — SUPERSEDED — W7-B prep receipts; Wave 7 landed on main (audit).
- claude/bazel-w7-landing-preview — SUPERSEDED — landing preview for the Wave 7 tree now on main.
- claude/bazel-w7-landing-preview2 — SUPERSEDED — same, rebased iteration.
- claude/bazel-w7-landing-preview3 — SUPERSEDED — same, on the perf-landed tip.
- claude/bazel-w7-landing-preview4 — SUPERSEDED — same; the Wave 7 landing of record is on main.
- claude/bazel-item14-battery — SUPERSEDED — the item-14 gate-battery branch, re-pinned to the Wave 7 tip; item 14 is covered per-landing (audit).
- bazel-grok/jolt-clj-body-consolidate — SUPERSEDED — jolt-clj-body's catch-up/diff tree (BRANCH-MAP's own words: not the landing tree of record); batch A takes the must-land items from their producer branches per the post-main audit.
- bazel-grok/jolt-clj-body-w4lp — SUPERSEDED — by claude/bazel-w4-landing-preview / the Wave 4 landing (BRANCH-MAP).
- bazel-grok/jolt-clj-body-w6 — SUPERSEDED — check-world! defect evidence, resolved by -w6-enforcer / the W6 gate (BRANCH-MAP).
- bazel-grok/jolt-clj-body-w6-enforcer — SUPERSEDED — W6 enforcer receipts; Wave 6 landed (audit).
- bazel-grok/jolt-clj-body-w67-preview — SUPERSEDED — W6+7 preview receipts for trees now on main (audit).
- bazel-grok/jolt-clj-body-w7-preview — SUPERSEDED — W7 preview receipts (audit).
- bazel-grok/jolt-clj-body-w7-preview-r2 — SUPERSEDED — W7 preview r2 receipts (audit).
- bazel-grok/jolt-clj-body-w7gate — SUPERSEDED — W7 gate job filings; Wave 7 landed (audit).
- bazel-grok/jolt-clj-body-w7-gate-b — SUPERSEDED — W7 gate-b receipts (audit).
- bazel-grok/jolt-clj-body-w7-int — SUPERSEDED — Wave 7 integration receipts on the landed tree (audit).
- perfc/land-endive-jit — SUPERSEDED — the landing vehicle whose content is on integration at 6aff6fd6b5.
- claude/perf-par-seed — SUPERSEDED — audit content table: 223/223 added lines present on integration (par-seed landing c5f6bec8e1).
- perfc/par-seed — SUPERSEDED — same content, Perf-C's copy (audit).
- claude/perf-mapcat-c11 — SUPERSEDED — the mapcat fix landed via 696d0f9333 / the C11 landing (3bfc095e); the branch's remainder is receipts (audit).
- perfc/vec-source — SUPERSEDED — audit: 347/347 lines present (content in via the zh-sp/C11 landings).
- perfc/base — SUPERSEDED — audit: 1499/1499 lines present on integration.
- grok/keyed-state-z — SUPERSEDED — keyed-state steps 1–4 landed (record_bodies 204.01 → 24.00); audit: present by rework.
- grok/par-carry-z — SUPERSEDED — audit: 3713/3920 lines present by rework, remainder is the PAR evaluation tree; superseded unless Perf-C names a gap.
- grok/main-perf-z — SUPERSEDED — CP20 handover/scoreboards; content present by rework (audit).
- grok/par-fused-reduce-z — SUPERSEDED — audit: landed by rework (17/17).
- grok/par-fused-reduce — SUPERSEDED — pause-point report + probes; content present by rework (audit).
- grok/fast-lines-z — SUPERSEDED — audit: present by rework.
- grok/fast-lines — SUPERSEDED — audit: present by rework (307/355; remainder superseded by later reworks unless Perf-C names a gap).
- grok/static-binding-vecs-z — SUPERSEDED — audit: present by rework; SBV work landed through the perf CPs.
- grok/static-binding-vecs — SUPERSEDED — audit: present by rework.
- grok/transducers-rewrite-z — SUPERSEDED — transducers B-1 landed on the rewrite profile; audit: present by rework.
- grok/transducers-zhsp-z — SUPERSEDED — zh-sp gap work; audit: present by rework (1054/1197).
- grok/shape-museum-z — SUPERSEDED — museum census on a rebased builder; the museum is the measurement surface on main (audit).
- grok/zero-heap — SUPERSEDED — zero-heap content in via the C11/zh landings; audit: 182/182 lines present.
- perfb/line-view — SUPERSEDED — audit: landed by rework (45/45).
- perfb/fuse-ab — SUPERSEDED — audit: landed by rework (27/30).
- perf-eval — SUPERSEDED — Nov 24 evaluation of the four perf lanes; findings carried into the perf landings.
- perf-eval-all — SUPERSEDED — same evaluation series (fixes to the carried lanes, pre-probe).
- perf-eval-with-fastlines — SUPERSEDED — same evaluation series (SBV arm switch + reports).
- pair14-build — SUPERSEDED — Nov 16 pair-production staging; the pair line is on main, current pair relinked at be02501046.
- pair15-build — SUPERSEDED — Nov 16 pair staging (venue-built pair archive), same reason.
- pair16-build — SUPERSEDED — Nov 16 pair staging, same reason.
- lane/pair18b — SUPERSEDED — Nov 18 settled pair staging, same reason.
- lane/pair19 — SUPERSEDED — Nov 19 settled pair staging, same reason.
- lane/pair20 — SUPERSEDED — Nov 19 settled pair staging, same reason.
- claude/1brc-fixed-costs-4xc6x4 — SUPERSEDED — verified firsthand: 7 patches not on main, all Nov 16 pair-9-era C-host/mesh work; the C embedder + mesh hosts are on main in their current form.

## WIP — not ready; named gap

- binary-finish — WIP — the binary-native finish (streaming-sha record digest); gap: its eve-side push waits for John's word, and the Nov 25 binary-finish merge was convicted defective (9 mixed-parent definitions) with the repair run on J — no corrected landing has been posted.
- spike/binary-native — WIP — verified firsthand: 6 patches not on main (Phase 2: BINARY_LEAF kernel kind, rt-bin-* rows, miniature proofs); gap: spike implementation never landed and the line moved to binary-finish, which is itself held (above).
- perfc/interop-long-remint-wip — WIP — the branch's own head subject: "WIP, not landable" (re-mint narrowed by canon-int's second form); Perf-C to finish or drop it inside batch B.
- perfb/eve-prune-wip — WIP — audit: "WIP (unverified, do not land): link only the eve a program reaches"; owner decides.
- perf-worker/c12-census-z — WIP — head subject: the census attempt was blocked by a launcher syntax error at its pin; the census never completed.
- claude/epic-gauss-plitax — WIP — verified firsthand: 3 patches not on main (vs-aot unnamed-module object-cache fix; eve-stream mint session form; a merge); gap: two small toolchain fixes picked up by no landing — owner (C7 seat) to re-cut onto main or name them into batch A / R4.
- d3-quota — WIP — verified firsthand: 1 patch not on main (core.vs corpus: a view's mapcat over a range stops at the quota); gap: its own subject says UNPROVEN on a pair — a core change needs the pair proof before it can land.
- claude/awesome-sagan-ri6xi7 — WIP — verified firsthand: 6 patches not on main (Nov 16 test-xfail repros: eve.flat.chunk walls, session-macros shadowing); gap: xfail repros only — whether the walls still stand at main is unverified.
- lane-m/vs-flat-analysis — WIP (provisional) — Nov 16 lane-M analysis/status branch (42 commits); verified firsthand: not an ancestor of main or of release/vs; gap: content not fully reconciled (see "could not determine").
- lane-m/vs-flat-validation — WIP (provisional) — Nov 16 macro-history/validation branch; same gap as above.
- lane-m/vendoring-auto — WIP (provisional) — Nov 16 eve-pin vendoring bumps; the vendoring itself landed in another form (the Nov 28 eve-mint main merge), but this branch is not an ancestor of it; same reconciliation gap.
- lane-m/vs-session-macros — WIP (provisional) — Nov 16 session-macro launcher branch; same reconciliation gap.

## ABANDON? — proposals only; John decides, nothing is deleted on this triage

- claude/bazel-w3-sisters — ABANDON? — the audit's reading: a receipts trail (W3-D-5 fetch-by-digest job + gate claim), 0 code files outside docs/lanes, conflicting in 9 files with integration's newer W3-D shape (bb5a2fe8d1); "probably abandoned — the owner (cohost) confirms."

## The two unowned branches — content classification (release/vs, release/vs-collation)

- release/vs — SUPERSEDED (already on main; nothing to land) — verified firsthand: the branch tip (2235da1c9d, 2026-11-19, an eve.hamt records commit) is an **ancestor of main**: rev-list main..release/vs = 0, git cherry main release/vs = 0, diff vs main empty. It is the old Eve-vendoring release line whose content reached main through the Nov 28 route-(a) eve-mint merge and the Wave landings. The coordinator's count of 91 does not reproduce against current main — it must have been taken against an older main or in the reverse direction. Recommendation: no landing; retire the branch name on John's word.
- release/vs-collation — SUPERSEDED (already on main; nothing to land) — verified firsthand: likewise an ancestor of main (rev-list = 0, cherry = 0, tip 5ba6c7a5e4). A 3-commit collation line on top of the same release history, fully contained in main. Recommendation: no landing; retire on John's word.

## Recommended batch A landing order

1. claude/bazel-w4-basilisp-grant (#5) — clean, one-purpose, no generated files.
2. bazel-grok/compiled-hosts-rules-vs (#3, tagger) — clean; 19 new files, no overlap with the rest of the batch.
3. claude/bazel-w6-host-dispatch (#6, w6b-parse-bep) — clean; new tool file only.
4. claude/bazel-session-hook-fix (companion) — before #8, so the session tier labels are right when the follow-on's contract test runs.
5. bazel-grok/jolt-clj-body-w7 (#2, jar consumer) — conflicts only in generated files; regenerate bazel/gen + build/proof on the merged tree.
6. claude/fix-run-cache-key (#1, run cache) — one generated conflict (gen.manifest), resolve by regenerating; the branch was re-merged onto current integration today, so take its current tip, not the census tip.
7. claude/bazel-w4c-go-jank (#4) — the glojure.edn stale-copy conflict resolved per BRANCH-MAP (integration body + :w4c-pin), then regenerate.
8. claude/bazel-w2-session (#8, session follow-on + select-keys) — last in batch A: it carries core + records and only takes effect with the train's closing pair relink.
9. claude/bazel-w6b-bep-rehearsal (#7) — only if reopened (open question 2); its build_dispatch.vs conflict is non-mechanical and goes against w6-prep's producer fix, so it composes by hand or not at all.

After A: batch B as Perf-C posts its composed green tip (perfc/compose-2 line), then batch C unit by unit as each walkthrough goes green; one pair relink at the very end (it is what makes #8 and any other core/records content take effect), then main push #2.

## Open questions only John can answer

1. binary-finish / the eve streaming-sha: the branch exists only in J's local store and its push to public SeniorCareMarket/eve has been held for your word — does Release 2 wait for it, or does the train leave without it?
2. Must-land #7 (Bazel 8 real-BEP reading): the producing lane was cancelled at 7:15 AM ET — reopen it for the train, or drop the item from batch A?
3. Branch retirements (deletion is never this triage's call): claude/bazel-w3-sisters (ABANDON? above), release/vs and release/vs-collation (fully on main), and the 53 SUPERSEDED branches as a set — retire them, or keep them as the campaign's paper trail?

## What I could not determine

- lane-m/vs-flat-analysis, lane-m/vs-flat-validation, lane-m/vendoring-auto, lane-m/vs-session-macros: I verified they are **not** ancestors of main or of release/vs, but I did not run a full patch/content reconciliation of their Nov 16 commits (42 + 9 + 5 + 1) against main — on this blobless partial clone that check fetches every blob and did not finish in bounded time. Their WIP verdicts are provisional on the lane-M owner confirming nothing unique remains; the vendoring they fed is on main in the eve-mint form, but I cannot say branch-by-branch that every commit is covered.
- The grok/* and perfb/* SUPERSEDED readings rest on ds-lanes' audit content table (plain rev-list + line-presence, by the audit's own method note), not on my own re-derivation; where the audit said "superseded unless the perf owner names a gap," Perf-C's batch B triage is the confirming pass.
- claude/perf-endive-jit: the landing on integration (6aff6fd6b5) is verified; whether the branch's post-landing emitter commits are meant for this train or the next is Perf-C's call, not determinable from the branch alone.
