# SIS-1 FALSIFIER — VERDICT (PROOF LANE C, sister-seat Phase 3)

**VERDICT: FAIL — arbitrary reflection does not hold. Reflection in a
fork-built image is scope-bounded by a build-time policy. PARTIAL by
scope: full reflection works inside the registered scope; outside it,
member metadata is empty and the first reflective lookup dies.**

Phase 3's SIS-1 may NOT be built on the assumption of arbitrary
members. Risk R1 (IMPL-PLAN Phase 3) FIRES. The registered-member
route (below) is the fallback; how far "arbitrary java libraries"
narrows is John's call, per the plan.

## The measurement (fresh staging, this turn)

One probe program (`sis1probe.clj`, banked beside this file): a
direct-linking AOT Clojure program built by the seat's own pipeline
into a WasmGC image (20,180,003 B, sha256
be8b007e4dd6dd3cedf9f7e4bb232aa97cdeaf685da1f54434396d70506a5036),
run under Node v24.22.1 `--experimental-wasm-exnref`. The same AOT
classes run on a stock JVM as the control (ALL arms pass there;
`probe-jvm-output.txt`). Full image output: `probe-wasm-output.txt`
(two runs, identical).

| Arm | JVM | Image | Reading |
|---|---|---|---|
| CENSUS String | methods=93 decl=151 ctors=15 | methods=83 decl=95 ctors=14 | in scope: metadata present |
| CENSUS StringBuilder | 100 / 93 / 4 | 94 / 84 / 4 | in scope |
| CENSUS **ArrayList** | 51 / 65 / 3 | **methods=9 decl=0 ctors=0** | **out of scope: only inherited Object methods; own metadata EMPTY** |
| CENSUS PersistentVector | 116 / 39 / 0 | 41 / 39 / 0 | in scope (declared count exact) |
| STR-REFL (String.substring reflective) | OK world | OK world | invoke machinery works |
| SB-REFL-CTOR (reflective ctor + invoke) | OK abc | OK abc | constructors work in scope |
| REFLECTOR-STR (Reflector shape) | OK world | OK world | Clojure-idiomatic path works in scope |
| PV-REFL (PV.count reflective) | OK 3 | OK 3 | clojure.lang data scope works |
| AL-DIRECT (hinted direct ArrayList add/size) | OK 2 | OK 2 | **retention proven: class + method bodies are IN the image and execute** |
| AL-REFL (ArrayList by name, reflective) | OK size=1 | **forName OK → getConstructor FAIL NoSuchMethodException** | **THE FALSIFIER SHOT: dies at the first metadata query** |
| ZIP-REFL (CRC32 by name, reflective) | OK 3554254475 | **forName FAIL ClassNotFoundException** | never-referenced class is not even name-resolvable |

## Failure locus (named, source + measurement agree)

1. **Member metadata scope — THE locus.** `plugin/spike/
   OpenReflectionSupplier.java` (the campaign's C0 fix): reflection
   metadata (methods AND constructors) is generated only for classes
   passing `reflectable()` = `java.lang.*` (minus generic classes,
   minus platform-hook methods) plus a hardcoded ~31-class
   `clojure.lang` data set (CLJ_DATA), and only for classes whose
   Class object flows into a reflection query during dependency
   analysis. Everywhere else `getAccessibleMethods` returns empty.
   Field metadata is disabled wholesale in the same file (backend
   getter defect, named there) — reflective FIELD access on arbitrary
   classes is blocked on an upstream fix regardless of registration.
2. **Class-by-name scope — the second locus, for the fully arbitrary
   case.** `Class.forName` is answered by the generated
   `spike.NsTable` (own-namespace classes + `clojure.lang` + string
   literals seen before forName calls in scanned classes +
   de-prefixed classlib names from the scanned roots) plus the
   plugin's hardcoded `spike.ForName.jdk()` switch. In this build the
   classlib jar is not a scanned root, so a classlib class
   (TCRC32.class verified present in teavm-classlib-0.14.1.jar) is
   name-resolvable only if scanned code names it — ArrayList yes,
   CRC32 no.
3. **NOT the locus:** retention (AL-DIRECT executes ArrayList's own
   methods in the same image) and the invoke machinery itself
   (STR/SB/PV arms pass end-to-end, constructors included).

## Fallback price — the registered-member route

The boundary is a policy in one plugin file, not a runtime wall.
What a registered route costs, itemized:

1. **Registry input** — a build-time class list naming each class the
   sister must serve reflectively. The pattern already exists:
   `battery-aot/registry.edn` enumerates the body's classes.
2. **Supplier change (S, one file)** — `OpenReflectionSupplier` takes
   its scope from that registry instead of (in addition to) the
   hardcoded set. Generic classes stay excluded (upstream
   ReflectionMetadataGenerator NPE) — a registered generic class
   needs the upstream fix or stays unserved; named here, not solved.
3. **Name-table check (S)** — each registered class must be verified
   present in the NsTable output (forName arm of this probe), and
   retained (a registered class with no code reference needs a root;
   the table literal is that root when the class is in a scanned
   root — lib jars must be GenNsTable roots, as the c1 fork-route
   build.sh already does for stubs).
4. **Per-class build proof (the acceptance shape is THIS probe's
   CENSUS arm)** — declared>0 and expected ctors per registered
   class, because breadth is priced in analyser memory: the
   supplier's own C0 measurement records whole-programme scope
   OOM-killing the dependency analyser at a 2.2 GB heap; the
   measured middle (current scope) is deliberate. This probe's
   build (HEAP=4g, 17,780 reachable classes) completed; registration
   increments are the safe shape, wholesale widening is not.
5. **One open sub-question, priced per class family (minutes each):**
   does a member with NO direct caller anywhere get retained when
   its class enters the supplier scope? The listener links
   supplier-listed members for classes flowing into reflection
   queries, and every in-scope arm here passed — but each also had
   direct callers elsewhere in the programme. The fork-core
   pipeline's printSnapshot lesson (a preserve did not carry a
   reflectively-only-called method) is a DIFFERENT pipeline and is
   not evidence here; the fallback's first registration must carry
   one reflection-only member as its own probe arm.

What Phase 3 keeps as planned: SIS-1 over targets inside the current
scope (java.lang.* + the CLJ_DATA set) works today, constructors
included, through both the hinted-API and Reflector shapes. SIS-2's
handle registry is unaffected (it holds live objects; it does not
reflect).

## Provenance

Tree: build tree = the c10 spike tree as staged at
`~/workspace/teavm-coord/hostint-t26/tree` (t26's hatch builds),
driven by its `build.sh` (stock TeaVM 0.14.1 + fix/stubs/plugin,
lib pre-seeded from t26's Maven-fetched work dir — no network).
Reflection-decisive files verified BYTE-IDENTICAL against
lane-m/teavm-c1 @ 3e4dcc3a2bb448615649eff05fbaa6c11613d705 (current
tip, fetched via gh-api this turn): plugin/spike/
OpenReflectionSupplier.java, plugin/spike/ForName.java,
gen/spike/GenNsTable.java, fix/org/teavm/reflection/
ReflectionDependencyListener.java. Deltas vs c1 tip, named: c1's
build.sh now routes through the fork jars (its plugin/fix copies are
the absorbed/vestigial set; StubPlugin differs by the t24 resource
fixes, c10 ahead; driver Build.java differs by the M23 async-root
counter). The one compiler delta that touches reflection: the fork's
ReflectionMetadataGenerator carries the t23 body-splitter call — a
size fix inside generation; the reflectable SET is decided by the
supplier + listener above, identical in both routes. A fork-route
confirmation run remains available as a follow-up if the coordinator
wants the second pin measured.
Tools on the actual PATH: OpenJDK 25.0.5+8 (javac + JVM control),
Node v24.22.1, Clojure 1.12.0. Fresh staging:
`~/workspace/teavm-coord/sister-impl/sis1/` (new tree this turn; no
reused image decided any verdict — JVM control + two identical wasm
runs).
Branch tips at measurement: lane-m/teavm-c1 3e4dcc3a2b,
lane-m/teavm-c10 6133950ab3 (unchanged since S3's verification).

NEXT: coordinator dispositions R1 with John (registered-scope SIS-1
vs widened supplier); on a registered-route go, the fallback's step 2
+ 4 land as a Phase-3 pre-step, with this probe's census arm as its
acceptance harness.
