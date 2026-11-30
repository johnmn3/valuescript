# JOB REQUEST W4-D-STANDING-GATES-2026-11-29: W4-D gate battery (to Toby, per toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md @ bd9325cd0a)

Filed 2026-11-29 ~23:05 ET (America/New_York) on John's approval (10:58 PM ET: "Yes, file the W4-D gate battery job for J"), and per the coordinator reply of 11:02 PM ET.
Venue: J (preferred), bilbo or frodo, whichever Toby's queue picks. One heavy leg. No Bazel.

**Pin note:** the coordinator asked for a2bedc00dc. This filing pins **f02dc86af0**, the current W4-D tip. It is a2bedc00dc plus one commit, the gate-11 fix: the stray `{:vs/lang true}` dropped from test-fixtures/caps-drift/make-fixtures.vs (fixtures byte-identical). That fix was made after a2bedc00dc, at the coordinator's request, so the battery should measure it. The tree under test is otherwise the same as a2bedc00dc.
The drift-tree branch (claude/bazel-w4-drift-tree @ df6ca1c974) is NOT part of this job. This battery covers W4-D's branch only; the drift-tree fold-in is Toby's merge.

## 1. What runs
```
git clone --single-branch -b bazel-grok/jolt-clj-body-w4d https://github.com/johnmn3/valuescript.git w4d && cd w4d
git checkout --detach f02dc86af05485456c7dcf6f163b78f6da1ffd34
test "$(git rev-parse HEAD)" = f02dc86af05485456c7dcf6f163b78f6da1ffd34 || exit 1
export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=300
bash scripts/gate-battery 2>&1 | tee w4d-gate-battery.log      # bash: scripts/gate-battery is mode 100644 in git (direct exec = exit 126)
bin/vs test -v 'test/vs/(build_drift|build_model|build_proof|build_engine|lpy_narrow)_test\.vs$|vs/build/' 2>&1 | tee w4d-suites.log
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/"
# gate-battery leaves gitignored .work/dsl-port-gate/*.wasm in the tree; check-caps-drift walks it, so move it aside first
[ -d .work ] && mv .work ../w4d-work.aside
bin/vs compile toolchain/check-caps-drift.vs -o /tmp/ccd.wasm && $W /tmp/ccd.wasm "$PWD" 2>&1 | tee w4d-drift.log   # absolute root
bin/vs compile toolchain/check-build-lock.vs -o /tmp/cbl.wasm && $W /tmp/cbl.wasm "$PWD" 2>&1 | tee w4d-lock.log    # absolute root
git status --short | tee w4d-status.log
```

OPTIONAL: re-package the :lpy leg with the narrowed runtime. The runtime is not in git (a :pin on a runtime kept out of git):
- Stage python.narrowed.wasm at test-fixtures/build/mini/out/lpy/python.narrowed.wasm, sha256 aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf.
- Produce it with W4-B's lpy-narrow (claude/bazel-w4-basilisp-grant @ 3ce74e7d8d: `bazel/rules_vs/tools/lpy-narrow/narrow_python_wasm.py IN OUT`) from the box rehearsal python.wasm, sha256 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00.
- That input is NOT on J. J's canonical python.wasm, 9a78637e…, is a different blob and does not give aa68165b. Toby/CAS must ship either the 739110bc input or the aa68165b output first.
- Then run `build-proof --package test-fixtures/build/mini`. Without the file it FAILs, naming that producer (by design). That FAIL is not a regression.

## 2. Staged from
johnmn3/valuescript, branch bazel-grok/jolt-clj-body-w4d, commit f02dc86af05485456c7dcf6f163b78f6da1ffd34. `git ls-remote origin refs/heads/bazel-grok/jolt-clj-body-w4d` returned this sha just before filing.

## 3. Needs
wasmtime 45.x on PATH, git, python3 (gate-battery's own gates call it), and the tree's bin/vs. 2+ cores, ~2 GB disk, about 30 minutes. The box ran 22:18–22:46 ET with a load of 7–20. No Bazel; no network beyond the clone (the optional step needs the staged runtime).

## 4. Outputs
w4d-gate-battery.log, w4d-suites.log, w4d-drift.log, w4d-lock.log and w4d-status.log, with the venue name and wall time. They come back through Toby to bazel-grok/jolt-clj-body UPDATES.md. Commit nothing to the W4-D branch unless Toby chooses to; if so, put them under docs/w4d-drift-budgets/venue/.

## Expected baseline (box receipt, a2bedc00dc, 2026-11-29 22:18–22:46 ET; gate 11 and suites re-run at f02dc86af0)
- **gate-battery: RED, 9 PASS / 8 FAIL** (3 check-imports, 6 check-symbol-fence, 7 check-import-dag, 10 check-core-minimal, 11 check-lang-marker, 14 check-mesh-hooks, 16 check-scaling (exit 2), 17 check-crypto-smoke). The same 8 FAIL on integration ae99ee3df7 on the same box, with the same failure lines for 3, 6, 7, 10 and 14 (claude/bazel-w4-drift-tree docs/w4d-drift-budgets/drift-tree/battery/).
- **gate 11 at f02dc86af0:** `RESULT: FAIL unmarked=162 stray=26 files=735`. Integration shows stray 21; the remaining +5 are W4-B's lpy/py tests (defect line in the mailbox, 22:58 ET).
- **suites:** files=6 pass=6 fail=0. wave2_gate 19/0, build_drift 98/0, build_engine 135/0, build_model 51/0, build_proof 24/0, lpy_narrow 22/0.
- **check-caps-drift: GREEN** (362 wasm artifacts all with a proven set, 2 caps roots, 9 legs, drift holds), with .work set aside.
- **check-build-lock: GREEN** (2 lockfiles verify).
- **git status:** clean.
Treat a different FAIL set, a gate-11 stray count other than 26, or any suite count change as new findings.
