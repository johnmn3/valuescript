# W2-B lane report (engine B core)

## What landed

- Branch `claude/bazel-w2-engine`. Parent of the merge+gate work is `eb4ef638114065431491108b1486aaa8f9b68c67` (the integration merge, ls-remote matched at that push). Cut from `db4f8f98266c59265d7457b0a956b46f9ab2db7c`. The tip sha of this filing is this commit; confirm with `git ls-remote origin refs/heads/claude/bazel-w2-engine`.
- Files (lane):
  - `src/vs/build_engine.vs` — engine B core, IMPL-PLAN §3.4 steps 1–3, incremental `apply-var-edit` / `index-unit-graph`, W1-B key seams, and `settle-plan` (record planned actions into the graph's `:actions` and the Bazel-shaped log). No action execution, no CAS write, no install.
  - `test/vs/build_engine_test.vs` — synthetic graphs, exact pruning, miniature VS-leg, incremental-equals-full, key-inputs shape/stability, and the scripted two-session action-log test.
  - `test-fixtures/build/mini/` — plan §4.2 miniature.
  - `toolchain/build-engine-dp1.vs` — DP-1 harness (records var graph, read-only).
  - `docs/bazel-lanes/w2-engine/REPORT.md` — this report.
- Path: plan §2.1 `src/vs/build_engine.vs` / `vs.build-engine`.
- Key seams: `plan-entry` calls `vs.toolchain.build-keys/action-key`; `unit-kinds` is `vs.toolchain.build-model/units`. `:key-seam` is `:build-keys`. `key-inputs` `:inputs` is a vector of unit-digest strings in unit-id sort order.

## Merges (Wave 1 green, hold lifted)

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

W2-A `claude/bazel-w2-cas` @ `6c4a205964` and W2-C `claude/bazel-w2-session` @ `501bed330e` exist and were not merged (see Dependencies).

## Gate evidence

Tools: wasmtime 45.0.1 at `/home/box/.local/bin/wasmtime`; `bin/vs` 0.0.1 → `scripts/vs-wasm-leg`; `VS_ENGINE=wasmtime`. `vs-aot` is not on PATH.

Command (07:14:33 ET, load1 4.90, nice 19), same pattern as previous runs, on the tree in this commit:

    VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build_engine_test\.vs$'

Result:

    PASS    vs/build_engine_test.vs  (103 passed, 0 failed)
    VS-TEST: files=1 pass=1 fail=0 walled=0

Earlier on the integration-merge tip `eb4ef63811` (07:10:56 ET, load1 1.47): 85 passed, 0 failed. The 103 include those 85 plus the scripted-session assertions.

Pruning is exact: edit a leaf form, the plan is only that unit plus its true dependents (chain, unchanged-digest prune, diamond, miniature VS leg). Unrelated units are not planned.

## Wave-2 gate — the piece W2-B owns

The Wave 2 exit (plan §5) and the coordinator line are: a scripted REPL session produces the exact expected action log, and a second identical session is all cache hits, proven from the log. That full line is W2-C's gate (session.vs / session-start.vs hooks, VS-leg install, CAS persist, existing session suites, records check, museum rows). W2-B owns the plan and the Bazel-shaped action log; it does not execute or install.

`deftest scripted-session-action-log` is that piece, under `vs test` on wasmtime, on the miniature VS leg (edit the leaf `mini.core`). `settle-plan` records each planned action into the graph atom's `:actions` and appends the log. Session 2 starts from the same initial graph plus session 1's `:actions`, applies the identical edit (same source digest, same unit digests), and settles again.

Exact logs (same keys in both sessions; printed from the same edit the test runs):

Session 1 — expected `:built` log (tier 2):

    plan=[mini.core mini.app]
    {:label mini.core, :key "04ffeab2833e91404dcccc337a5d8accbdda554e353adbe921e63b35c0c55fd7", :tier 2, :outcome :built, :ms 0}
    {:label mini.app,  :key "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb", :tier 2, :outcome :built, :ms 0}

Session 2 — identical keys, every entry a hit (tier 1), proven from the log:

    {:label mini.core, :key "04ffeab2833e91404dcccc337a5d8accbdda554e353adbe921e63b35c0c55fd7", :tier 1, :outcome :hit, :ms 0}
    {:label mini.app,  :key "54dd4395e477920aae73be3c31135d333a32ea86ee17da340a2b40209844b9bb", :tier 1, :outcome :hit, :ms 0}

`mini.unused` is not in the plan or either log.

What is real: the dirty-set and pruning, the plan (exactly `mini.core` then `mini.app`), W1-B `action-key` (canonical EDN, same keys across the two sessions), the Bazel-shaped log `{:label :key :tier :outcome :ms}`, and hit/miss against the graph atom's `:actions` map (§3.4).

What is a seam: this engine does not execute or install (W2-C). `:built` means the outcome was recorded, not that records were installed; `:ms` is told (0 in the script). Hits are in-process `:actions` (tier 1, the table the plan names), not a W2-A `mem-tier` / `disk-tier` lookup and not a `session-start.vs` REPL.

W2-B's own brief/plan gate (suite on synthetic + miniature, exact pruning, DP-1 decided and filed) is green. The Wave 2 exit is not closed by this lane alone (see Dependencies).

## DP-1 (already filed; decision unchanged)

The var graph is the tree's records, read-only: 18,634 defs, 90,967 edges, 181 units. Full re-derive of `derive-unit-graph` is 4,509–4,707 ms (06:06:28 ET load1 2.13, and the post-split remeasure 4,707 ms). That is too expensive for the fast loop. Derivation stays the method, applied incrementally (`apply-var-edit`): 5 / 9 / 24 / 87 ms for batches of 1 / 4 / 16 / 64 real defs (06:35:14 ET, load1 1.27). One-time load and `index-unit-graph` (~12 s) stay outside the edit loop. No analyzer export.

The 4,509 vs 16,402 ms gap was a regression: at `88c9bc3`, `derive-unit-graph` also built `:members` / `:referrers` / `:edge-n`. Fresh repro at that sha (06:27:07 ET, load1 1.77) split it as shape 4,550–4,644 ms plus the three index passes (1,325 + 5,121 + 5,199). Fixed at the producer by moving indexes to `index-unit-graph`.

## Records

Lane namespace `vs.build-engine`: source + test only, no records (W0-B ruling). Not harvested. Merging W1-C brought in that lane's already-harvested `records/vs.toolchain.build-gen/` (W1-C's carry, stale 0 doubled 0 on their branch). This lane did not harvest or mint.

## Dependencies still owed

- **W2-C** (`claude/bazel-w2-session` @ `501bed330e`): the real scripted REPL on `session-start.vs` / `session.vs`, VS-leg install of results, existing session suites unchanged-green, records check after harvest, museum rows. Not merged here — that is their lane and their change surface.
- **W2-A** (`claude/bazel-w2-cas` @ `6c4a205964`): persist of outcomes into tier-1/2 CAS (`put-manifest!` / `get-manifest` / `record-action!`), so hits can be disk-tier as well as the in-process `:actions` table. Listed as a W2-B upstream; not merged in this filing (the only overlap with this tree since the W1-B merge-base was `docs/chicory-selfhost/C7-STATUS.md`). Usable when compose lands.

## Corrections banked

- Base: brief step zero expected `f739af1e`; work started on `db4f8f98`, now merged with integration `e26387fb` once Wave 1 landed there. Discriminator: `db4f8f98` was the docs-only C7-STATUS change, parent `f739af1e`; `e26387fb` is the Wave 1 integration merge.
- Path: brief `src/vs/toolchain/build_engine.vs` vs plan §2.1 `src/vs/build_engine.vs`.
- Test path: gate line `test/vs/build_engine_test.vs` vs plan §4.1 `test/vs/build/build_engine_test.vs`. Test follows the gate line.
- `test-fixtures/build/` is ignored by the repo's `build/` gitignore entry; the fixture is force-added.
- Report path: brief names `~/workspace/bazel-vs-impl/lanes/engine/REPORT.md`; plan README does not name an in-repo path. This report is at `docs/bazel-lanes/w2-engine/REPORT.md`, with a copy at the workspace lane path.
- After Wave 1 landed on the integration branch, W1 is consumed by merging that tip, not by merging the four W1 branches separately. Tips already on this lane from the earlier compose/W1-C/W1-D merges were the same shas integration has; they were not ahead.
