# JOB REQUEST — W4LP-1 — Wave 4 landing-preview full suite battery

Lane: Wave 4 landing preview (close-out item 14 PREP). Preview only; land nothing.
Job id: W4LP-1
To: Toby.

This is the long full-suite battery for the merged preview tree. It may run on **J, bilbo, or frodo**, whichever Toby's queue picks. It is the job that may use those venues; the box already ran the quick checks and each lane's named suites (see mailbox red/green table). Do not wait on this from the box. Do not run this as a reason to delay a land decision — it is a receipt, not a gate claim.

If the queue can fan out, split into the three shards below. Each shard pins the **same** pushed preview sha. Bazel is **not** required and must not be treated as part of this job (per-lane sister-runtime Bazel jobs stay on their own requests).

## Pin

- Repo: `johnmn3/valuescript`
- Branch: `claude/bazel-w4-landing-preview`
- **Sha (checkout this, not the branch tip if it later only grows docs):** `171dac67b1e7729b5e1cb1e5fd4480152939980b`
- Verify: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w4-landing-preview` was this sha when the preview tree was pushed. A later docs-only commit that only adds this job-requests/ tree does not change the tree under test; still run against `171dac67b1e7729b5e1cb1e5fd4480152939980b`.
- Base: integration `claude/zealous-lamport-t99phl` @ `ae99ee3df7abb990b1cdf1fd6916c63868a435cf`, plus six `--no-ff` merges in order and one generator-refresh commit (this sha).

Checkout:

```
git fetch origin claude/bazel-w4-landing-preview
git checkout --detach 171dac67b1e7729b5e1cb1e5fd4480152939980b
```

Work from the tree root. `bin/vs` preopens the repo as `/`, so every `.vs` tool below is passed `/` as the root, not `$PWD`.

## Needs

- `wasmtime` on PATH (box used 45.x class via `VS_ENGINE=wasmtime`), `git`, the tree's `bin/vs`.
- 2+ cores. Shard A benefits from 6 cores for `VS_TEST_JOBS=6` on the first receipt pass.
- Disk: checkout is ~1.0G. Budget **8G per shard** for the tree plus the wasmtime compile cache. Do not share an output / cache dir across shards. Stay within half the venue's free space.
- Env for every test command: `VS_ENGINE=wasmtime`. Threading tests need `VS_TEST_TIMEOUT=300` (they compile-timeout at 60s and 180s on a box-class machine; they PASS at 300s).
- No Bazel. No `records.py`. No writes from `toolchain/records.vs` (check mode only).

## Shared checks (run once; attach to any shard, preferably A or C)

From the tree root:

```
VS_ENGINE=wasmtime bin/vs toolchain/records.vs check /
VS_ENGINE=wasmtime bin/vs toolchain/check-build-gen-fresh.vs /
VS_ENGINE=wasmtime bin/vs toolchain/check-caps-drift.vs /
VS_ENGINE=wasmtime bin/vs toolchain/check-build-lock.vs /
```

Expected (box, 2026-11-29 evening ET, America/New_York, at this sha):

| Check | Expected | Classification |
| --- | --- | --- |
| `records.vs check /` | exit 0 · `stale 0 · doubled 0` (box: `definitions 0 · stale 0 · doubled 0 · layout value 0 collection 0 none 0 · untagged 0 · unpriced 0 · minter None 0`) | GREEN |
| `check-build-gen-fresh.vs /` | exit 0 · PASS targets.edn byte-identical · PASS Starlark tree byte-identical | GREEN |
| `check-caps-drift.vs /` | exit 1 · `364 wasm artifacts · 2 caps roots, 9 legs (8 manifest-only) · 6 EXPECT-RED fixture dirs skipped (10 finding(s))` | RED, all lane-own (not merge-introduced). 1× `//:mini_paths` `:lpy` UNPROVEN (jolt-w4d pin; grant not enforced until W6 check-world!/Roots). 8× w4c/jank `*.wasm` with no proven set on file (go-jank fixtures; not in `build/proof.edn` on that pin). 1× `toolchain/fixtures/teavm-timefiles.wasm` with no proven set (teavm-b fixture; not in `build/proof.edn` on that pin). |
| `check-build-lock.vs /` | exit 1 · `PASS . (0 targets with :caps, 0 legs)` · RED `test-fixtures/build/mini` same `:lpy` UNPROVEN line · `RED /: 1 of 2 lockfiles fail` | RED, lane-own (jolt-w4d), same `:lpy` finding |

A new finding, a missing expected finding, or a change in those counts is merge-introduced until proven otherwise against integration `ae99ee3df7` or the lane pin.

## Shards

Each shard pins `171dac67b1e7729b5e1cb1e5fd4480152939980b`. Run them on J, bilbo, or frodo in any assignment. Shard A is the longest; prefer a venue with headroom for it.

### W4LP-1A — cap-p1 named suites + 119-file G1 receipt (longest)

Named suites (box already GREEN at the counts below):

```
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'cap_registry_test\.vs$|cap_test\.vs$|host_carriers_test\.vs$|host_roots_test\.vs$|caps_ctor_gate_test\.vs$|host_check_world_test\.vs$|host_error_shape_test\.vs$|host_carrier_error_shape_test\.vs$|cap-test/conformance_test\.vs$|host_lower_test\.vs$|host_lower_carriers_test\.vs$|host_bridge_test\.vs$'
VS_ENGINE=wasmtime bin/vs tools/caps-ctor-check.vs
```

Expected: `VS-TEST: files=12 pass=12 fail=0 walled=0` with

- `cap-test/conformance_test` 129/0
- `cap_registry_test` 206/0
- `cap_test` 411/0
- `caps_ctor_gate_test` 103/0
- `host_bridge_test` 11/0
- `host_carrier_error_shape_test` 6/0
- `host_carriers_test` 241/0
- `host_check_world_test` 22/0
- `host_error_shape_test` 20/0
- `host_lower_carriers_test` 16/0
- `host_lower_test` 31/0
- `host_roots_test` 48/0
- `caps-ctor-check: clean files=528` (exit 0)

**119-file receipt battery** (the long job). Path list: `docs/bazel-lanes/w4-landing-preview/job-requests/W4LP-1-receipt-paths.txt` (119 paths from `.vs-test-receipt.json`, excluding fixtures `src-editing/app.vs` and `src-editing/helpers.vs`, same discovery as Phase 1 G1). Do **not** run the default 779-file `bin/vs test` tree.

If this job-requests file is not in the detached pin (it was added in a later docs commit), take the path list from the preview branch tip or reconstruct it the same way from `.vs-test-receipt.json` at the pin. The path list is also in this directory on the branch.

```
# ERE of the 119 paths, then the G1 timeout protocol:
# 1) VS_TEST_TIMEOUT=60 VS_TEST_JOBS=6
# 2) rerun remaining compile-timeouts at VS_TEST_TIMEOUT=180 VS_TEST_JOBS=2
# 3) rerun remaining threading compile-timeouts once at VS_TEST_TIMEOUT=300 VS_TEST_JOBS=1
LIST=docs/bazel-lanes/w4-landing-preview/job-requests/W4LP-1-receipt-paths.txt
ERE=$(awk '{gsub(/[.[()|+?*^$\\]/,"\\\\&"); printf "%s%s$", (NR>1?"|":""), $0}' "$LIST")
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=60 VS_TEST_JOBS=6 bin/vs test -v "$ERE"
```

Expected after the 300s threading reruns, comparable to integration `ae99ee3df7` and cap-p1 G1: **files=119 pass=112 fail=5 walled=2**.

Known PRE-EXISTING (same on integration; not a merge regression if the line is unchanged):

- FAIL `vs/intrinsic_callee_drift_test.vs` (5 passed, 1 failed)
- FAIL `vs/runtime_features_test.vs` (43 passed, 3 failed)
- FAIL `vs/str_bytes_test.vs` (54 passed, 5 failed)
- FAIL `vs/binary_abi_test.vs` (97 passed, 2 failed)
- FAIL `vs/wasm/phase_w4_roundtrip_test.vs` (196 passed, 1 failed)
- WALLED `vs/fn_self_slot_test.vs` (compile: Unable to resolve symbol: `make-vector`)
- WALLED `vs/toolchain_bake_test.vs` (run: form 364 `vs.toolchain.bake/json-text`)
- Threading (`vs/threading/pool_api_test.vs`, `pool_shutdown_test.vs`, `thread_join_test.vs`): compile-timeout at 60s and 180s; PASS at 300s (10/0, 3/0, 10/0)

Classify any additional fail or wall as merge-introduced, and rerun the same path on integration `ae99ee3df7` before calling it a preview-merge defect.

### W4LP-1B — linker-latency + teavm-b + basilisp

```
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'link_latency_test\.vs$'
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'vs/(build_tags_java|build_proof|toolchain_wasm)_test'
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'vs/(build_tags_py|lpy_determinism|lpy_prove)_test'
```

Expected (box, this sha):

- `link_latency_test` 63/0 · files=1 pass=1
- `build_proof_test` 27/0 (teavm-b count, includes `teavm-real-fixture`; jolt's earlier 24 is the pre-teavm figure)
- `build_tags_java_test` 37/0
- `toolchain_wasm_test` 70/0
- `build_tags_py_test` 34/0
- `lpy_determinism_test` 13/0
- `lpy_prove_test` 36/0

### W4LP-1C — jolt-w4d + go-jank

```
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'vs/(build_drift|build_model|build_engine)_test'
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'wave2_gate_test\.vs$'
VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300 bin/vs test -v 'vs/(build_tags_go|build_jank|build_twice|rules_vs_w4c_static)_test'
```

Expected (box, this sha):

- `build_drift_test` 92/0
- `build_engine_test` 135/0
- `build_model_test` 51/0
- `wave2_gate_test` 19/0
- `build_jank_test` 23/0
- `build_tags_go_test` 43/0
- `build_twice_test` 7/0
- `rules_vs_w4c_static_test` 43/0

(`build_proof_test` 27/0 lives in shard B; do not treat a second run as a new result.)

## Outputs

Commit receipts back under `docs/bazel-lanes/w4-landing-preview/evidence/venue/` on `claude/bazel-w4-landing-preview` (do not push to integration or main):

- `W4LP-1-checks.log` (the four toolchain commands and their stdout)
- `W4LP-1A.log`, `W4LP-1B.log`, `W4LP-1C.log` (full `bin/vs test` output, including the 119-file combined counts)
- A one-page `W4LP-1-SUMMARY.md` with files/pass/fail/walled per command, and a classification (pre-existing / lane-own / merge-introduced) for every red
- `WALL-SEC` / machine name (J, bilbo, or frodo) per shard

Do not commit wasmtime caches or `build/` scratch besides what the tree already tracks.

## Re-derive — freshness and the three "missing fixture" suites (2026-11-29 10:06 PM ET)

Toby's stream-1 Wave 4 ready-set landing battery (9:41 PM ET) reported `check-build-gen-fresh` FAIL (targets.edn plus four stale Starlark files) and `build_proof`, `repl_build`, and `wave2_gate` FAIL on "missing fixture files / an EOF read". Re-derived on this preview at the fixture/file level, tree-at-guest-root (cwd = tree root, `bin/vs` preopens the repo as `/`, tools take `/`):

| Check or suite | Stream-1 battery (Toby 9:41 PM) | Preview @ 171dac67b1e (this box) |
| --- | --- | --- |
| `check-build-gen-fresh.vs /` | FAIL, five stale generated lines | GREEN — PASS targets.edn · PASS Starlark (generator refresh is this sha) |
| `build_proof_test` | FAIL, missing fixture / EOF | GREEN 27/0. `toolchain/fixtures/hello.wasm` (148,599 B) and `teavm-timefiles.wasm` are in the tree. |
| `repl_build_test` | FAIL, missing fixture / EOF | GREEN 24/0. `test-fixtures/build/mini/src/mini/core.cljc` (and `app.vs`, `unused.vs`) are in the tree. The suite slurps `/test-fixtures/build/mini/src/mini/…`. |
| `wave2_gate_test` | FAIL, missing fixture / EOF | GREEN 19/0. Fixture `test-fixtures/build/mini`. |

No producer source fix was required on this tree: freshness was already regenerated in `171dac67b1e`, and the three fixtures are present. The same three suites failed on the Wave 3 merged-tree battery under a host-root mount and passed under the tree-at-guest-root invocation (coordinator, 2:14 PM ET, 2026-11-29): they read tree-relative fixture paths (`toolchain/fixtures/…`, `/test-fixtures/…`). A host-root mount fails them spuriously even when the files exist. Run this job from the tree root with `/` as the tool root, as in the commands above.

`repl_build_test` (24/0) may be added to shard B or C if Toby wants it in the official receipt; it is not in the 119-file G1 list.
