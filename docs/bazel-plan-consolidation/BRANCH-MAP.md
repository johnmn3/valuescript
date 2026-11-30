# Bazel build-out — branch map and consolidation (jolt-clj-body, W4-D seat)

Snapshot: `git ls-remote` 2026-11-30 02:13 AM ET, re-verified 02:54 AM ET on johnmn3/valuescript, re-checked before push.
Integration (`claude/zealous-lamport-t99phl`) = `9c8cd10153` (Wave 4 landed 1:02 AM ET; Wave 5 met). `main` is an ancestor of integration; nobody pushes to main.
Consolidated catch-up tree: `bazel-grok/jolt-clj-body-consolidate` (cut from 9c8cd10153). It is a **catch-up tree for everyone to diff against — NOT the official landing preview.** Per the coordinator (2:16 AM ET) the landing tree of record for Waves 6+7 will be compiled-hosts' `claude/bazel-w67-landing-preview` (integration + w6-prep + w6-gate + w7-gate). At 02:19 AM ET that branch does **not exist on the remote yet**; once it does, everything under "Missing from the gate trees" below must be on it or be named as a defect.

Method (box, plain git): for every `claude/bazel-*`, `bazel-grok/*`, `toby/*` branch — tip, last commit (ET), ancestry vs integration,
`git cherry integration branch` (patch-id, so cherry-picks count as present), the same against the W6 gate and W7 gate tips, then a
content check (added lines of each unmatched commit looked up in integration / W6 gate / W7 gate) so reworked-and-landed features are not
reported as lost. Stale-copy check: for files a branch touched since its merge-base, is the branch's blob an older version of a file that
another lane (or integration) has since changed, with the newer commit not reachable from the branch?

Gate trees at the snapshot: **W6 gate** `claude/bazel-w6-gate` = `b65b5d38d1` (eve-release, 02:40 AM ET re-filing for Toby; code tip 6e7fb3cc0b includes W4-D 763c8892fb and W6-A c7ba013a44).
**W7 gate** `claude/bazel-w7-gate` = `b687ca58a0` (cohost, 02:30 AM ET; JOB-W7G-1 amended to code tip 6ceb44920d, which includes jar-caps d466e2883d).

## Counts (62 branches: 59 Bazel-pattern + 3 perfc/*; `claude/bazel-w67-landing-preview` not yet on the remote)

| Status | Count |
|---|---|
| landed (ancestor of integration) | 20 |
| superseded (patches reworked onto integration, or replaced by a newer branch) | 7 |
| in W6 gate (not yet on integration) | 7 |
| in W7 tree (not yet on integration) | 6 |
| live-unlanded (features on no gate tree) | 10 — 6 now in the consolidate tree, 3 left out (defects), 1 docs (plan) |
| plan, docs-only by design | 1 |
| mailbox / coordinator feed (never land) | 8 |
| perf seat (inventory only) | 3 |
| stale-copy risk (overlapping flag) | 9 |

## Map

Owner = seat, from the coordinator feed and the mailboxes. Times ET (Nov 29 unless marked 11-30).

| Branch | Owner | Tip | Last commit | Status | Unlanded features | Recommended action |
|---|---|---|---|---|---|---|
| claude/zealous-lamport-t99phl | Toby (integration) | 9c8cd10153 | 11-30 01:02 | integration | — | base for every gate merge |
| claude/bazel-main-merge-preview | ds-lanes | 9c8cd10153 | 11-30 01:02 | landed (= integration) | — | ds-lanes' item-15 integration→main preview, in progress; no one pushes to it but ds-lanes, nobody pushes main |
| claude/bazel-w0-cap-registry | coordinator | 3720a9be03 | 11-28 18:54 | landed | — | none (may be archived by owner) |
| claude/bazel-w0-census | coordinator | 0bbaf63e7f | 11-28 15:48 | landed | — | none |
| claude/bazel-w1-gen | ds-lanes | 246fa0f605 | 06:10 | landed | — | none |
| claude/bazel-w1-keys | compiled-hosts | fa9ac42491 | 11-28 22:03 | landed | — | none |
| claude/bazel-w1-model | eve-release | becf669238 | 01:28 | landed | — | none |
| claude/bazel-w1-proof | ds-lanes | bd84397de7 | 11-28 21:47 | landed | — | none |
| claude/bazel-w2-cas | ds-lanes / teavm-driver | 5a9bd1e3c1 | 07:10 | landed | — | none |
| claude/bazel-w3-starlark | eve-release | c362776004 | 14:28 | landed | — | none |
| claude/bazel-w3-vs-sister | coordinator | 03a3b4f7fb | 12:53 | landed | — | none |
| claude/bazel-cap-p1 | compiled-hosts | 3f87217af5 | 20:01 | landed | — | none |
| claude/bazel-linker-latency | eve-release | 5c9add08ae | 16:07 | landed | — | none |
| claude/bazel-w4-basilisp | 1brc | 733f486577 | 17:34 | landed | — | none |
| claude/bazel-w4-teavm | teavm-driver | b85aa704c2 | 14:33 | landed | — | none |
| claude/bazel-w4-teavm-b | teavm-driver | 1128747c21 | 17:56 | landed | — | none |
| claude/bazel-w4-landing-preview | compiled-hosts | d8eb4779fe | 22:06 | landed | — | none |
| claude/bazel-w4-drift-tree | jolt-clj-body | df6ca1c974 | 22:52 | landed | — | none |
| claude/bazel-w4-runtime-grant | ds-lanes | e6f331f33e | 21:29 | landed | — | none |
| bazel-grok/jolt-clj-body-w4d | jolt-clj-body | f02dc86af0 | 22:52 | landed | — | none |
| toby/collate | Toby | c0ef9d1e40 | 11-27 12:33 | landed | — | none |
| claude/bazel-w2-engine | 1brc (W2-B) | fd909245cf | 12:41 | superseded | own-digest/set-action keys reworked on integration (03e7d13d69, 4595bf99f2); `build_engine_real_keys_test.vs` never landed | drop: superseded by 03e7d13d69 — owner confirms the real-keys test is covered by wave2_gate |
| claude/bazel-w2-gate | 1brc (W2-B) | d7c55e8104 | 12:42 | superseded | real-fixture EXPECTED keys (reworked on integration) | drop: superseded by integration's wave2_gate |
| claude/bazel-w3-engineb-keys | ds-lanes | 7848c9431a | 12:24 | superseded | ENGINE-B key table landed as `bazel/rules_vs/docs/evidence/w3/ds-lanes-ENGINE-B-key-table.edn` + `toolchain/check-key-table.vs` | drop: superseded |
| claude/bazel-w3-genfresh | teavm-driver | d40842f9ba | 13:56 | superseded | generated `build/targets.edn` only | drop: generated, regenerated since |
| claude/bazel-w3-fixture | 1brc | 737114bf78 | 12:42 | superseded (one test unlanded) | `test/vs/build/w3_fixture_keys_test.vs`, `test-fixtures/build/mini/README.md` never landed; carries old Starlark tools (stale copy) | owner: re-cut the test onto integration if still wanted, else drop |
| bazel-grok/jolt-clj-body-w4lp | jolt-clj-body | 19d668becf | 21:38 | superseded | — (coordinator 10:00 PM: compiled-hosts' preview is of record) | drop: superseded by claude/bazel-w4-landing-preview; carries old W4-C files |
| bazel-grok/jolt-clj-body-w6 | jolt-clj-body | 14ffe7d476 | 23:26 | superseded | check-world! defect evidence (resolved) | drop: superseded by -w6-enforcer / W6 gate |
| claude/bazel-w6-gate | eve-release | b65b5d38d1 (code 6e7fb3cc0b) | 11-30 02:40 | in W6 gate (gate tree) | the whole W6 set | land after Toby's W6 run; carries the DRAFT W6B-1.md (newer FILED copy on w6-host-dispatch a5b7f23ef3) — take it |
| claude/bazel-w6-prep | eve-release | 92521fffab | 11-30 01:35 | in W6 gate | real-BEP fixes, §2.3 | lands with the W6 gate |
| claude/bazel-w6-lpy-rehearsal | 1brc (W6-A) | c7ba013a44 | 22:21 | in W6 gate | :lpy spawn path | lands with the W6 gate |
| claude/bazel-w6-reload | eve-release | 6f5e50a09d | 20:58 | in W6 gate | item 11 reload | lands with the W6 gate |
| claude/bazel-w6-guest-actions | teavm-driver (W6-C) | ebbb9b3ade | 17:56 | in W6 gate | vs.build-guest | lands with the W6 gate |
| claude/bazel-w6b-teavm-rehearsal | teavm-driver (W6-B) | e3f9050511 | 23:34 | in W6 gate · stale-copy risk | — | do not merge the branch directly: it carries pre-cap-p1 `src/vs/host/{frame,roots,wasi}.vs` (newer: e19cedd373, aeaa075888 on integration); rebase onto integration before next push |
| claude/bazel-linker-gate-at-bar | eve-release | f9aa163859 | 17:41 | in W6 gate | item 10 check-link-latency | lands with the W6 gate |
| claude/bazel-w7-gate | cohost | b687ca58a0 (JOB-W7G-1 amended to code 6ceb44920d; not run or filed here) | 11-30 02:30 | in W7 tree (gate tree) · stale-copy risk | the whole W7 set | **must regenerate `build/proof.edn`** (check-caps-drift RED ×6, reproduced below) and **must take bazel-grok/jolt-clj-body-w7** (jar consumer side) |
| claude/bazel-w7-invs-runner | 1brc (W7-C) | a6b4f236b5 | 11-30 01:18 | in W7 tree · stale-copy risk | — | carries 13 pre-landing W4-D files (b7400849a8: build-proof/-lock/check-* .vs, mini lock/caps, build_drift_test); W7 gate resolved them to integration — rebase onto integration before next push |
| claude/bazel-w7-invs-runner-b | 1brc (W7-C) | 6ac949290c | 22:01 | in W7 tree · stale-copy risk | — | same 13 W4-D copies + older invs_runner/invs-wasmtime than 20089d73fa; drop after W7 lands (superseded by invs-runner) |
| claude/bazel-w7-jvm-runner | teavm-driver (W7-B) | e2a6e87a95 | 23:48 | in W7 tree · stale-copy risk | — | same W4-D copies; rebase onto integration before next push |
| claude/bazel-w7-jar-caps | 1brc (W7-A) | d466e2883d | 11-30 02:03 | in W7 tree | — | lands with the W7 gate |
| claude/bazel-w7-jar-caps-wip | 1brc (W7-A) | d466e2883d | 11-30 02:03 | in W7 tree (= jar-caps) | — | drop: identical to claude/bazel-w7-jar-caps |
| bazel-grok/compiled-hosts-rules-vs | compiled-hosts (W3-C) | c034a04be0 | 16:53 | **live-unlanded → in consolidate** | **W3-C VS Layer-1 tagger** (`rvs/tagger.vs`, `rvs/tags_vs.vs`, worker split rvs.action/deps/harness/rule, `tools/determinism.vs`, `bazel/rules_vs/test` 5 suites) — "WAVE 3 GATE (W3-C) declared GREEN" but never reached integration (1,091 added lines, 0 present) | owner: confirm still wanted; if so put it in the next gate (merges text-clean onto integration) |
| claude/bazel-w3-sisters | cohost (W3-D) | 94310010a9 | 16:15 | **live-unlanded, left out** | W3-D-5 venue fetch-by-digest job + PASS fold + lane gate claim; later CAS `ac/` entries | DEFECT: conflicts in 9 files with integration's newer W3-D shape (bb5a2fe8d1) — owner rebases onto integration |
| claude/bazel-w2-session | ds-lanes (W2-C) | 711234812e | 13:03 | **live-unlanded, left out** | session-hook tier contract + overhead fix (52d121f2e4), relink receipts, **core `select-keys` records (6360ca7b32, John 10:08 AM ET)** | feed: "Session follow-on — NOT LANDED". Owner rebases onto integration and files it as its own landing; not merged here (core records) |
| claude/bazel-w4-basilisp-grant | 1brc (W4-B) | 5ae0e446e2 | 23:11 | **live-unlanded → in consolidate** | 5ae0e446e2 drops the stray `{:vs/lang true}` from 5 test ns (the W4-B defect W4-D logged); 21dc3c1f48 narrowed-runtime box receipt | must be in the next gate (Wave 4 follow-up) |
| claude/bazel-w4c-go-jank | ds-lanes (W4-C) | 4f254cccd0 | 11-30 01:46 | **live-unlanded → in consolidate** · stale-copy risk | venue fixes e34ea028b4 (D/E/E2), 5339c11556 JankCpp HOME, 4f254cccd0 em-dash fix, re-filed jobs | must be in the next gate; its `cas-standin/manifests/glojure.edn` is a pre-bb5a2fe8d1 W3-D copy — rebase onto integration before next push |
| claude/bazel-w6-host-dispatch | compiled-hosts (W6-B) | a5b7f23ef3 | 23:31 | **live-unlanded → in consolidate** | FILED JOB W6B-1, `toolchain/w6b-parse-bep.vs` — not in the W6 gate | must be in the W6 gate (merges clean) |
| claude/bazel-w6b-bep-rehearsal | ds-lanes (W6-B) | a2a9faf28b | 11-30 00:08 | **live-unlanded, left out** · stale-copy risk | 36fa7643b5 Bazel 8 real-BEP reading + `test/vs/fixtures/bep/bazel8/*`; JOB W6B-1 docs | DEFECT: `src/vs/build_dispatch.vs` conflicts with w6-prep's producer fix 92521fffab (non-mechanical); also carries pre-cap-p1 host/*.vs. Owner rebases onto the W6 gate and keeps only what 92521fffab lacks |
| bazel-grok/jolt-clj-body-w6-enforcer | jolt-clj-body | e67dfc0fab | 11-30 01:41 | in W6 gate (763c8892fb) + receipts → in consolidate | gates.txt / suites.txt receipts | none (receipts ride the consolidate tree) |
| bazel-grok/jolt-clj-body-w7 | jolt-clj-body (W4-D/W7-A) | 198f514371 | 23:38 | **live-unlanded → in consolidate** | **jar consumer side bbcf2432cc** (dep `META-INF/vs/caps.edn` as leaf facts, lockfile pin, over-budget failure, `jar_consumer_caps_test.vs`); W7 fixture census c7b913eb56 | **must be in the W7 gate** |
| claude/bazel-plan-w0a-corrections | 1brc | 3e20562427 | 17:48 | live-unlanded (plan docs) | 3e20562427 §0 census corrections to IMPL-PLAN.md — not on toby/bazel-plan | Toby folds it into toby/bazel-plan |
| toby/bazel-plan | Toby | bd9325cd0a | 15:31 | plan (docs-only) | — | by design not merged to integration |
| bazel-grok/1brc · cohost · compiled-hosts · ds-lanes · eve-release · jolt-clj-body · teavm-driver | each seat | (moving) | 11-30 | mailbox | receipts/evidence only (e.g. jolt-clj-body `docs/w3a-venue-prep/`, eve-release REPORT-W3-B.md) | never land; never re-clone or delete a mailbox clone |
| toby/coordinator-updates | Toby | (moving) | 11-30 | coordinator feed | — | never land |
| perfc/par-seed | Perf-C (new seat) | bdd86a3ca2 | 11-30 02:18 | perf lane (inventory only) | 63 perf commits on integration 9c8cd10153 (bench/perfc, records harvest) — not Bazel | none from this lane; Perf-C owns it |
| perfc/base · perfc/coordinator-updates | Perf-C | 4effd86f12 · 6db2f71acc | 11-30 02:18 | perf base / feed | — | inventory only |
| claude/bazel-w67-landing-preview | compiled-hosts | — | — | **not on the remote at 02:19 AM ET** | — | becomes the W6+W7 landing tree of record when posted; check it against the list below |

Named in the feed but not on the remote: `claude/c7-eve-on-main`, `toby/digest-streaming-sha`, `toby/streaming-sha` (the eve streaming-sha push is to SeniorCareMarket/eve), `bazel-grok/compiled-hosts-rules-vs-style`.

## Stale-copy risks (file · branch copy · newer producer commit)

| Branch | Files | Newer version at |
|---|---|---|
| claude/bazel-w7-invs-runner, -invs-runner-b, -jvm-runner | `toolchain/{build-proof,build-lock,check-caps-drift,check-build-lock}.vs`, `src/vs/toolchain/{build_proof,build_model}.vs`, `test-fixtures/build/mini/{bazel.lock,bazel.vs,caps.inferred,caps.modules,caps.proof}.edn`, `test-fixtures/caps-drift/make-fixtures.vs`, `test/vs/build_drift_test.vs` (copied by b7400849a8) | W4-D on integration (a2bedc00dc, f02dc86af0, d894977f3d, ff6c7ec1ad); caps.{modules,proof}.edn at W4-D 763c8892fb; build_model.vs at W4-D bbcf2432cc |
| claude/bazel-w7-invs-runner-b | `src/vs/toolchain/invs_runner.vs`, `toolchain/invs-wasmtime.vs` | W7-C 20089d73fa (in W7 gate) |
| claude/bazel-w7-gate (before 6ceb44920d) | `test/vs/build_jar_test.vs` | W7-A 4249fb0f94 — now fixed by the jar-caps fold |
| claude/bazel-w7-gate | `build/proof.edn` (generated) missing 6 artifacts | regenerate: `build-proof --tree` |
| claude/bazel-w6-gate | `docs/bazel-lanes/w6-host-dispatch/job-requests/W6B-1.md` (DRAFT from 5bfdc33e06) | W6-B a5b7f23ef3 (FILED) |
| claude/bazel-w6b-bep-rehearsal, -w6b-teavm-rehearsal | `src/vs/host/{frame,wasi}.vs`, `src/vs/host/roots.vs` | cap-p1 e19cedd373, aeaa075888 (integration) |
| claude/bazel-w6b-bep-rehearsal | `src/vs/build_dispatch.vs`, `test/vs/build_dispatch_test.vs` | w6-prep 92521fffab |
| claude/bazel-w4c-go-jank | `lanes/sister-runtimes/cas-standin/manifests/glojure.edn` | W3-D shape via bb5a2fe8d1 (integration) |
| claude/bazel-w3-fixture | `toolchain/{build-starlark,check-build-gen-fresh}.vs`, `src/vs/toolchain/{build_starlark,bazel_parse_check}.vs` + tests | integration (W3-B/W3 landing) |
| bazel-grok/jolt-clj-body-w4lp | `bazel/rules_vs/docs/W4C-JOB-REQUESTS.md`, `test/vs/rules_vs_w4c_static_test.vs` | W4-C 4a8433f92e / 5339c11556 |

## The consolidate tree (bazel-grok/jolt-clj-body-consolidate)

Cut from integration 9c8cd10153; merged in wave order (each merge commit carries its provenance):
1. W3 — `bazel-grok/compiled-hosts-rules-vs` @ c034a04be0 (W3-C tagger): text-clean.
2. W4 — `claude/bazel-w4-basilisp-grant` @ 5ae0e446e2: clean. `claude/bazel-w4c-go-jank` @ 4f254cccd0: one stale-copy conflict, glojure.edn → integration's W3-D body (bb5a2fe8d1) + W4-C's `:w4c-pin` block.
3. W6 — `claude/bazel-w6-gate` @ 6e7fb3cc0b: clean. `claude/bazel-w6-host-dispatch` @ a5b7f23ef3: clean (FILED W6B-1 supersedes the gate's draft). `bazel-grok/jolt-clj-body-w6-enforcer` @ e67dfc0fab: receipts.
4. W7 — `claude/bazel-w7-gate` @ cd42f74ce2 then @ 6ceb44920d (generated-only conflicts). `bazel-grok/jolt-clj-body-w7` @ 198f514371, `claude/bazel-w7-jar-caps` @ eeac2792a8, `claude/bazel-w7-jar-caps-wip` @ f1664e8705: caps.{modules,proof}.edn conflicts resolved to the producer's newest (W4-D 763c8892fb; the branches had not changed them since their bases).
5. Regenerated with the lane tools: build-gen (548 targets), build-starlark (55 files, stamp 08562365…), build-proof --tree (383 artifacts, 0 unknown).

Left out (defects for the producing lane): `claude/bazel-w3-sisters` (9-file conflict), `claude/bazel-w6b-bep-rehearsal` (build_dispatch.vs vs 92521fffab), `claude/bazel-w2-session` (core records; its own landing). Not merged as redundant: everything already an ancestor of integration or of a gate tree.

Later docs-only folds: `claude/bazel-w6-gate` @ b65b5d38d1 (W6-GATE re-filing + box logs) and `claude/bazel-w7-gate` @ b687ca58a0 (JOB-W7G-1 amended); gen-fresh, caps-drift and build-lock re-checked green after them.

### Checks on the consolidate tree (grok box, 02:10–02:56 AM ET; wasmtime 45.0.1; box load 9–23, eve-release's W6 battery running alongside)

| Check | Result |
|---|---|
| records check | definitions 18,634 · **stale 0 · doubled 0** · untagged 0 · unpriced 0 |
| check-build-gen-fresh | **PASS** both halves (targets.edn, Starlark tree) |
| check-caps-drift (tree) | **GREEN** 379 wasm artifacts, all with a proven set · 2 caps roots, 9 legs · 6 EXPECT-RED dirs skipped |
| check-caps-drift --root mini | **GREEN** 8 legs (0 manifest-only with out/ staged; 8 manifest-only on a clean checkout) |
| check-build-lock | **GREEN** 2 lockfiles verify |
| build-proof --package mini | **PACKAGED 8/8**, :lpy PROVEN (narrowed runtime aa68165b… staged from the W4-D rehearsal tree; not in git); caps.proof.edn byte-identical |
| build-lock verify mini | **PASS** |
| build-proof --tree | 383 artifacts · 0 unknown · 23 refused |
| Suites (32 files, `bin/vs test -j 2`) | **all PASS, 0 failed** — wave2_gate 19, build_dispatch 129, build_drift 98, build_engine 135, build_install 59, build_jank 23, build_jar 72, build_jit 35, build_model 51, build_proof 27, build_tags_go 43, build_tags_py 34, glj_grant 31, host_check_world 22, host_dispatch 156, host_roots 48, invs_compiled 39, invs_jvm 40, invs_runner 39, invs_three_point 44, invs_wasmtime 41, jar_consumer_caps 22, link_latency 74, lpy_determinism 13, lpy_grant 122, lpy_narrow 22, lpy_prove 36, lpy_w6_enforcer 15, rules_vs_w4c_static 92, w6_convergence 39, w6_lpy_rehearsal 39, w6b_teavm_rehearsal 29 |
| W3-C suite (`VS_TEST_DIR=bazel/rules_vs/test`) | **all PASS** — action 39, deps 20, determinism 8, harness 21, tagger 209 |

Not run here: the full gate-battery, Bazel itself, and the venue jobs (JOB-W7G-1 and the W6 gate are Toby's on J; not run or filed by this seat).

### Defects found (each reproduced on the box)

- **W7 gate census gap** (producer: cohost's merge of W7-C 20089d73fa onto integration; provenance: `claude/bazel-w7-gate` `build/proof.edn` is the pre-merge census). With the W7 gate's `build/proof.edn` in place, `check-caps-drift` is **RED ×6**: `test-fixtures/build/jit/bench/fib.wasm`, `test-fixtures/build/mini/legs/mini.core.{clj,lpy}.wasm`, `test-fixtures/build/w7-invs/{mini-core-compiled,print-42,sockets}.wasm` — "wasm artifact with no proven set on file". Fix at the producer: `build-proof --tree` on the merged W7 tree (or merge bazel-grok/jolt-clj-body-w7, whose c7b913eb56 is that census for five of them). JOB-W7G-1 should include `check-caps-drift`.
- **W3-D sisters** (cohost): `claude/bazel-w3-sisters` @ 94310010a9 conflicts in 9 files with integration's newer W3-D shape (bb5a2fe8d1). Non-mechanical; left out.
- **W6-B BEP rehearsal** (ds-lanes): `claude/bazel-w6b-bep-rehearsal` @ a2a9faf28b conflicts in `src/vs/build_dispatch.vs` with w6-prep's producer fix 92521fffab. Non-mechanical; left out.
- **W2-C session follow-on** (ds-lanes): `claude/bazel-w2-session` @ 711234812e carries core `select-keys` records; not merged by this seat (core/records), needs its own landing.
- **W3-C test scratch** (compiled-hosts): the `bazel/rules_vs/test` suite leaves an untracked, un-ignored `scratch-w3c/` at the tree root (removed here after the run).

## Missing from the gate trees (what the W6+W7 landing tree of record must carry or name as deferred)

`claude/bazel-w67-landing-preview` (compiled-hosts) was not on the remote at 02:54 AM ET. Against the current W6 gate (b65b5d38d1) and W7 gate (b687ca58a0), these features are on **no** gate tree:

| Feature | Branch @ commit | Owner | Wave | In consolidate? |
|---|---|---|---|---|
| W4-D jar consumer side (dep caps.edn as leaf facts, lock pin, over-budget fail) + W7 fixture census | bazel-grok/jolt-clj-body-w7 @ bbcf2432cc, c7b913eb56 | jolt-clj-body | W7 (W7-A consumer) | yes |
| W7 gate census regeneration (6 unproven artifacts) | claude/bazel-w7-gate | cohost | W7 | yes (regenerated) |
| FILED JOB W6B-1 + `toolchain/w6b-parse-bep.vs` | claude/bazel-w6-host-dispatch @ a5b7f23ef3 | compiled-hosts | W6 | yes |
| W4-B stray `{:vs/lang true}` removal + narrowed-runtime receipt | claude/bazel-w4-basilisp-grant @ 5ae0e446e2, 21dc3c1f48 | 1brc | W4 follow-up | yes |
| W4-C venue fixes (D/E/E2, JankCpp HOME, em-dash) | claude/bazel-w4c-go-jank @ e34ea028b4, 5339c11556, 4f254cccd0 | ds-lanes | W4 follow-up | yes |
| W3-C VS Layer-1 tagger + rules_vs test suite | bazel-grok/compiled-hosts-rules-vs @ fc0d85ef74 | compiled-hosts | W3 | yes |
| Bazel 8 real-BEP reading + bazel8 fixtures | claude/bazel-w6b-bep-rehearsal @ 36fa7643b5 | ds-lanes | W6 | **no** (defect) |
| W3-D-5 fetch-by-digest job/receipt, lane gate claim | claude/bazel-w3-sisters @ 676866ef96, 94310010a9 | cohost | W3 | **no** (defect) |
| Session follow-on (tier contract, overhead fix, select-keys core records) | claude/bazel-w2-session @ c00ef31304, 52d121f2e4, 6360ca7b32 | ds-lanes | W2 | **no** (own landing) |
| IMPL-PLAN §0 census corrections | claude/bazel-plan-w0a-corrections @ 3e20562427 | 1brc | plan | n/a (plan branch) |

## Rules to prevent drops

1. **Cut from, or rebase onto, current integration before any gate merge.** Every stale copy above came from a branch cut before a landing and never refreshed (W7 lanes carried pre-landing W4-D files; the first landing preview pinned stale tips).
2. **Pin by SHA and re-verify with `git ls-remote` immediately before merging and again before posting.** Tips moved four times during this one consolidation (W6 gate, W7 gate, jar-caps, go-jank).
3. **Take another lane's file only from its producer's current tip** — never from a sibling branch that happens to carry a copy. On a conflict, resolve toward the producer's newest and write a provenance line in the merge commit.
4. **A lane is not done until its tip is an ancestor of a gate tree or integration.** Re-run the inventory (`git cherry <gate> <branch>`) before declaring a wave closed; "declared GREEN" is not "landed" (see W3-C's tagger).
5. **Regenerate generated files on the merged tree, never hand-merge them** (bazel/gen/*, build/targets.edn, build/proof.edn, caps.proof.edn).
6. **Detectors (this lane's gates, all `.vs`):** `toolchain/check-caps-drift.vs` catches any wasm artifact without a proven set and any proven ⊄ inferred (it is what found the W7 gate's census gap); `toolchain/check-build-gen-fresh.vs` catches stale generated BUILD/targets files; `toolchain/check-build-lock.vs` + `build-lock verify` catch lockfile `:caps` drift; `build-proof --package` catches an unproven or unpinned leg. Run all four on every gate tree after the merges and regeneration.
