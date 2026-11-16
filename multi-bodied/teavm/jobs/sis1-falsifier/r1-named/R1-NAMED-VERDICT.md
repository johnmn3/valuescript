# R1 NAMED-PACKAGE WIDENING — VERDICT: PASS (tier 1)

Lane G, 2026-11-14. John's route (2026-11-13 18:29 ET):
"census-price a core package set and widen to exactly that."

## The named set (defined ONCE in the supplier's NAMED_PACKAGES)

Tier 1 — 17 packages + the retained CLJ_DATA class list (28):
java.lang, java.lang.reflect, java.lang.invoke, java.lang.ref,
java.lang.annotation, java.util, java.util.concurrent,
java.util.concurrent.atomic, java.util.concurrent.locks,
java.util.function, java.util.zip, java.io, java.math,
java.time, java.time.chrono, java.time.temporal,
java.time.format.
Census price (diag instrument, exact-package): 687 classes /
6,526 methods / 895 ctors; + CLJ_DATA 28 / 976 / 48 → 7,502
answered methods. One measured exclusion inside the set:
java.lang.Class (34 methods / 1 ctor) — answering it makes V8
reject the module (class-info struct mistyping in the fork's
WasmGC class-info generation; bisected g20–g23); the
pre-widening configuration never covered Class either.

Tier 2 — PRICED, ATTEMPTED, OUT: +20 packages (java.util.stream
+ impls, java.util.regex, java.nio.*, java.net, java.text,
java.util.jar/logging/random, java.security; +620 classes /
4,205 methods / 670 ctors). Build g44 FITS at HEAP=10g (72,235 ms,
classes 6,214, no thrash) but generation is severe 15: members
offered from JDK-fallback model classes the classlib does not
implement (FileChannel.read/MapMode/open, BasicFileAttributeView,
URLClassLoader.<init>, System.loadLibrary,
SecurityManager.checkPermission, Properties.loadFromXML).
Tier 2 joins the set only when a build carrying it completes;
it has not. The named set is tier 1.

## Acceptance (all three legs, build g43)

- (a) BUILD COMPLETES at HEAP=10g on J: BUILD-MS 69,261,
  classes 6,053, **severe 0**, NSTABLE-GATE kept=5561 dropped=73.
- (b) CENSUS == SET: REFLECT-CENSUS-TOTAL 828 classes / 6,506
  methods / 978 ctors; census_check2.py → **CENSUS GATE: PASS**
  (DRIFT 0; spots ArrayList (29,3), CRC32 (6,1), String (65,9),
  StringBuilder (80,4), PersistentVector (22,2)). Artifact:
  census-g43.txt, census-check2-g43.txt.
- (c) FALSIFIER RE-RUN (probe-g43-a/b.txt): exit 0 ×2, outputs
  identical except the timing line. Censuses widened in-image:
  ArrayList methods=63 **declared=27 ctors=3** (narrow: 9/0/0 —
  the SIS-1 FAIL). STR-REFL OK; SB-REFL-CTOR OK; REFLECTOR-STR
  OK; PV-REFL OK; AL-DIRECT OK; AL-REFL all steps OK;
  **AL-REFL-ONLY all steps OK — ensureCapacity and trimToSize
  getMethod + invoke OK** (methods with no direct callers
  anywhere: the R1 point); **ZIP-REFL all steps OK,
  getValue=3554254475**. JVM control: the programme is unchanged
  since the g25 control run, which passed all arms on the stock
  JVM.

## What landed (this verdict's commits)

- plugin/spike/OpenReflectionSupplier.java — the Final9
  supplier (md5 7331c99df3e9f166986c63079b69e4b2, byte-identical
  to the g43 acceptance tree's plugin file).
- gen/spike/GenNsTable.java — the emission gate v3
  (analyser-true resolution; kept=5561 dropped=73).
- stubs completions: java/io/TObjectStreamField.java,
  java/io/TInvalidObjectException.java,
  java/nio/file/TProviderMismatchException.java.
- pom.xml — + com.jcraft:jzlib:1.1.3 (a real classlib
  dependency the route's lib set lacked; 30 severe until added).
Banked identical on lane-m/teavm-c10 (724ed24c) and
lane-m/teavm-c1 (ffa5043f), verified=True both.

NOT landed, by measurement: the ReflectionMetadataGenerator
type-parameters NPE fix already exists on both branches (blob
268ade78, fix/ and fork/ identical) in a single-site variant
proven on route2 programmes. The acceptance builds ran Lane
G's three-hunk variant (md5 5d39d25914ab041a0f057b896d6e7012,
staged at sister-impl/lane-g/ReflectionMetadataGenerator.java
in the coordinator workspace). Both fix the convicted defect;
reconciling the two variants is a collation follow-up, not an
overwrite. Skew state for this landing: no fix/ or fork/ file
was touched; the fix↔fork RMG pair remains identical at
268ade78.

## The judgement, in one paragraph

The supplier answers the named set; a candidate method is
emitted only if its transitive bytecode closure links in this
closed world: ASM-extracted references (model programs are
signature stubs for classlib classes), descriptor translation
across the T-name/JDK-name spaces, a phantom test that counts
classpath bytes as authoritative (classloader copies are
JDK-fallback poison), JS-backend variant classes (…JsImpl /
…OverTypedArray / …OverDataView) counted non-existent,
@JSByRef and @UnsupportedOn("webassembly-gc") callees rejected,
virtual calls on java.nio buffer classes rejected (analyser
dispatch retention pulls JS-variant implementations), and
classpath-authoritative reference parsing. Eleven measured
walls stand behind those clauses (builds g1–g44); each clause
names its build in the supplier's comments.

## Provenance

Trees: lane-m/teavm-c10 @ 56a44c29 and lane-m/teavm-c1 @
dff11849 at landing (spike subtrees byte-identical at those
tips); build tree = the branches' multi-bodied/teavm spike
tree + the landed set. J: JDK 21.0.9, Node v24.4.1; hatch
JDK 25.0.5+8 (javac checks). Clojure 1.12.0, TeaVM 0.14.1 +
campaign overlays. HEAP=10g OPT=2, fresh work dir per build.
Logs: ~/sis1-widen/build-g43.log, build-g44.log on J.
