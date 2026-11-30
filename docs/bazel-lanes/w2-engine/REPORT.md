# W2-B lane report (engine B core)

## What landed

- Branch `claude/bazel-w2-engine`. Parent of this wiring is the W2-A merge `ccf058406ada65456ccbbc5dbb825b0382a717e2` (`claude/bazel-w2-cas` @ `5a9bd1e3c1fbd7786737609a64027a31005a6f40`, itself already containing integration `e26387fb2e`). The tip sha of this filing is this commit; confirm with `git ls-remote origin refs/heads/claude/bazel-w2-engine`.
- Files (lane):
  - `src/vs/build_engine.vs` — engine B core, IMPL-PLAN §3.4 steps 1–3, incremental `apply-var-edit` / `index-unit-graph`, W1-B key seams, and `settle-plan` (record planned actions into the graph's `:actions`, the Bazel-shaped log, and an optional W2-A `:cas` disk-tier). No action execution or install (W2-C).
  - `test/vs/build_engine_test.vs` — synthetic graphs, exact pruning, miniature VS-leg, incremental-equals-full, key-inputs shape/stability, the in-process two-session action-log test (tier 1), and the CAS two-session test (tier 2 hits on a fresh graph atom).
  - `test-fixtures/build/mini/` — plan §4.2 miniature.
  - `toolchain/build-engine-dp1.vs` — DP-1 harness (records var graph, read-only).
  - `docs/bazel-lanes/w2-engine/REPORT.md` — this report.
- Path: plan §2.1 `src/vs/build_engine.vs` / `vs.build-engine`.
- Key seams: `plan-entry` calls `vs.toolchain.build-keys/action-key`; `unit-kinds` is `vs.toolchain.build-model/units`. `:key-seam` is `:build-keys`. `key-inputs` `:inputs` is the dependency units' digest strings in unit-id sort order, then the unit's own digest. A dep-free leaf edit must re-key (D2): without the own digest, a dep-free unit hashed to `04ffeab2…` at any digest (a stale hit). After the fix, the SYNTHETIC placeholder digests `"core-1"` / `"app-1"` with nil `:rule`/`:tool`/`:cmd` hash to `54dd4395…` / `82f95ed6…`. Those are not the real-fixture keys. Over the REAL `test-fixtures/build/mini` file bytes (unit-digest of bytes-digest, plus the VS-leg `set-action` fields `:rule :vs.build/vs-leg-1`, `:tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"}`, `:cmd ["vs-leg" "src/mini/…"]`, `:env {}`, `:grant nil`), engine B's keys are mini.core `685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379`, mini.app `4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970`, mini.unused `afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b`. W1-B `action-key` was not at fault — it hashes the `:inputs` (and the other action fields) it is given.
- CAS seam: optional `(:cas g)` is a W2-A `disk-tier`. `settle-action` looks up `:actions` first (tier 1), then `cas/get-manifest` (tier 2), else records `:built` and `cas/put-manifest!` of `cas/manifest` on the entry's `:key-inputs` (re-keys to the same action key). W2-A sources were not edited.

## Merges (Wave 1 green, hold lifted; W2-A consumed)

Integration tip, ls-remote verified at merge time: `claude/zealous-lamport-t99phl` @ `e26387fb2e9cc450edfaaaa1446d4b8f68239c05` ("Merge commit 'bd84397de7' into integration"). That commit contains all four Wave 1 tips; none was ahead of it:

- W1-A `claude/bazel-w1-model` @ `becf669238` — in integration, not merged separately after the tip moved
- W1-B `claude/bazel-w1-keys` @ `fa9ac42491` — in integration
- W1-C `claude/bazel-w1-gen` @ `246fa0f605` — in integration
- W1-D `claude/bazel-w1-proof` @ `bd84397de7` — in integration

Sequence on this lane (no conflicts anywhere):

1. Merge of the previous integration tip `db4f8f98`: already an ancestor of the lane (no-op).
2. Fast-forward of local compose `w2b-compose-w1` @ `a3e8048f6c` (W1-A, W1-B, and the key-seam swap, on top of the `key-inputs` fix `05a7925276`).
3. Before the integration branch had landed Wave 1, W1-C and W1-D were merged at those same tips (`e407e967db`, `749ffc1ba1`). After the steering that Wave 1 is on the integration branch, a fresh ls-remote showed `e26387fb`, which was merged as `eb4ef63811` (ort, no conflicts, no additional file changes — the W1 content was already present). W1 tips were not merged again.
4. Suite on `eb4ef63811` (07:10:56 ET, load1 1.47): 85 passed, 0 failed. Pushed; ls-remote matched.
5. Scripted in-process session log on `eb91a6f0f80afdbfaa28f6aea5a4e5fc227abc13` (07:14:33 ET, load1 4.90): 103 passed, 0 failed. Pushed; ls-remote matched.
6. W2-A `claude/bazel-w2-cas`, ls-remote fresh at merge: `5a9bd1e3c1fbd7786737609a64027a31005a6f40` (that tip already merges integration `e26387fb`; merge-base with the lane was `e26387fb`). Merged as `ccf058406ada65456ccbbc5dbb825b0382a717e2` (ort, no conflicts). Only files added: `src/vs/toolchain/build_cas.vs`, `test/vs/build_cas_test.vs`. Diff of those files against `5a9bd1e3c1` is empty — W2-A sources were not edited.

W2-C `claude/bazel-w2-session` @ `e3a0ce1d65ae4294a70e89c20aba0312e57b723c` (ls-remote at this filing) exists and was not merged (see Dependencies).

## Gate evidence

Tools: wasmtime 45.0.1 at `/home/box/.local/bin/wasmtime`; `bin/vs` 0.0.1 → `scripts/vs-wasm-leg`; `VS_ENGINE=wasmtime`. `vs-aot` is not on PATH.

Command (07:20:25 ET, load1 3.06, nice 19), same pattern as previous runs, on the tree in this commit:

    VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build_engine_test\.vs$'

Result:

    PASS    vs/build_engine_test.vs  (118 passed, 0 failed)
    VS-TEST: files=1 pass=1 fail=0 walled=0

Earlier: 85 passed, 0 failed on the integration-merge tip `eb4ef63811` (07:10:56 ET, load1 1.47); 103 passed, 0 failed on the in-process session tip `eb91a6f0` (07:14:33 ET, load1 4.90). The 118 are those 103 plus the CAS-session assertions. The in-process tier-1 test is unchanged.

A later filing on this branch (confirm sha with `git ls-remote origin refs/heads/claude/bazel-w2-engine`) fixes `key-inputs` so the unit's own digest is in `:inputs`. Suite (10:01:08 ET, load1 2.25, same command): 126 passed, 0 failed (the 118 plus `leaf-edit-rekeys-self-and-dependents`). The published Wave-2 gate EXPECTED keys on `claude/bazel-w2-gate` are updated to match.

Pruning is exact: edit a leaf form, the plan is only that unit plus its true dependents (chain, unchanged-digest prune, diamond, miniature VS leg). Unrelated units are not planned.

Fixture paths (plan §4.2), present and force-added:

    test-fixtures/build/mini/src/mini/core.cljc
    test-fixtures/build/mini/src/mini/app.vs
    test-fixtures/build/mini/src/mini/unused.vs
    test-fixtures/build/mini/java/mini/TimeFiles.java
    test-fixtures/build/mini/py/mini_paths.py
    test-fixtures/build/mini/go/minihttp/minihttp.go

The VS-leg plan uses `mini.core` and `mini.app` (`mini.app` depends on `mini.core`). `mini.unused` is an unrelated VS unit. Java/Python/Go legs are in the tree and are not units of this VS-leg plan.

## Wave-2 gate — the piece W2-B owns

The Wave 2 exit (plan §5) and the coordinator line are: a scripted REPL session produces the exact expected action log, and a second identical session is all cache hits, proven from the log. The real REPL (`session-start.vs` / `session.vs` hooks, VS-leg install, existing session suites, records check, museum rows) remains W2-C's gate. W2-B owns the plan and the Bazel-shaped action log; it does not execute or install.

Two tests cover the log, both under `vs test` on wasmtime, on the miniature VS leg (edit the leaf `mini.core`).

### In-process (tier 1) — `deftest scripted-session-action-log` (unchanged)

`settle-plan` records each planned action into the graph atom's `:actions` and appends the log. Session 2 starts from the same initial graph plus session 1's `:actions`, applies the identical edit, and settles again.

Exact logs (SYNTHETIC: placeholder digests `"core-1"` / `"app-1"`, nil `:rule`/`:tool`/`:cmd`; not the real-fixture keys 685f3ee9… / 4df24fa7…. Same keys in both sessions; printed from the same edit the test runs):

Session 1 — expected `:built` log (tier 2):

    plan=[mini.core mini.app]
    {:label mini.core, :key "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb", :tier 2, :outcome :built, :ms 0}
    {:label mini.app,  :key "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0", :tier 2, :outcome :built, :ms 0}

Session 2 — identical keys, every entry a hit (tier 1), proven from the log:

    {:label mini.core, :key "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb", :tier 1, :outcome :hit, :ms 0}
    {:label mini.app,  :key "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0", :tier 1, :outcome :hit, :ms 0}

### CAS (tier 2) — `deftest scripted-session-cas-hits`

Session 1 is the same SYNTHETIC edit (placeholders `"core-1"` / `"app-1"`, nil action fields) on a graph with `(:cas g)` bound to a fresh W2-A `disk-tier` at `/.vs-src-test/build-engine` (gitignored). The log is the same `:built` rows; `get-manifest` then finds both keys. Session 2 is a new graph atom (`assoc (miniature-graph) :cas t`) with an empty `:actions` map, simulating a new REPL, and the identical edit. Hits are served from `cas/get-manifest`, not from `:actions`.

Session 1 — expected `:built` log (tier 2), then both keys present in the CAS:

    plan=[mini.core mini.app]
    {:label mini.core, :key "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb", :tier 2, :outcome :built, :ms 0}
    {:label mini.app,  :key "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0", :tier 2, :outcome :built, :ms 0}

Session 2 — fresh graph, `:actions` empty, identical keys, every entry a hit (tier 2), proven from the log:

    {:label mini.core, :key "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb", :tier 2, :outcome :hit, :ms 0}
    {:label mini.app,  :key "82f95ed6265183d1e5cdfdbca023379eaa20b16645de9fff16431ecfb864aba0", :tier 2, :outcome :hit, :ms 0}

`mini.unused` is not in the plan or any of the four logs.

What is real: the dirty-set and pruning, the plan (exactly `mini.core` then `mini.app`), W1-B `action-key` (canonical EDN, same keys across sessions), the Bazel-shaped log `{:label :key :tier :outcome :ms}`, hit/miss against the graph atom's `:actions` map (§3.4, tier 1), and hit/miss against a real W2-A `disk-tier` (`get-manifest` / `put-manifest!`, tier 2) when `:actions` misses.

What is a seam: this engine does not execute or install (W2-C). `:built` means the outcome was recorded, not that records were installed; `:ms` is told (0 in the script). The real `session-start.vs` REPL is W2-C's.

W2-B's own brief/plan gate (suite on synthetic + miniature, exact pruning, DP-1 decided and filed) is green. The Wave 2 exit is not closed by this lane alone (see Dependencies).

## Real-fixture keys (Coordinator 12:20 ET)

The logs above are the SYNTHETIC unit-test keys. Over the real `test-fixtures/build/mini` files, with the VS-leg `set-action` fields and project-relative `src/mini/…` paths in `:cmd`, engine B's keys (matching the published table) are:

    mini.core    685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379
    mini.app     4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970
    mini.unused  afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b

Unit digests in `:inputs` are `unit-digest` of `bytes-digest` of the file bytes (records empty). An absolute or repo-relative path in `:cmd` hashes to a different key.

## DP-1 (already filed; decision unchanged)

The var graph is the tree's records, read-only: 18,634 defs, 90,967 edges, 181 units. Full re-derive of `derive-unit-graph` is 4,509–4,707 ms (06:06:28 ET load1 2.13, and the post-split remeasure 4,707 ms). That is too expensive for the fast loop. Derivation stays the method, applied incrementally (`apply-var-edit`): 5 / 9 / 24 / 87 ms for batches of 1 / 4 / 16 / 64 real defs (06:35:14 ET, load1 1.27). One-time load and `index-unit-graph` (~12 s) stay outside the edit loop. No analyzer export.

The 4,509 vs 16,402 ms gap was a regression: at `88c9bc3`, `derive-unit-graph` also built `:members` / `:referrers` / `:edge-n`. Fresh repro at that sha (06:27:07 ET, load1 1.77) split it as shape 4,550–4,644 ms plus the three index passes (1,325 + 5,121 + 5,199). Fixed at the producer by moving indexes to `index-unit-graph`.

## Records

Lane namespace `vs.build-engine`: source + test only, no records (W0-B ruling). Not harvested. Merging W1-C brought in that lane's already-harvested `records/vs.toolchain.build-gen/` (W1-C's carry, stale 0 doubled 0 on their branch). This lane did not harvest or mint. W2-A sources brought in by the merge were not edited and were not harvested here.

## Dependencies still owed

- **W2-C** (`claude/bazel-w2-session` @ `e3a0ce1d65ae4294a70e89c20aba0312e57b723c`, ls-remote at this filing): the real scripted REPL on `session-start.vs` / `session.vs`, VS-leg install of results, existing session suites unchanged-green, records check after harvest, museum rows. Not merged here — that is their lane and their change surface.
- **W2-A** is consumed: merged at `5a9bd1e3c1` and wired so a miss in `:actions` is served from (or recorded to) a real `disk-tier`.

## Corrections banked

- Base: brief step zero expected `f739af1e`; work started on `db4f8f98`, now merged with integration `e26387fb` once Wave 1 landed there. Discriminator: `db4f8f98` was the docs-only C7-STATUS change, parent `f739af1e`; `e26387fb` is the Wave 1 integration merge.
- Path: brief `src/vs/toolchain/build_engine.vs` vs plan §2.1 `src/vs/build_engine.vs`.
- Test path: gate line `test/vs/build_engine_test.vs` vs plan §4.1 `test/vs/build/build_engine_test.vs`. Test follows the gate line.
- `test-fixtures/build/` is ignored by the repo's `build/` gitignore entry; the fixture is force-added.
- Report path: brief names `~/workspace/bazel-vs-impl/lanes/engine/REPORT.md`; plan README does not name an in-repo path. This report is at `docs/bazel-lanes/w2-engine/REPORT.md`, with a copy at the workspace lane path.
- After Wave 1 landed on the integration branch, W1 is consumed by merging that tip, not by merging the four W1 branches separately. Tips already on this lane from the earlier compose/W1-C/W1-D merges were the same shas integration has; they were not ahead.
- W2-A is a listed W2-B upstream; it is merged from its then-current tip (`5a9bd1e3c1`, not the earlier `6c4a205964`) and its files are not edited on this lane.
