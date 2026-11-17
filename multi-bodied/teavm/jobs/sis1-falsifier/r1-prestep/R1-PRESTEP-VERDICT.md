# R1 PRE-STEP — VERDICT (Lane D, 2026-11-13)

Disposition executed: WIDEN the reflection supplier, census-gated.
Outcome: **the widening is built and measured, and it does not fit —
the acceptance build cannot complete on the fleet's largest scratch
box (J, 15 GB) at any scope rung that keeps the classes the widening
exists for.** Two of the pre-step's three loci are FIXED and landed;
the supplier widening itself is banked here as an artifact, NOT into
the consuming tree, because every build with it dies in dependency
analysis and landing it would break the spike builds.

## What landed (live tree paths, dual-route, read-back verified)

1. LOCUS 1b — the generic wall (a fix, independent of scope):
   `org.teavm.model.GenericTypeParameter` NPEd on null interface
   bounds (`List.of(interfaceBounds)` in extractAllBounds; the
   constructor likewise dereferenced the array unchecked) — the
   defect that forced the supplier to exclude every generic class,
   ArrayList included. Fixed: null normalises to an empty array at
   construction; both accessors guard. Banked as the new c10 fix/
   overlay AND the fork source on c10 + c1 (identical blob).
   Provenance: fork source read firsthand at the pin; stock-jar
   bytecode (javap, teavm-core-0.14.1) shows the same unguarded
   shape; the fix compiles in the step-2 miniature with the
   falsifier build's exact note set.
2. LOCUS 2 — the class-by-name universe: GenNsTable's roots ARE the
   universe, and neither build route rooted the classlib jar.
   Fixed: both build.sh files root it (c10 also gains the stubs
   root, matching c1), and GenNsTable now proposes every root class
   under its own name (org/teavm/classlib/** internals excepted —
   their de-prefixed aliases already register), excluding the
   classlib's JS-backend buffer variants (…JsImpl / …OverTypedArray
   / …OverDataView), whose class literals otherwise link into the
   WasmGC build and produce 26 severe @JSByRef errors (measured;
   a references-jso test was REFUTED as the discriminator — 57
   classlib classes reference jso, core ones link cleanly).
   Proof: NsTable 3,024 → 5,644 names, dropped 0, in a full build
   shape; 5,631 with the JS-variant exclusion. The diag build
   completed dependency analysis with the widened table (5,898
   classes compiled vs the falsifier's 3,914 — the linkage cost).
3. CENSUS GATE instrument: ReflectionMetadataGenerator now prints
   one `REFLECT-CENSUS <class> methods=<m> ctors=<c>` line per class
   that gains metadata plus a REFLECT-CENSUS-TOTAL line — the
   printed, checkable artifact the disposition required. Banked to
   fix/ + fork on c10, fix/ + fork on c1 (c1's fix variant keeps its
   own divergence — no WasmFunctionBodySplitter — preserved).
   Its print path has never executed in a completed build: no
   widened build reached generation. It compiles in the miniature.

## What did not land, and why (the supplier widening)

`OpenReflectionSupplier` rung-3 (banked beside this file) widens the
reflectable scope to everything except $$ synthetics, org.teavm.*
platform internals, compiler fn/anon/lambda classes, and clojure.*
namespace classes (clojure.lang.* stays). Measured ladder (full
table in census-diag.txt, same folder):

- full scope: OOM in dependency analysis at 6g and at 10g.
- rung 2 (3,703 classes / 25,486 methods): GC thrash at 10g —
  old gen pinned at 100%, FGCT 712 s, VM unresponsive to jcmd
  attach; killed at ~28 min.
- rung 3 (2,041 classes / 17,122 methods): thrash at 10g (0%
  recovered per full GC), at 12g OPT=2 (~8%/GC, slowing), at 12g
  OPT=1 (old gen back to 100% by minute 5).

Mechanism: reflective retention is reachability. Every answered
class's methods become analysis roots, and their transitive closure
is the multiplier — the metadata is cheap, the retained CODE graph
is the cost, and it is intrinsic to AOT reflection (reflective
invoke needs the code in the image). The remaining mass is
java.util + clojure.lang + java.nio + java.lang (~12,000 of 17,122
methods) — the serving surface itself; the excludable periphery is
~2%. There is no rung between "keeps the acceptance classes" and
"fits in 12 GB" on this programme.

Consequences:
- The falsifier probe re-run (the chartered acceptance) CANNOT be
  executed: no widened image exists. The probe itself is extended
  and banked beside this file (AL-REFL-ONLY arm:
  ArrayList.ensureCapacity/trimToSize, caller-free programme-wide
  by constant-pool census) for the day a build completes.
- A production body programme is LARGER than the probe programme;
  the wall is worse there, not better.
- Unblocking is a resource/scope decision above this lane: a build
  venue with ~32 GB heap headroom, or a narrowed-by-design scope
  (e.g. metadata for a named package set), or per-method retention
  pricing. The census data to price any of those is in
  census-diag.txt.

Provenance: trees lane-m/teavm-c10 @ cfd03ac94514 and
lane-m/teavm-c1 @ 42bb7c0efe9e at banking (all replaced files
diffed against these tips — diffs are exactly the edits above);
tools: J JDK 21.0.9 (builds), hatch JDK 25.0.5+8, Node v24.4.1 (J),
Clojure 1.12.0, TeaVM stock 0.14.1 (c10 route) + campaign overlays;
fresh staging throughout (work2–work5 on J, pre-seeded lib,
no Maven step). Falsifier baseline: image 20,180,003 B,
sha256 be8b007e…, severe 0, NsTable 3,024.
