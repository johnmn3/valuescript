# Lane U — GenResources in-body proof — VERDICT (2026-11-14, Lane U + Lane U2)

Charter: run the route2 "cohost" role IN-BODY on an image built at the
lane-m/teavm-c1 tip, proving the chunked GenResources (blob fc53b626)
end-to-end: build severe 0 with the outline gate armed; the role boots
stock core.clj from :root resources through the chunked generator's
output; ADAPTER=:teavm; COHOST-EVAL = 500500 / 610 / {:n 1 :k [1 2]} /
"1.12.0"; founding battery line; EVJ1 lines verbatim.

## Verdicts (final run = driver5, J, 2026-11-14 ~10:39 ET)

- RUN 1 (staging): PASS — RUN1-GATE-PASS, image 46,437,063 B,
  namespaces recorded 86 (INITS-U=86).
- RUN 2 (proof build): **PASS** — build rc=0; BUILD-MS 439258;
  classes 11245; **severe 0**; OUTLINER outlined=9 skipped=0,
  incl. cohost.rewrite$checked_native_STAR_::invokeStatic outlined=7
  (the 156,060 B body that walled Lanes F/P); REFLECT-CENSUS-TOTAL
  825 classes / 6572 methods / 974 ctors; image sha256
  41076d38554ebc271d4aa21a479961e95bcce118c0e48092fc68f745623c39ae,
  56,719,255 B. RES-COUNT=76 resources through the chunked
  GenResources.
- Exchange regression: **PASS** — EXCHANGE-8 PASS (CALL1=42,
  CALL2={:doubled 42, :from-peer 6}, SERVED=2); **EVJ1 ENGAGED
  files=1 magic=1**; CONTENTION PASS N=600 of 600; SNAPSHOT-JOIN
  PASS N=600; digests equal on both bodies at both checkpoints.
- Generated registry: **PROVEN, both key forms** — driver5's
  generated ressrc/spike/Resources.java and compiled
  c/res/spike/Resources.class contain both
  "cohost-res/clojure-1.12.0/clojure/core/specs/alpha.clj" and
  "clojure/core/specs/alpha.clj" (and likewise every other .clj).
- Cohost role in-body: **NOT PROVEN** — the role opens and boot!
  dies: "Syntax error macroexpanding clojure.core/ns at (0:0)".
  Cause chain (probe body, same composition + a catch wrapper;
  probe build severe 0, classes 11247): CAUSE 1 =
  java.io.FileNotFoundException "Could not locate
  clojure/core/specs/alpha__init.class, clojure/core/specs/alpha.clj
  or clojure/core/specs/alpha.cljc on classpath", phase
  :macro-syntax-check of clojure.core/ns.

## The defect the proof exposed (measured, with provenance)

Two resource planes exist in-body. (1) cohost's explicit
spike.Resources plane: boot!'s :root slurp resolves the prefixed
keys and boot proceeds into compilation. (2) The compiled Clojure's
internal RT.load plane: the ns macro's spec syntax check requires
clojure.core.specs.alpha through the classpath loader, which does
NOT consult the generated registry — the FNFE fires with both key
forms verifiably present in that registry. On the JVM seat the host
spec jars satisfy the same lookup (discriminator: identical vendor
tree + identical resources, JVM seat BOOT-OK, evals exactly
500500 / 610 / {:n 1, :k [1 2]} / "1.12.0").

Lane U's dual-registration fix (register every .clj under both the
prefixed and unprefixed names; LICENSE prefixed-only) is therefore
proven INSUFFICIENT: it cured the registry; the wall is the RT.load
plane behind it. The GenResources question is answered — the
chunked generator and its registry are proven. Fix planes for the
RT.load wall, priced and unchosen (coordinator disposition):
(i) embed the stock sources as real classpath resources the fork
classlib's loader serves; (ii) force-compile clojure.spec.alpha +
clojure.core.specs.alpha (+deps) into the image so RT.load's
__init.class arm hits; (iii) cohost.boot loads the spec libs
through its own loader before the first ns form compiles
(upstream change; the first-form chicken-and-egg must be answered
in the derivation).

Provenance: J trees = lane-u-dispatch clone @ 6ecde95f (script
content-asserts GenResources fc53b6267a61, outliner 9a81050b65f4,
WasmGCTarget 3f0da329b676, vendor hosts/jvm.clj 7d33528e7172 at
every run) + probe-u clone for the cause-chain probe; script
sha256 4dfc7f39f3b34ca9c4b76a71f40b93b0cd89fe1f797151ccc52336ae79e9fb82
== the copy banked on c1 @ 4574693016; tools on J: JDK 21.0.9,
Node v24.4.1; fresh staging YES. Venue history: driver4's RUN 2
died rc=124 (the script's own 2700 s timeout) inside generation
under J's third load-wedge (load ~150, no severe emitted) — a
venue kill, preserved as build-body-driver4.log on J; driver5 is
the same script resumed in the same workdir on the calmed box.
Raw logs on J: ~/lane-u-dispatch/{driver5 log as
~/lane-u-dispatch-driver5.log, build-body.log, run-exchange.log,
run-cohost.log}, ~/probe-u/{probe3-driver.log, build2.log,
run-cohost2.log}.
