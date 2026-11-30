# Close-out item 15 — integration → main merge preview (for John's word)

Refreshed 2026-11-30 11:18 ET by ds-lanes (run 3: Wave 7 landed). Main moves only on John's word; this branch is a preview and
nothing here is pushed to main. Previous preview: 3bfc095ecd (09:20 ET, b29dafa540).

## Verdict

**Mechanically ready, not yet recommended.** integration 0345be93d3 is a clean fast-forward of main with 0 conflicts and records
stale 0 · doubled 0, but **the shipped pair was NOT relinked by the Wave 7 landing**. analyzer.vs and macros.vs still drift from the
pair (2 DRIFT, unchanged from 3bfc095ecd). Merge main at the tip that lands the pair relink, which is stream 1's next step
(bazel-vs 10:41 ET: "Wave 7 landed to integration, pair relink next"). Re-run this preview there; expect 13/13 corpus ok and new pair digests.

## Merge

- integration claude/zealous-lamport-t99phl = **0345be93d31d078a13dae778c56b95bd60921b67** (Waves 0–7 + perf; ls-remote 11:18 ET).
- main = 94aa6c80a6cd586e4fd53da510d8ae5354e3b115, **an ancestor of 0345be93d3** (`git merge-base --is-ancestor` rc 0);
  main..tip 388 commits (3bfc095ecd..tip 68). The merge is a **fast-forward with 0 conflicts**.
- This branch = 01add4f5de (a merge of 0345be93d3 into the old preview, since a force-push is not allowed) + this report commit.
  The only difference from 0345be93d3 is this doc. John's merge would take 0345be93d3 itself.
- First-parent since 3bfc095ecd: 9bc8a40600 merge of claude/bazel-w7-gate @ b687ca58a0 (W7-A jar caps, W7-B JVM runner,
  W7-C compiled leg); 8359995ffb census fix; 3d31e385d6 bazel/gen regen; 0345be93d3 in-VS stand-in removed (two execution
  points, wasmtime and JVM; in-VS follows with R7).

## Records check (clean worktree, tip tree; records.vs compiled from it, 131 s)

`wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir <tree>::/ records.wasm check records` → rc 0:

```
RECORDS-CHECK-KERNEL: 3731 kernel-port records · layout kernel · minter 6452f0b0b07e20c3 486 7c781f158d7e89af 82 7f54f5677572151f 3105 a1e26109de831770 36 b35b5bb0056b7b04 20 e91d30315ce9f4b9 2
RECORDS-CHECK: definitions 18745 · stale 0 · doubled 0 · layout value 13130 collection 2077 none 1884 · untagged 0 · unpriced 0 · minter 4e1d888718e303f1 15014 (shown equivalent per file: 564b3c62b9507ea3 772121dabcafbc4d c440d10e96da6543 f7a16406d0478f27)
```

**stale 0 · doubled 0, definitions 18745** (the same count as 3bfc095ecd). Records tree `0345be93d3:records` = 1431244da8, **unchanged**.

## Sha census at 0345be93d3 (each file's sha256 against its committed manifest)

| file                             | sha256 (16)                         | vs manifest                         |
| -------------------------------- | ----------------------------------- | ----------------------------------- |
| valuescript.wasm                 | f7a16406d0478f27                    | ok (valuescript.manifest.json)      |
| valuescript-core.wasm            | 22123c17ccf67bb9                    | ok (valuescript-core.manifest.json) |
| kernel.wasm                      | b131cc7434c28290                    | ok (kernel-provenance.json)         |
| runtime.wasm                     | cba89232d69736b6                    | ok (kernel-provenance.json)         |
| valuescript.names / .symtab      | 89b2fbf1f23b2254 / 4c59e41adc52f77f | ok / ok                             |
| valuescript-core.names / .symtab | 8d3b3ca22b292759 / 97cb08ea07bfc7ca | ok / ok                             |

Every digest is **identical to 3bfc095ecd and 9c8cd10153**. `git diff --stat 3bfc095ecd 0345be93d3 -- src/vs/kernel/wasm records src/vs/analyzer.vs src/vs/macros.vs`
is empty. The pair's last landing is still CP34 (cc051fb761, 2026-11-28).

## Source drift: the pair's generation.corpus (13 sources, sourceCommit b9fbf87776) against the tree

**11 ok, 2 DRIFT, 0 missing**, unchanged from 3bfc095ecd:

- src/vs/analyzer.vs: manifest ccf9c0cd…, tree bd548d40… (c5f6bec8e1 par-seed, 696d0f9333 mapcat-c11)
- src/vs/macros.vs: manifest 2b11c405…, tree 6f471135… (696d0f9333 mapcat-c11)
- ok: reader, ir, analyzer_scope, core, jit/wasm_numtype, jit/wasm_builder, jit_wasm, jit/runtime_abi, compiler_utils, wasm/backend, wasm/encode.

## Content markers

`git grep -I -E '^(<<<<<<< |>>>>>>> |=======$)' 0345be93d3 -- . ':!records' ':!*.wasm'` → **0 hits**.

## Generated-file freshness

At 3bfc095ecd, check-build-gen-fresh compiled from that tree FAILED its Starlark half (stale gen.manifest and keys.edn, with the
analyzer/macros keys from the perf landing). Wave 7's 3d31e385d6 regenerated them at the producer, and stream 1 reports PASS x2
at 3d31e385d6. 0345be93d3 deletes tool and test files only (toolchain/invs-wasmtime.vs, invs_* tests); not re-run here.

## 1brc's report: vs-aot emit-c of toolchain/link-latency.vs fails on 3bfc095ecd

**Not reproduced at 0345be93d3.**

- vs-load and vs-aot were built from this tree's spike/chicory-selfhost/aot sources with build.c's own cc flags.
- Compile: `VS_ENGINE=wasmtime bin/vs compile toolchain/link-latency.vs -o link-latency.wasm` → rc 0, 4851806 bytes, sha256 f2bd0906baed99e4.
- Run: `vs-aot --host --inherit-env --dir /::/ link-latency.wasm --help` → "building module f2bd0906baed (key 87434c3db630) ahead
  of time · emitted the universal C in 42572 ms · 1155 C files (1147 from the object cache, 8 compiled) · compiled 85511 ms,
  linked 936 ms". It then printed the tool's usage and exited 2, which is the expected exit for --help.
- No relink happened, and between 3bfc095ecd and 0345be93d3 nothing changed in link-latency's sources, the aot sources or the
  kernel. The relink therefore cannot be what cured it. The cause is more likely 1brc's environment: a vs-aot built from an older
  tree, or its object cache. 1brc should rebuild vs-aot from the tip's aot sources and retry, and post the failing command and
  its log if it still fails.

## PRE-MAIN DROPPED-WORK AUDIT (Coordinator 11:46 AM ET; John: "Make sure those fixes make it into our push to main")

Run by ds-lanes, 12:11 ET, against integration **0345be93d3**.

Method: for each of the 138 branches matching bazel-grok/*, claude/bazel-*, claude/perf-*, perfc/*, perfb/*, release/*, grok/*
and binary-finish, plus claude/fix-run-cache-key:

- `git cherry 0345be93d3 <branch>` lists the unmatched commits. Patch-id matching was used for the Bazel branches; the
  perf/grok branches got a plain rev-list, because patch-ids would have meant fetching every blob in the partial clone.
- A **content check** on each code commit: how many of its added lines are in integration's copy of the file, and which of
  its files are absent from integration.
- `git merge-tree --write-tree 0345be93d3 <tip>` gives the conflict status.

Starting point: jolt-clj-body's BRANCH-MAP.md (bazel-grok/jolt-clj-body-consolidate ec283908c2).

**Overall:** 91 branches have commits outside integration, and 47 are fully in. Of the 91, the 9 mailbox and feed branches
(bazel-grok/{1brc,cohost,compiled-hosts,ds-lanes,eve-release,jolt-clj-body,teavm-driver}, grok/1brc-mailbox,
perf{b,c}/coordinator-updates) touch only UPDATES.md and never land.

### MUST LAND BEFORE MAIN (proven fixes or features absent from 0345be93d3)

| # | What                                                                                                                                                                                           | Branch @ tip                                                                                          | Commits                                                                                                            | Content on integration                                                                       | Tests / receipts                                                                                                    | merge-tree vs 0345be93d3                                                                                                                                                                                                         |
| - | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1 | Run cache keyed by the builder; per-tree native front; fs/move-file across devices; u64 filestat; hand-off on the native entry                                                                 | claude/fix-run-cache-key @ bead75e737 (eve-release; newest tip, no integration merge pushed yet)      | 6984a2a568, 962097f384, 1a2c9ba63e, 8f12df8f8f, 6df96596de, 2cb9147171, bead75e737 (+ regen/receipt commits)       | absent                                                                                       | run_cache_key_test 34/0 (mailbox 1455f18f3c); main_test 228/6, the same six as integration                          | **1 conflict: bazel/gen/gen.manifest**, generated, so it resolves by regenerating                                                                                                                                                |
| 2 | W7-A **jar consumer side**: a dependency jar's META-INF/vs/caps.edn read as leaf facts, the lockfile pin, the over-budget failure                                                              | bazel-grok/jolt-clj-body-w7 @ 198f514371 (also in -consolidate)                                       | bbcf2432cc, c7b913eb56, 198f514371                                                                                 | **1/96 added lines; jar_consumer_caps_test.vs absent**. Wave 7 landed the producer side only | jar_consumer_caps 22/0; build_drift 98/0, build_jar 40/0 (198f514371)                                               | patch applies clean                                                                                                                                                                                                              |
| 3 | W3-C **VS Layer-1 tagger**: rvs.tagger, rvs.tags-vs, the worker split, tools/determinism.vs, 5 rules_vs suites                                                                                 | bazel-grok/compiled-hosts-rules-vs @ c034a04be0 (also in -consolidate)                                | fc0d85ef74, 0b503db396, c034a04be0                                                                                 | **0/52 lines, 19 code files absent**                                                         | WAVE 3 GATE (W3-C) declared GREEN; JOB W3C-3 PASS                                                                   | patch applies clean. Owner (compiled-hosts) to confirm it is still wanted. It is also why the VS leg's inferred caps are still hand-stated                                                                                       |
| 4 | W4-C venue fixes: sister_glojure re-derive, the jank cc route, D/E/E2 fixes, the **JankCpp writable HOME**, check-build-twice made tree-relative, the over_import.jank **em-dash**             | claude/bazel-w4c-go-jank @ 4f254cccd0 (ds-lanes; also in -consolidate)                                | 2caee1d22d, 21476d9450, e34ea028b4, 5339c11556, 4f254cccd0 (+ re-files and REPORTs)                                | 0/52, 2/45, 0/54, 0/18, 0/1 added lines                                                      | rules_vs_w4c_static 92/92; venue W4C-A PASS 8faabaeaae, D PASS 533d4d7c97, E PASS 4e02937e02, E2 PASS at 4f254cccd0 | **1 conflict: lanes/sister-runtimes/cas-standin/manifests/glojure.edn**, a stale W3-D copy. Resolve as integration's body (bb5a2fe8d1) plus W4-C's :w4c-pin block (BRANCH-MAP §115)                                              |
| 5 | W4-B: drop the stray {:vs/lang true} from five test namespaces; narrowed-runtime receipt                                                                                                       | claude/bazel-w4-basilisp-grant @ 5ae0e446e2 (1brc; in -consolidate)                                   | 5ae0e446e2, 21dc3c1f48                                                                                             | the patch applies clean, so the fix is absent                                                | W4-B lane                                                                                                           | clean                                                                                                                                                                                                                            |
| 6 | W6-B: toolchain/w6b-parse-bep.vs + JOB W6B-1                                                                                                                                                   | claude/bazel-w6-host-dispatch @ a5b7f23ef3 (compiled-hosts)                                           | a5b7f23ef3                                                                                                         | the tool file is absent                                                                      | —                                                                                                                   | clean                                                                                                                                                                                                                            |
| 7 | W6-B: **Bazel 8 real-BEP JSON reading** (no "success" key on a failure, the label in id.actionCompleted, File messages, strategyDetails cache hits) + bazel8 fixtures + w6b-bep-notify         | claude/bazel-w6b-bep-rehearsal @ a2a9faf28b (ds-lanes; the Coordinator cancelled the lane at 7:15 AM) | 36fa7643b5                                                                                                         | 8/137 and 4/59 lines; fixtures and the tool absent                                           | build_dispatch 122/0 (old code 104/18 on the real fixtures)                                                         | **conflicts: src/vs/build_dispatch.vs, test/vs/build_dispatch_test.vs** (w6-prep 92521fffab) + bazel/gen. Not mechanical. Lands only if the Coordinator reopens it; otherwise the real Bazel 8 BEP stays unparsed by integration |
| 8 | W2-C session follow-on: the live-session hook labels a :built action tier 2 + the tier-contract test; the overhead fix; **core select-keys over any seqable keyseq** (John 10:08 AM ET, 11-29) | claude/bazel-w2-session @ 711234812e (ds-lanes)                                                       | c00ef31304, 64eac9dc6a, 52d121f2e4, **6360ca7b32** (records + src/vs/core.vs + test-xfail select_keys_keyseq_test) | absent (0/6 core.vs lines; test absent)                                                      | session_hook tier contract; wave2_gate 19/0; select-keys probe {:a 1}                                               | **clean** (merge-tree rc 0). Core records: these take effect only with a pair relink, so they should ride the pending relink                                                                                                     |

### LANDING PENDING (owned by a live stream; not dropped)

- **release/r1-cli, r2-dev-loop, r4-dist, r6-examples**: the R campaign (Coordinator 9:19 AM ET). Each lands through stream 1.
- **claude/bazel-session-hook-fix** @ (2 commits, 1 code): reassigned to 1brc at 9:10 AM ET.
- **claude/bazel-invs-engine** (7, 4 code): the in-VS engine (R7 cohost); the stand-in was removed on purpose.
- **Perf streams** (claude/perf-*, perfc/*, perfb/*, grok/*-z): perf-coordinator work that lands through perf CPs. Per-branch
  content presence is in the table below. Perf-C may fast-forward integration with par-ordered-steps (Coordinator 11:34).
  **Watch item:** cohost's finding that 54e4c7dee0 drops normalize-artifact and build_jit.vs + its test applies to
  **claude/perf-endive-jit** (54e4c7de is on that branch). Integration 0345be93d3 still has src/vs/toolchain/build_jit.vs,
  test/vs/build_jit_test.vs and normalize-artifact (hosts/jvm endive_jit.clj), so any merge of perf-endive-jit must keep them.

### SUPERSEDED (BRANCH-MAP + content check)

claude/bazel-w2-engine, claude/bazel-w2-gate (real-fixture keys reworked onto integration as 03e7d13d69 / 4595bf99f2;
build_engine_real_keys_test.vs never landed, by design) · claude/bazel-w3-engineb-keys · claude/bazel-w3-genfresh · claude/bazel-w3-fixture ·
bazel-grok/jolt-clj-body-{w4lp,w6,w6-enforcer,w67-preview,w7-preview,w7-preview-r2,w7gate,w7-gate-b,w7-int} (receipt and preview commits
for trees now on integration; 0 code) · claude/bazel-w7-landing-preview{,2,3,4} · claude/bazel-w7-jvm-runner · claude/bazel-w6-gate ·
claude/bazel-item14-battery · claude/bazel-main-merge-preview (this report) · claude/bazel-plan-w0a-corrections (plan docs:
Toby folds them into toby/bazel-plan).

### LEFT OUT EARLIER, STILL NOT LANDED (owner decision)

- **claude/bazel-w3-sisters** @ 94310010a9 (cohost): the W3-D-5 fetch-by-digest job and receipt, plus the lane gate claim. 0 code
  files outside docs/lanes. It conflicts in 9 files with integration's newer W3-D shape (bb5a2fe8d1). It is a receipts trail, so
  probably abandoned; the owner confirms.
- **bazel-grok/jolt-clj-body-r3-lib / -r3-lib-int / -r5-installer**: R3/R5 release work in progress (1 code commit each), landing pending.
- **binary-finish** (11, 5 code; last commit 11-27): the binary-native finish. Its push to the public eve repo waits for John's word.

### Integration's own history since Wave 0: files deleted by merges or copies

`git log --since=2026-11-28 --diff-filter=D -m --first-parent 0345be93d3` (records/ excluded):

- 9e9c6809c7 and 0ac6ace49c, merges of claude/modest-franklin-h788yi whose merge message does not say so: toolchain/{eve-mint,
  eve-mint-par, mint-records, pmint.py, pmint2.py, session-start.py, vs-build}, ex/reagami_counter/{check.py, run}, inspect/{check,
  launch}.py and term/hosts/browser/serve.py. These are the Python and bash tools John ruled out. Each has a .vs replacement on
  integration (toolchain/{vs-build,mint-records,session-start}.vs, ex/reagami_counter/{check,run}.vs, inspect/{check,launch}.vs,
  term/hosts/browser/serve.vs). **Intentional.**
- 0345be93d3 (the message names it): toolchain/invs-wasmtime.vs and test/vs/invs_{compiled,jvm,runner,three_point,wasmtime}_test.vs.
  **Flag for cohost and 1brc:** invs_jvm_test.vs and invs_wasmtime_test.vs covered the two execution points Wave 7 keeps
  (wasmtime and JVM), not only the in-VS stand-in. src/vs/toolchain/invs_runner.vs and toolchain/invs-jvm.vs remain on integration
  with no test. Re-adding stand-in-free versions of those two suites belongs with the landing.
- 64807d4dbd "D11 (John's Option B ruling)" and 3df02c6487 "records" delete only records/ entries. The ruling and records churn
  explain them; records 18745 · stale 0 · doubled 0 at the tip.

### Perf and grok branches: content presence (code commits only; plain rev-list, so cherry-picked work shows as present)

| branch                        | code commits outside integration | added lines found on integration | files absent on integration | reading                                                                                                         |
| ----------------------------- | -------------------------------- | -------------------------------- | --------------------------- | --------------------------------------------------------------------------------------------------------------- |
| binary-finish                 | 5                                | 36/248                           | 0                           | 4 of 5 absent: John's word pending (binary-native)                                                              |
| claude/perf-endive-jit        | 13                               | 1213/1498                        | 13                          | absent: landing pending (perf stream). Guard build_jit and normalize-artifact on merge                          |
| claude/perf-endive-jit-teavm  | 2                                | 0/0                              | 15                          | absent: landing pending (perf stream). Guard build_jit and normalize-artifact on merge                          |
| claude/perf-jar-points        | 1                                | 6/14                             | 2                           | absent: landing pending (perf stream). Guard build_jit and normalize-artifact on merge                          |
| claude/perf-mapcat-c11        | 1                                | 0/0                              | 2                           | the mapcat fix landed via 696d0f9333; 2 files absent (receipts): superseded                                     |
| claude/perf-museum            | 16                               | 1/211                            | 9                           | absent: bench/museum work, landing pending (perf stream)                                                        |
| claude/perf-museum-vs-runner  | 10                               | 0/0                              | 24                          | absent: bench/museum work, landing pending (perf stream)                                                        |
| claude/perf-native-rows       | 1                                | 34/36                            | 1                           | absent: landing pending (perf stream). Guard build_jit and normalize-artifact on merge                          |
| claude/perf-par-seed          | 5                                | 223/223                          | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| grok/fast-lines               | 2                                | 307/355                          | 0                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/fast-lines-z             | 1                                | 11/85                            | 0                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/keyed-state-z            | 4                                | 2186/2686                        | 0                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/main-perf-z              | 10                               | 3282/3461                        | 7                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/par-carry-z              | 17                               | 3713/3920                        | 9                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/par-fused-reduce         | 4                                | 524/707                          | 2                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/par-fused-reduce-z       | 1                                | 17/17                            | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| grok/shape-museum-z           | 4                                | 0/50                             | 2                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/static-binding-vecs      | 2                                | 312/461                          | 3                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/static-binding-vecs-z    | 3                                | 1/8                              | 0                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/transducers-rewrite-z    | 2                                | 208/397                          | 1                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/transducers-zhsp-z       | 3                                | 1054/1197                        | 0                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| grok/zero-heap                | 1                                | 182/182                          | 3                           | older grok/* lane (11-24..11-27), partly present: superseded by later reworks unless the perf owner names a gap |
| perfb/eve-prune-wip           | 1                                | 2/88                             | 0                           | WIP, absent: owner decides                                                                                      |
| perfb/fuse-ab                 | 1                                | 27/30                            | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| perfb/line-view               | 1                                | 45/45                            | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| perfc/base                    | 3                                | 1499/1499                        | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| perfc/interop-long            | 1                                | 0/13                             | 1                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/interop-long-remint-wip | 4                                | 0/17                             | 1                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/kernel-u2-p5            | 4                                | 90/475                           | 14                          | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/p1-generic-paths        | 5                                | 4/56                             | 8                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/p2-raw-reads            | 3                                | 93/395                           | 8                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/p3-numbers              | 6                                | 22/117                           | 16                          | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/p4-scopes               | 1                                | 0/0                              | 2                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/p4b-call-views          | 3                                | 88/386                           | 10                          | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/p5-seal                 | 1                                | 2/89                             | 4                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/par-ordered-steps       | 5                                | 0/17                             | 5                           | absent: landing pending (Perf-C CPs)                                                                            |
| perfc/par-seed                | 5                                | 223/223                          | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| perfc/vec-source              | 8                                | 347/347                          | 0                           | landed by rework or cherry-pick: superseded                                                                     |
| perfc/wave8-scope             | 12                               | 347/347                          | 14                          | partly landed: 14 files absent, landing pending (Perf-C)                                                        |

No perf or grok branch is classed must-land by this audit. The perf coordinators own these classes; the table is so that they can confirm each one.

## POST-MAIN AUDIT (main = integration = be02501046, 12:50 PM ET; run by ds-lanes 13:45 ET)

Main moved to **be0250104688** (PAR's ordered steps e5bb0b72e7 + the pair relink). This section asks whether each of the
audit's 8 must-land fixes is **in main by content**, not by sha. Method per item: `git merge-base --is-ancestor <tip> main`;
`git merge-tree --write-tree main <tip>`; and a content check — every added code line (≥ 8 chars; docs/receipts/generated
excluded) of the fix commit grepped in main's copy of the file (removal-only commits: the removed text grepped instead).

**Verdict: 0 of 8 are in main.** None was composed before main moved (no claude/pre-main-mustland on the remote at 13:40 ET).
For the landing seat (compiled-hosts / stream 1); ds-lanes pushes nothing to main or integration:

| # | item                                                                            | branch @ tip                                                                                          | ancestor of main | fix content in main                                                                                                                  | merge-tree vs main                                                                        |
| - | ------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------- | ---------------- | ------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------- |
| 1 | run-cache key (per-tree front, fs/move-file across devices, hand-off)           | claude/fix-run-cache-key @ **e5bbe9ee24** (new tip: "must-land re-merge onto integration be02501046") | no               | **NO**: 2cb9147171 7/150, 8f12df8f8f 12/63, 6df96596de 7/35, 1a2c9ba63e 1/21 added lines; bin/vs, src/vs/main/{fs,run}.vs differ     | clean                                                                                     |
| 2 | W7-A jar consumer side                                                          | bazel-grok/jolt-clj-body-w7 @ 198f514371                                                              | no               | **NO**: bbcf2432cc 1/183; test/vs/jar_consumer_caps_test.vs absent                                                                   | conflicts in generated files only (bazel/gen/*, build/*, test-fixtures/build/mini/caps.*) |
| 3 | W3-C VS Layer-1 tagger                                                          | bazel-grok/compiled-hosts-rules-vs @ c034a04be0                                                       | no               | **NO**: fc0d85ef74 0/1077; bazel/rules_vs/test/{action,deps,determinism}_test.vs absent                                              | clean                                                                                     |
| 4 | W4-C venue fixes (JankCpp HOME 5339c11556, em-dash 4f254cccd0, lint 7fe98618f7) | claude/bazel-w4c-go-jank @ **7fe98618f7**                                                             | no               | **NO**: 5339c11556 0/18, 4f254cccd0 0/1                                                                                              | glojure.edn (stale cas-standin manifest)                                                  |
| 5 | W4-B stray `{:vs/lang true}`                                                    | claude/bazel-w4-basilisp-grant @ 5ae0e446e2                                                           | no               | **NO**: all 5 test files still carry it in main                                                                                      | clean                                                                                     |
| 6 | W6-B BEP parser tool                                                            | claude/bazel-w6-host-dispatch @ a5b7f23ef3                                                            | no               | **NO**: a5b7f23ef3 0/58; toolchain/w6b-parse-bep.vs absent (the earlier W6-B commits are in: 5bfdc33e06 326/337, d86d549002 570/572) | clean                                                                                     |
| 7 | W6-B Bazel 8 real-BEP parsing 36fa7643b5                                        | claude/bazel-w6b-bep-rehearsal @ a2a9faf28b                                                           | no               | **NO**: 36fa7643b5 19/281                                                                                                            | build_dispatch.vs + test (real), gen.manifest; lane cancelled 7:15 — Coordinator's call   |
| 8 | W2-C select-keys over any seqable **6360ca7b32** (+ session follow-on)          | claude/bazel-w2-session @ 711234812e                                                                  | no               | **NO**: 6360ca7b32 0/30 (src/vs/core.vs + test-xfail select_keys_keyseq_test.vs)                                                     | clean; **core + records: lands only with a second pair relink**                           |

Item 8 touches src/vs/core.vs, which is in the pair's corpus: landing it after main means relinking the pair again.

## Sha census and source drift at main be02501046

| file                  | sha256 (16)          | at 0345be93d3    |
| --------------------- | -------------------- | ---------------- |
| valuescript.wasm      | **4ce95931a56eed7f** | f7a16406d0478f27 |
| valuescript-core.wasm | **6f92f3d91cf88bc6** | 22123c17ccf67bb9 |
| kernel.wasm           | b131cc7434c28290     | same             |
| runtime.wasm          | cba89232d69736b6     | same             |

The pair **was relinked**; kernel and runtime are unchanged. Records tree `be0250104688:records` = b244186346.
valuescript.manifest.json generation: maker BY-FORM (linked from the records tree), corpus **sourceCommit 0345be93d3**,
13 sources: **12 ok, 1 DRIFT** — src/vs/analyzer.vs manifest bd548d40…, main 4c950432… (PAR 077f531449, the analyzer
change whose records 41ec8e7b7b harvested). macros.vs is now ok. valuescript-core.manifest.json carries no generation corpus.
Reading: the pair was linked BY-FORM from the records, so its code follows the records, not the corpus stamp; the corpus
names the 0345be93d3 sources, which is stale for analyzer.vs by exactly the PAR change. The records check below is the
authority on whether the records (hence the pair) match the sources.

## Records check at main be02501046

records.vs compiled from the tree (main + R6; records/ identical to main, src/ differs only by R6's src/vs/toolchain/readme_cmds.vs), 115 s;
`wasmtime run … --dir <tree>::/ records.wasm check records` → rc 0 in 373 s:
**RECORDS-CHECK: definitions 18747 · stale 0 · doubled 0** (layout value 13132 collection 2077 none 1884 · untagged 0 ·
unpriced 0). So the records match the sources, analyzer.vs's PAR change included. The pair was linked BY-FORM from those
records, so the analyzer.vs DRIFT above is in the corpus stamp only (it still names 0345be93d3), not in the code. Content
markers at main: `git grep -I -E` for conflict markers over be02501046 (records and .wasm excluded) → 0 hits.

### The same check against integration 6aff6fd6b5 (14:35 ET; main + the perf-endive-jit landing)

Still **0 of 8**: no fix commit is an ancestor of 6aff6fd6b5 (6360ca7b32, 5339c11556, bbcf2432cc, fc0d85ef74, a5b7f23ef3,
36fa7643b5, 2cb9147171 and session-hook-fix b52c4c99e7 all `--is-ancestor` no), and the content check gives the same
numbers as at main: run-cache-key 0/27 files identical (its owner re-merged it onto 6aff6fd6b5 as **864ccb3094**, not
landed), W7-A 1/183, W3-C 0/1077, W4-C 0/18 + 0/1, W4-B stray `{:vs/lang true}` still present, w6b-parse-bep.vs absent,
36fa7643b5 19/281, select-keys 6360ca7b32 0/30. The endive landing touched none of these files' fixes. Merge status per
branch is in the triage table below. No claude/pre-main-mustland on the remote; per the 2:11 PM reply, Toby composes
batch A.

## RELEASE 2 — BAZEL-FAMILY TRIAGE (Coordinator 1:42 PM and 2:11 PM ET; batch A's input for Toby)

ds-lanes, 14:50 ET, against integration **6aff6fd6b5** (main be02501046 + the endive JIT landing). Counts are
`rev-list --no-merges integration..tip`. Content check: each non-generated file the branch changed (bazel/gen, build/,
records excluded), compared with integration's blob; for the commits that matter, the added code lines grepped in
integration. Conflicts come from `git merge-tree --write-tree integration <tip>`. Verdicts: LAND (batch) / SUPERSEDED
(named carrier) / WIP-not-ready (named gap) / ABANDON (reason; no branch deleted).

| branch @ tip (n)                                        | verdict                                                                                                    | evidence                                                                                                                                                                                                                                      |
| ------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| claude/fix-run-cache-key @ 864ccb3094 (17)              | **LAND A** (must-land 1)                                                                                   | re-merged by its owner onto 6aff6fd6b5; bin/vs, scripts/mesh-fast, vs-wasm-leg, aot/vs.c, main/{build,fs,run}.vs not in integration; clean                                                                                                    |
| bazel-grok/jolt-clj-body-w7 @ 198f514371 (4)            | **LAND A** (must-land 2)                                                                                   | W7-A consumer bbcf2432cc 1/183, jar_consumer_caps_test absent; conflicts only in generated files (regenerate at the producers)                                                                                                                |
| bazel-grok/compiled-hosts-rules-vs @ c034a04be0 (3)     | **LAND A** (must-land 3)                                                                                   | W3-C tagger fc0d85ef74 0/1077; rules_vs/test/* absent; clean                                                                                                                                                                                  |
| claude/bazel-w4c-go-jank @ 7fe98618f7 (11)              | **LAND A** (must-land 4)                                                                                   | 5339c11556 HOME 0/18, em-dash 0/1, lint fmt 7fe98618f7; conflict glojure.edn (take integration's manifest, keep the jank pin)                                                                                                                 |
| claude/bazel-w4-basilisp-grant @ 5ae0e446e2 (2)         | **LAND A** (must-land 5)                                                                                   | stray `{:vs/lang true}` still in 5 tests; clean                                                                                                                                                                                               |
| claude/bazel-w6-host-dispatch @ a5b7f23ef3 (1)          | **LAND A** (must-land 6)                                                                                   | toolchain/w6b-parse-bep.vs absent (earlier W6-B commits in: 326/337, 570/572); clean                                                                                                                                                          |
| claude/bazel-w6b-bep-rehearsal @ a2a9faf28b (2)         | **LAND A** (must-land 7), with care                                                                        | 36fa7643b5 19/281; real conflicts in build_dispatch.vs and its test; the lane was cancelled 7:15, so Toby or the Coordinator decides                                                                                                          |
| claude/bazel-w2-session @ 711234812e (11)               | **LAND A** (must-land 8)                                                                                   | select-keys 6360ca7b32 0/30 (core.vs) + session follow-on; clean; core → part of the one relink                                                                                                                                               |
| claude/bazel-session-hook-fix @ b52c4c99e7 (2)          | **LAND A** (1brc's; named by the 2:11 reply)                                                               | build_gen.vs fix 4/32 in integration; build_gen_test change absent; clean                                                                                                                                                                     |
| claude/bazel-main-merge-preview @ this branch (7)       | **LAND A** (docs-only)                                                                                     | the item-15 close-out report; only docs/close-out/ITEM-15-MAIN-MERGE-PREVIEW.md differs; clean                                                                                                                                                |
| claude/bazel-plan-w0a-corrections @ 3e20562427 (4)      | **LAND A** (docs-only; Coordinator: fold in, item 16)                                                      | 22 docs files (plan, briefs, §0 corrections), none in integration; clean                                                                                                                                                                      |
| claude/bazel-item14-battery @ 5c83f22d5e (2)            | **LAND A** (docs-only)                                                                                     | the item-14 gate-battery JOB REQUEST re-pinned to 0345be93d3; re-pin to the batch-A tip before filing; clean                                                                                                                                  |
| claude/bazel-w7-jvm-runner @ 42bd003124 (1)             | **LAND A** (docs-only)                                                                                     | banks bilbo RESULT #19 (2 docs files); clean                                                                                                                                                                                                  |
| bazel-grok/jolt-clj-body-r3-lib-int @ 0a90c94d69 (3)    | **LAND C** (R3)                                                                                            | toolchain/vs-lib.vs 0/233 + LIBRARIES.md + fresh-checkout receipts; clean; re-verify on the batch-B tip                                                                                                                                       |
| bazel-grok/jolt-clj-body-r3-lib @ 2b45f440cf (3)        | **SUPERSEDED** by r3-lib-int 0a90c94d69                                                                    | the same vs-lib.vs (7f395c7a9e = 59ca23beb4 by content) re-applied on 0345be93d3                                                                                                                                                              |
| bazel-grok/jolt-clj-body-r5-installer @ 4379872350 (11) | **LAND C** (R5), once its walkthrough is green                                                             | vs-install.vs 0/145, vs-lib.vs, aot/vs-aot.c 0/193 not in integration; cold fresh-clone build 409 s, past the ~3-min step cap (its own receipt); clean                                                                                        |
| claude/bazel-invs-engine @ 934cdc74e8 (7)               | **ABANDON** (keep the branch)                                                                              | the in-VS stand-in, which John removed (0345be93d3, 10:11 AM order); its tip removes the stand-in itself; the in-VS point returns with cohost's engine (R7)                                                                                   |
| bazel-grok/jolt-clj-body-consolidate @ ec283908c2 (23)  | **SUPERSEDED** by must-land 2–6                                                                            | 40 of its 47 code diffs are byte-identical to those branches; the other 7 are merge results (MODULE.bazel, vs/defs.bzl, providers.bzl from 0fb27ac41a merging W3-C), older endive_point.clj, or the stand-in files John removed               |
| claude/bazel-w7-landing-preview @ afab6cd350 (4)        | **SUPERSEDED** by 0345be93d3 (W7 landing, 9bc8a40600) + 58f46ea254 (endive)                                | 77/98 files identical; the rest are older endive_* (integration has newer), stand-in tests John removed, generated files                                                                                                                      |
| claude/bazel-w7-landing-preview2 @ c95f2382ed (2)       | **SUPERSEDED** as preview                                                                                  | same shape: 77/98 identical                                                                                                                                                                                                                   |
| claude/bazel-w7-landing-preview3 @ 1d7baa93d0 (2)       | **SUPERSEDED** as preview                                                                                  | same shape: 77/98 identical                                                                                                                                                                                                                   |
| claude/bazel-w7-landing-preview4 @ 8f401848a2 (3)       | **SUPERSEDED** as preview                                                                                  | 77/97 identical; the rest is W7 preview r2 regen + receipts                                                                                                                                                                                   |
| bazel-grok/jolt-clj-body-w7-preview @ a3526f821f (2)    | **SUPERSEDED** as preview                                                                                  | 77/98 identical                                                                                                                                                                                                                               |
| bazel-grok/jolt-clj-body-w7-preview-r2 @ 9eb2aea248 (3) | **SUPERSEDED** as preview                                                                                  | 77/97 identical                                                                                                                                                                                                                               |
| bazel-grok/jolt-clj-body-w67-preview @ 91ce40e2bc (3)   | **SUPERSEDED** by aca968c57d (W6 landing) + 0345be93d3                                                     | 77/98 identical                                                                                                                                                                                                                               |
| bazel-grok/jolt-clj-body-w7-int @ 4a3a899e67 (1)        | **SUPERSEDED** by 3d31e385d6/0345be93d3                                                                    | receipts (12 docs) for the W7 int tip 3d31e385d6, which landed with its own receipts; no code                                                                                                                                                 |
| bazel-grok/jolt-clj-body-w7gate @ 62bae7c445 (3)        | **SUPERSEDED** by 8359995ffb (its census fix 0557ea0a29 landed)                                            | the rest is job files for the filed W7 jobs; no code                                                                                                                                                                                          |
| bazel-grok/jolt-clj-body-w7-gate-b @ 0e3e4ea12f (1)     | **SUPERSEDED** by 8359995ffb                                                                               | receipts only (9 docs)                                                                                                                                                                                                                        |
| claude/bazel-w6-gate @ 7db53bff24 (1)                   | **SUPERSEDED** by aca968c57d (W6 landing of claude/bazel-w6-gate @ 433950dae1)                             | the battery output files of a preview code tip; no code                                                                                                                                                                                       |
| bazel-grok/jolt-clj-body-w6-enforcer @ e67dfc0fab (1)   | **SUPERSEDED** by aca968c57d                                                                               | receipts only (2 docs)                                                                                                                                                                                                                        |
| bazel-grok/jolt-clj-body-w6 @ 14ffe7d476 (2)            | **SUPERSEDED** by aca968c57d / 2d54f7e0ad (W6 convergence resolved the check-world! collision it reported) | 12/19 identical, 0 code diffs                                                                                                                                                                                                                 |
| bazel-grok/jolt-clj-body-w4lp @ 19d668becf (3)          | **SUPERSEDED** by 0165ce7f88 (W4 landing) + must-land 4                                                    | 152/164 identical; its W4-C commit 2caee1d22d is an ancestor of claude/bazel-w4c-go-jank                                                                                                                                                      |
| claude/bazel-w3-sisters @ 94310010a9 (7)                | **SUPERSEDED** by 49ada88d29 (W4-B took W3-D's CAS stand-in; landed in 0165ce7f88)                         | CAS content 235/238 and 87/87 in integration; conflicts only in the newer manifests and reports                                                                                                                                               |
| claude/bazel-w3-genfresh @ d40842f9ba (1)               | **SUPERSEDED** by 66fd5a31ca (targets.edn regenerated at the producer since)                               | a regen of build/targets.edn only                                                                                                                                                                                                             |
| claude/bazel-w2-engine @ fd909245cf (2)                 | **SUPERSEDED** by a5546aad0e / 9f2bdd2a26 (W2 merges)                                                      | own digest in :inputs and set-action fields in key-inputs are in integration's build_engine.vs (rewritten, hence the low line match); its build_engine_real_keys_test never landed (see w3-fixture)                                           |
| claude/bazel-w2-gate @ d7c55e8104 (4)                   | **WIP-not-ready**                                                                                          | the code is superseded as for w2-engine; the gate's EXPECTED log with real-fixture keys never landed and pins pre-W4 mini fixture keys (conflicts with integration's wave2_gate_test); re-derive on today's fixture or ABANDON on John's word |
| claude/bazel-w3-fixture @ 737114bf78 (3)                | **WIP-not-ready**                                                                                          | test/vs/build/w3_fixture_keys_test.vs 0/79, absent; the mini fixture changed since (W4-D), so its keys are stale; conflicts in test-fixtures/build/mini                                                                                       |
| claude/bazel-w3-engineb-keys @ 7848c9431a (2)           | **WIP-not-ready**                                                                                          | ENGINE-B-key-table.edn + engineb_key_table_test absent (0/102); the same stale-fixture gap as w3-fixture; clean merge but the keys need re-deriving                                                                                           |

**Batch A = 13 branches** (must-land 1–8, session-hook-fix, and 4 docs-only). Batch C has 2 from this family (R3 lib-int, R5 installer).
**SUPERSEDED: 19. WIP-not-ready: 3. ABANDON: 1.** Must-land 8 (core.vs) and anything that touches records need the one relink at the end.
