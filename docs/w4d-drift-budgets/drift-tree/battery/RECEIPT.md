# W4-D gate battery: box receipt (NOT a J/venue receipt)

Pin: bazel-grok/jolt-clj-body-w4d @ a2bedc00dc537e887b3af02b46371db153c99c79, a clean detached worktree. Box grok-bot-vm, 2026-11-29 22:18–22:46 ET (America/New_York). Steps follow JOB-DRAFT-W4D-gate-battery.md, which is still NOT filed: J filing waits on John.

| Step | Result | vs integration ae99ee3df7 (same box) |
|---|---|---|
| bash scripts/gate-battery | RED: 9 PASS, 8 FAIL (3 check-imports, 6 symbol-fence, 7 import-dag, 10 core-minimal, 11 lang-marker, 14 mesh-hooks, 16 scaling, 17 crypto-smoke) | Same 8 FAIL, same exits. The failure lines for 3, 6, 7, 10 and 14 match (cmp.txt). Gate 11 alone differs: stray 21→27, files 726→735 |
| W4-D suites (build_drift, build_model, build_proof, build_engine, lpy_narrow, vs/build/) | files=6 pass=6 fail=0: wave2_gate 19/0, build_drift 98/0, build_engine 135/0, build_model 51/0, build_proof 24/0, lpy_narrow 22/0 (w4d-suites-rerun.log) | n/a |
| check-caps-drift | GREEN with .work set aside: 362 artifacts, 9 legs, drift holds (w4d-drift-clean.log). Right after gate-battery: RED, 4 findings, all .work/dsl-port-gate/*.wasm scratch that gate-battery leaves behind (w4d-drift.log) | n/a |
| check-build-lock | GREEN: 2 lockfiles verify | n/a |
| git status after | clean | n/a |

Gate 11 delta: 6 new STRAY files, i.e. a {:vs/lang true} marker on a non-language ns that is not on the OPT_IN list.
- W4-D: test-fixtures/caps-drift/make-fixtures.vs (added in 68e9cdfeeb9). Defect, W4-D's own. Not fixed on the a2bedc00dc pin.
- W4-B (basilisp lanes): test/vs/build_tags_py_test.vs (4a390eb194), lpy_determinism_test.vs, lpy_prove_test.vs, lpy_grant_test.vs (44d5965177), lpy_narrow_test.vs (3ce74e7d8d). Defect for W4-B to resolve.

Gate 11 already FAILs on integration, so this delta does not turn the battery from green to red. It does make the existing red bigger.

Run notes:
- attempt1/: a direct exec of scripts/gate-battery gave exit 126, because the file is mode 100644. Rerun with bash.
- The first suites pass (w4d-suites.log) was cut short when an attempt-1 leftover process was killed. w4d-suites-rerun.log is the receipt.
