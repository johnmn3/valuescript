# GenResources / RT.load — VERDICT on heron #31: NOT PASS (Lane U10, 2026-11-14)

Heron DISPATCH #31: the full proof re-run at the eve.mem reflective-aset fix, driver v3
(sha256 71075b77…) unedited, FRESH WORK ~/lane-u9-heron. RESULT #31 (heron, 22:24 ET)
judged EXACTLY against lane-u8/MANIFEST.md. The verbatim lines are in result31-key-lines.txt.

| Gate (MANIFEST) | RESULT #31, verbatim | Judged |
|---|---|---|
| HEAD + six blobs = EXPECT | `HEAD=6eed23e5770e60fffd2b8ad68a152ad51351e432`, all six = EXPECT; mem.cljc blob `ae1dee031f9b…` (the fix) | PASS |
| RUN 1 | `forkjars rc=0`; `OUTLINER: outlined=1`; `BUILD-MS 128870 classes 10018 severe 0`; `RUN1-GATE-PASS` | PASS |
| RUN 2 | `OUTLINER: outlined=10`; `BUILD-MS 527608 classes 12624 severe 0`; `IMAGE sha256=e4eba64c…f8c8c bytes=64235875` | PASS |
| EXCHANGE | `exchange rc=0`; `EXCHANGE-8 PASS CALL1=42 CALL2={:doubled 42, :from-peer 6} SERVED=2`; `CONTENTION PASS N=600 of 600`; `SNAPSHOT-JOIN PASS N=600` | PASS (the aset fix is confirmed in-image) |
| COHOST role | `cohost rc=1`: `a MARK cohost-required` then `FAIL Error: Syntax error compiling fn* at (0:0).`. Frames: `Compiler$CompilerException::<init>` ← `Compiler::analyzeSeq` ← `Compiler::analyze_0` ← `Compiler::eval` ← `Compiler::eval` ← `clojure.core$eval::invokeStatic`. There is no ADAPTER, COHOST-EVAL, BATTERY, EVJ1 or RUNNER-RESULT line | **FAIL** |
| DRIVER-DONE / exit 0 | `LANE-U3-DISPATCH-DONE` with exit 0 despite cohost rc=1 (the v3 driver defect, fixed here as v4) | NOT PASS |

VERDICT: **NOT PASS.** The build half and the exchange regression are green. The cohost
source-boot role dies at its first host eval, before the adapter line.

## Locus: re-derived. NOT a point defect: the role's premise meets the fork's closed world

- **Cause chain.** RESULT #31 does not print it, because worker.mjs carries only the JS-side
  stack. Any next in-image run must capture it from inside the body; Lane U2's catch-wrapper
  precedent gives the BOOT-CAUSE-CHAIN lines. The expected chain is derived in the miniature
  below: `CAUSE 0 CompilerException | Syntax error compiling fn*` →
  `CAUSE 1 UnsupportedOperationException | defineClass: no runtime class definition`.
- **Mechanism (tree read at c1 6eed23e5).**
  - `cohost.adapter`'s default `:eval` is `clojure.core/eval`, and `cohost.hosts.teavm`
    overrides neither `:eval` nor `:ensure-bare-ns!`.
  - `:ensure-bare-ns!` itself evals an `ns` form. `invoke-member` evals a `fn*`.
  - Every core.clj top form cohost boots goes through `host/eval-form`.
  - `Compiler.eval` wraps every non-`def` collection form in `(fn* [] form)` and compiles it.
    That calls `DynamicClassLoader.defineClass`, which in the image is the StubPlugin's
    thrower (`UnsupportedOperationException "defineClass: no runtime class definition"`,
    StubPlugin.java:86-89, P13 SCAFFOLDING by design).
  - So in-image, every source-boot eval except a bare `def` dies this way.
  - The `do`-split double `Compiler::eval` frame matches the `ns` expansion, which is most
    likely `ensure-bare-ns!` on the core ns at boot.cljc:960. That is inferred, not measured
    in-image.
- **Miniature (box, JDK 21.0.13, Clojure 1.12.0, 1.0 s; jobs/lane-u10/).** Stock Clojure with
  a shadow DynamicClassLoader whose defineClass throws the image's exact exception.
  - Control: all four arms are OK.
  - Refused, ensure-bare-ns / invoke-member / plain-call arms: each gives
    `Syntax error compiling fn*` → `defineClass: no runtime class definition`, with frames
    `analyzeSeq ← analyze ← eval ← eval`. This is the #31 shape.
  - Refused, `def`-constant arm: OK (it compiles no fn class).
- **Not involved.**
  - eve/flat/chunk.cljc's reflection warnings: there is no Reflector frame, and the failure
    is in the Compiler before any Eve call.
  - Class reflection and missing classes: the chain is the Compiler's own class definition.
- **Correction (phantom claim dies).** c10 Turn 34(c) says that cohost.boot/eval-str was
  "proven in-body by the 'cohost' role". c10 Turn 32 ("The 'cohost' role has still never
  run in-body") and this run show that claim is false. Before #31 the role had never
  reached its first eval in-body. The Tier-B :form ruling built on it is therefore
  unproven too. The discriminator is the miniature's refused plain-call arm.
- **Fix shape.** This is not small, so no fix is landed. It is a decision for the owner:
  1. Give the `:teavm` seat a non-compiling evaluator as its `:eval` / `:ensure-bare-ns!`.
     That is the C2 interpreter on lane-m/teavm-c2, which is a port.
  2. Boot from the snapshot (Lane P). That covers the core, but not COHOST-EVAL's runtime
     evals, which still need (1).
  3. Re-scope the charter's in-body COHOST-EVAL gate.

## Driver defect: FIXED at the producer (v4, beside this file)

run-lane-u6-dispatch-v4.sh (sha256 4997328bec605a27113b99d92315724bbfc2f32856cbc6d81cf4fb9fad7f27bf)
is v3 plus three changes: a `RUN2-GATE-PASS` line after IMAGE, a DONE line that carries
`exchange=<rc> cohost=<rc> rc=<n>`, and `exit 5` when any leg is non-zero. The builds are
unchanged. Local proof: bash -n clean; the tail is exercised on 5 rc pairs (0/0 → rc 0;
1/0, 0/1, 1/1, 124/0 → rc 5); see jobs/lane-u10/rc-proof.txt.

Provenance: tree c1 @ 6eed23e5 (six blobs EXPECT, mem ae1dee03); heron JDK 21.0.12.1 /
Node v24.4.1; fresh WORK ~/lane-u9-heron. Re-derivation: box JDK 21.0.13, Clojure 1.12.0
(+ spec.alpha 0.5.238, core.specs.alpha 0.4.74), tree read at c1 6eed23e5.
