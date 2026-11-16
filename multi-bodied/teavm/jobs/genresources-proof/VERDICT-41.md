# GenResources / RT.load — CLOSING VERDICT on heron #20: NOT PASS (Lane U9, 2026-11-14)

The full proof at the fixed composition, run as heron DISPATCH #20
(driver v3, run-lane-u6-dispatch-v3.sh beside this file, sha256
71075b77c9783903474c8f9c65e1c8e1aaab2cae50180d2196d8c84da997b9c7;
HEAP=12g). RESULT #20 (heron, 2026-11-14 21:33 ET) judged EXACTLY
against lane-u8/MANIFEST.md (teavm-driver/work/lane-u8/ on
lane-m/coord-mailbox). Verbatim lines: result20-key-lines.txt.

| Gate (MANIFEST) | RESULT #20, verbatim | Judged |
|---|---|---|
| HEAD + six blobs = EXPECT | `HEAD=c8d6b0e358453be3c7f02a33ac3a2dcca2b22175`; GEN/OUTLINER/TARGET/JVM/PLUGIN/URLS blob = EXPECT (all six) | PASS |
| RUN 1 | `BUILD-MS 204818 classes 10019 severe 0` / `RUN1-GATE-PASS` | PASS (heron notes 204818 is byte-identical to #17: RUN 1 image reused from kept WORK) |
| RUN 2 | `BUILD-MS 556049 classes 12624 severe 0` / `IMAGE sha256=4ef9c83f…eb680b bytes=64234812`; outlined=10 per heron prose (no outlined= line printed) | PASS (12g clears #17's 10g OOM) |
| EXCHANGE | `exchange rc=1` — `FAIL Error: No matching method aset found taking 3 args` at `eve.mem$i32_pattern_bytes::invokeStatic` via `clojure.lang.Reflector::invokeStaticMethod` | **FAIL** |
| COHOST role (ADAPTER / COHOST-EVAL 500500 / 610 / {:n 1 :k [1 2]} / "1.12.0" / BATTERY / EVJ1 / RUNNER-RESULT) | `cohost rc=1`, same aset frame chain, then `Error: worker exit 1`; no COHOST-ADAPTER, COHOST-EVAL, COHOST-BATTERY, EVJ1, COHOST-RUNNER-RESULT line | **FAIL (unreached)** |
| DRIVER-DONE / exit 0 | `LANE-U3-DISPATCH-DONE`, exit 0 despite rc=1 legs (driver defect: does not propagate leg rc) | NOT PASS |

VERDICT: **NOT PASS.** The build half of the proof is now green at
12g (severe 0 both runs, image produced); both runtime legs die in
eve.mem init, before the role, on a reflective `RT.aset`.

## Locus (named by RESULT #20; re-derived at the current pins, Lane U9)

- Tree: #20 built c1 @ c8d6b0e3. Its vendored `eve/src/eve/mem.cljc`
  (blob 74e4f9d3446e) and `eve/adapters/core/clojure/src/eve/host.cljc`
  (blob 7d615e59711d) are byte-identical at the current c1 and c10 tips
  (post Lane J re-vendor to eve 8f01a927) and at release/eve-0.9.3.2 @
  c19cff0a. The defect is live at every current pin.
- Source: `i32-pattern-bytes` computes its four octets through a local
  `(fn [x] (unchecked-byte ...))`; a fn returns Object, so on the JVM
  family the four `(aset bs i bN)` (eve.host/aset = clojure.core/aset,
  inline `RT.aset`) compile as reflective calls with arg types
  `[B, int, unknown`. On the JVM the runtime Reflector resolves
  `RT.aset(byte[],int,byte)`; in the TeaVM image it finds no match.
- Fresh repro (box, JDK 21.0.13, Clojure 1.12.0, *warn-on-reflection*,
  `(require 'eve.mem)` from release/eve-0.9.3.2 @ c19cff0a, 1.1 s):
  `Reflection warning, eve/mem.cljc:261:11 - call to static method aset
  on clojure.lang.RT can't be resolved (argument types: [B, int, unknown).`
  (and :262, :263, :264) — the exact 4 sites.

Provenance: tree c1 @ c8d6b0e3 (six blobs EXPECT); tools on heron
JDK 21.0.12.1 / Node v24.4.1, Google Maven mirror; WORK
~/lane-u6-heron (kept, resumed); payload sha 71075b77 verified unedited.
Re-derivation: box JDK 21.0.13, Clojure 1.12.0, fresh worktree of
release/eve-0.9.3.2 @ c19cff0a.
