# W4-D reds on the W4 landing preview — before / after

Branch `claude/bazel-w4-drift-tree`, cut from `claude/bazel-w4-landing-preview` @ 171dac67b1 (preview of record, compiled-hosts).
Tools compiled from this tree. Times America/New_York (ET), 2026-11-29.

## BEFORE (171dac67b1 as pinned; logs: before.txt)

check-caps-drift tree: RED, 364 wasm artifacts, 10 findings. check-build-lock tree: RED, 1 of 2 lockfiles fail.

| # | Check | Leg / target | Finding | Producing lane | Disposition |
|---|---|---|---|---|---|
| 1 | check-caps-drift | test-fixtures/build/mini //:mini_paths :lpy | UNPROVEN on shared runtime 739110bc…: ceiling exceeds budget by 9 caps | W4-B grant (733f486577 pin, no enforcer) + W4-D miniature (dba46001c2) | (a) stale pins. Fixed by merging bazel-grok/jolt-clj-body-w4d @ a2bedc00dc, which carries W4-B's enforcer claude/bazel-w4-basilisp-grant @ 3ce74e7d8d (narrowed python.wasm aa68165b…, 5-name grant) and W4-D's re-proven miniature (:enforced true). Merge b1ea52a50d, clean. |
| 2 | check-build-lock | test-fixtures/build/mini //:mini_paths :lpy | same UNPROVEN finding | same | (a) same fix, same merge |
| 3–6 | check-caps-drift | bazel/rules_vs/examples/w4c/fx/jank/{declared_ok,hello_src,over_import,over_import_src}.wasm | no proven set on file | artifacts: W4-C go-jank (4a657d15e7); census build/proof.edn: W4-D | (b) W4-D's set is wrong (census at dba46001c2 predates W4-C's fixtures). Fixed here: build-proof --tree |
| 7–10 | check-caps-drift | test-fixtures/build/w4c/jank/{declared_ok,hello_src,over_import,over_import_src}.wasm | no proven set on file | same | (b) same fix |
| 11 | check-caps-drift | toolchain/fixtures/teavm-timefiles.wasm | no proven set on file | artifact: W4-A teavm-b (1128747c21); census: W4-D | (b) same fix |

Nothing waits on W6: the :lpy grant is enforced at analysis by W4-B's 3ce74e7d8d enforcer. Runtime enforcement through W6 check-world!/Roots is still future work, but no red depends on it.

## Fix commits

- b1ea52a50d: merge W4-D @ a2bedc00dc (clean). It made the generated tree stale (new toolchain/lpy-grant.vs and src lpy_grant.vs); logs: genfresh-after-merge.txt.
- Regen commit: build-gen 537 targets; build-starlark 55 files, stamp d691867d…; build-proof --tree: 375 artifacts · 3870 imports · 0 unknown · 23 refused (+9 census entries, 0 changed); logs: regen.txt.

## AFTER (logs: after.txt)

| Check | Result |
|---|---|
| check-caps-drift tree | GREEN: 371 wasm artifacts all with a proven set · 2 caps roots, 9 legs · drift holds |
| check-caps-drift --root mini | GREEN: 8 legs, drift holds |
| check-build-lock tree | GREEN: 2 lockfiles verify |
| check-build-lock mini | GREEN: 8 targets, 8 legs |
| check-build-gen-fresh | PASS both halves |
| records check | stale 0 · doubled 0 (definitions 18634) |

Out of scope: per the coordinator, compiled-hosts owns the preview's freshness failure and three missing-fixture suites, and owns W4LP-1. This branch does not touch them.
