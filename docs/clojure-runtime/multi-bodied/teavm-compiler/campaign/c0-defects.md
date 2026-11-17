# C0-defects lane report — deliverables 5 (Reflector clinit) + 6 (println garble)

Lane: `lane-m/teavm-c0-defects` · Base: `lane-m/cohost-on-eve-0931` @
d510e96d6728232c2e7a2c5ee9aad2a115e7c5ff · Worktree: `~/workspace/teavm-wt/c0-defects`
Work dir: `~/workspace/teavm-work/defects/`

Status: **COMPLETE — G0.3 PASS, G0.4 PASS** (receipts in "Gate receipts"
below, including the post-reconciliation re-verification of G0.3 through the
merged tree's `build.sh`). Gate numbers PROVISIONAL until C0-instrument's
G0.1 passes on the merged tree (common.md caveat); G0.3/G0.4 are byte/value
equality and stand on their own.

## Change list (before any long build)

1. Reproduce both defects at the pin with two small programs plus the real `hp`
   bench row (from research/05 Appendix A, verbatim):
   - `pln`: 10,000 `(println (str "line-" i))` through `*out*`.
   - `refl`: the `hp reflective-call` shape — unhinted `(.length s)` reduced over
     100,000 strings — printing the summed value and
     `(System/getProperty "java.version")`.
   - `hp` itself, run one row: `node run-gc.js classes.wasm 1 reflective-call`.
   JVM runs of the same AOT classes are the reference output.
2. Fix 6 (println): patch the producer in the existing shadow
   `multi-bodied/teavm/fix/org/teavm/classlib/impl/console/JsConsolePrintStream.java`.
3. Fix 5 (Reflector): new shadow
   `multi-bodied/teavm/fix/org/teavm/classlib/java/lang/TSystem.java` (TeaVM
   0.14.1's own file + marked change) supplying the missing standard version
   properties in `initPropertiesIfNeeded`.
4. Rebuild, re-run all three programs on Node and the JVM, byte/value-compare.

## Re-derivation notes (source level, before the fresh-staging repro)

Tool versions on the actual PATH for this lane: JDK 21.0.13
(`~/workspace/tools/jdk-21/bin/java -version`), Node v24.22.1, TeaVM 0.14.1 /
Clojure 1.12.0 jars (fetched by curl from Maven Central; this box has no `mvn`
on PATH and Maven Central is curl-only per TOOLS.md — `build.sh`'s lib step is
pre-seeded and marked `.done`, the rest of `build.sh` runs unmodified).

### println (deliverable 6)

- The existing shadow's only delta vs upstream 0.14.1 (sources jar, diffed) is
  the `flush()` fix: upstream clears `flushAction` and then calls
  `flushAction.run()` (NPE); the shadow saves it first. The shadow is NOT the
  garble's cause.
- Upstream `JsConsolePrintStream.ByteEncoder.write(byte[], off, len)` never
  advances `off`: every 32-byte window re-reads from the original offset while
  `len` counts down, so any byte-array write longer than the 32-byte buffer
  repeats its head and drops its tail. That is the Stage-1 symptom ("partial
  lines repeated") and it sits on the `*out*` → `OutputStreamWriter`
  (StreamEncoder writes byte arrays) → `System.out` (a `JsConsolePrintStream`)
  path. `System.out.println(String)` is clean because `print(String)` bypasses
  `ByteEncoder` entirely. Fresh-staging repro below confirms/discards.

### Reflector (deliverable 5)

- Clojure 1.12.0 `clojure/lang/Reflector.java` (sources jar):
  `isJava8()` is `System.getProperty("java.vm.specification.version").equals("1.8")`,
  called from `<clinit>`. A null property = NPE on `.equals`, exactly the 05
  crash shape.
- TeaVM 0.14.1 `TSystem.initPropertiesIfNeeded` DOES set `java.version` = "21"
  and `java.vm.version` = "21", but sets neither `java.vm.specification.version`
  nor `java.specification.version`. So the plan's shorthand ("java.version
  returns a value") is imprecise: the crashing property is
  `java.vm.specification.version`. The honest value for both specification
  properties is "21" — the same feature version the classlib itself already
  reports for `java.version`/`java.vm.version` (its Java 21 target), which is
  also what a real JDK 21 returns for both keys. No invented string.

## Reproduction receipts (fresh staging, at the pin, before any fix)

Environment for all runs: tree `lane-m/teavm-c0-defects` = base d510e96d
(unfixed); JDK 21.0.13 (Temurin, `~/workspace/tools/jdk-21`); Node v24.22.1;
TeaVM 0.14.1 / Clojure 1.12.0; builds via `multi-bodied/teavm/build.sh` steps
with the TeaVM step at OPT=1 (SIMPLE), `-Xmx1400m`, SerialGC — see "Box
contention" below. Load average during builds 20–33 (fleet-shared box);
numbers here are byte/value equality, not timings.

### G0.3 println — REPRODUCED, with a discriminator

- Short lines do NOT reproduce: `pln` (10,000 × `(println (str "line-" i))`,
  ≤11 bytes/line) — Node output **byte-identical** to the JVM's: 10,001 lines,
  98,899 bytes, md5 `b3913567b11a8faf8a275335624932b0` both sides. A single
  `write(byte[],off,len)` call of ≤32 bytes cannot trigger the bug.
- Long lines DO: `pln2` (10,000 × `(println (str "line-" i " " (repeat 110 "x")
  "-" i))`, 124–126 bytes/line). JVM: 10,001 lines, 1,257,790 bytes. Node:
  **1,257,790 bytes but effectively one line** — each line's first 32 bytes
  (`line-0 ` + 25 `x`) repeat for the whole line; the tail and the newline
  (past byte 32 of the write) never appear. Same byte count, 32-byte period:
  the exact fingerprint of `ByteEncoder.write(byte[],off,len)` re-reading from
  an un-advanced `off` while `len` counts down. Root cause confirmed at the
  producer, in the existing shadow file (upstream 0.14.1 code; the Stage-1
  `flush()` shadow change is unrelated and correct).

### G0.4 reflection — REPRODUCED at the pin

`refl` (the hp reflective-call shape) on Node at the unfixed pin: exit 1,
`RuntimeError: dereferencing a null pointer` at
`String.equals ← Reflector.isJava8 ← Reflector.<clinit>` — the deliverable-5
crash verbatim. JVM reference: `REFL VALUE 888890`, `JAVA.VERSION 21.0.13`.
The real `hp` row at the pin died in the same `<clinit>` before printing any
row. Fixing it took four layers, each re-derived at the pin before fixing
(Layers 1–2 in "Fixes applied"/"Second layer" below, Layer 3 in the supplier
recipe below, Layer 4 in its own section after).

## Fixes applied

1. **println (deliverable 6)** — `multi-bodied/teavm/fix/org/teavm/classlib/impl/console/JsConsolePrintStream.java`:
   `off += count;` added in `ByteEncoder.write(byte[],off,len)` (marked
   comment). One line at the producer.
2. **Reflector (deliverable 5)** — new shadow
   `multi-bodied/teavm/fix/org/teavm/classlib/java/lang/TSystem.java`
   (0.14.1's own file + marked change): `initPropertiesIfNeeded` now also sets
   `java.specification.version` and `java.vm.specification.version` to "21" —
   the feature version the classlib already reports for `java.version` /
   `java.vm.version`; a JDK 21 returns "21" for both keys. Both fixed files
   compile clean against the 0.14.1 jars (`javac` receipt in lane log).

## Box contention (environment, not defects)

- The box is fleet-shared: load1 20–33, available RAM 1.0–3.2 GB fluctuating.
  Three TeaVM-step JVMs were OOM-**killed** (exit 137, no error output) at
  `-Xmx3g`/`-Xmx2g`/default `10g` (the sibling C0-classlib lane's base build
  died the same way). The step completes reliably at `-Xmx1400m` + SerialGC
  behind a memory gate (start when ≥1,650 MB available): pln BUILD-MS 320,906
  (≈7 s of work at Stage-1's quiet-box rate), 3,429 classes, severe 0.
- `bank.py` returned HTTP 502 (Bad Gateway) on every attempt from 13:24 ET
  onward (8 attempts). Coordinator correction (16:15 ET): bank.py's full-tree
  posts are the failure (POST /git/trees 502, measured by C0-installs) and its
  whole-tree diff would wrongly delete tracked `*.wasm` fixtures — **bank.py
  is retired for this campaign; this lane banks with `bank_files.py`**
  (explicit file list) from the correction on.
- Load discipline (operator, 14:15 ET, acknowledged): heavy starts only at
  load1 ≤ 8, one heavy leg per lane, ≤2 campaign-wide, claimed in
  `~/workspace/teavm-coord/heavy-legs.txt` (START/END lines). This lane's
  probe2 supplier build was in flight from a 16:04 ET gate fire when the
  claim system arrived; it is claimed retroactively in the file and finishes
  per the in-flight rule. Venue routing change (15:10 ET) noted: any J need
  will be named here for the coordinator, not filed by this lane — none is
  currently needed.
- No `mvn` exists on this box's PATH in this lane's view; `build.sh`'s lib
  step was pre-seeded by a curl-based POM resolver (67 jars, the documented
  curl route) and marked `.done`; all other `build.sh` steps ran unmodified.

## Second layer found by the after-fix run (deliverable 5 is a chain of two)

With the TSystem property fix in, `refl` on Node gets **past** `isJava8` and
dies one statement later in the same `<clinit>`:
`java.lang.invoke.MethodType::methodType` →
`UnsupportedOperationException: MethodType`, sneaky-thrown by Reflector.
TeaVM's own `java.lang.invoke` classlib classes are empty shells; the spike's
stubs supply the signatures Reflector links against with throwing bodies.
Fix round 2, at the same producer layer (the three invoke stubs in
`multi-bodied/teavm/stubs/org/teavm/classlib/java/lang/invoke/`):

- `TMethodType` — a real value object: factories store return/parameter types;
  accessors, `equals`/`hashCode`, and a correct `toMethodDescriptorString`.
- `TMethodHandles.Lookup.findVirtual` — resolves the target via
  `Class.getMethod(name, type.parameterArray())` and returns a working handle.
  `AccessibleObject.canAccess` has no entry in TeaVM's reflection metadata
  (the method does not exist in its classlib), so that one target is
  synthesised as a canAccess handle rather than failing resolution.
- `TMethodHandle.invoke(Method, Object)` — for a canAccess handle, implements
  `Method.canAccess(target)` on this platform's own accessibility model
  (`TAccessibleObject.isAccessible()` is unconditionally true and
  `TMethod.invoke` performs no access check: any member Reflector can resolve
  here is one it may call; the instance-of guard follows the JDK contract).
  For a resolved handle it invokes the resolved method on the receiver,
  unwrapping `InvocationTargetException` via a local sneaky-throw.

All three compile with plain `javac` against the 0.14.1 jars (the
`(Object)`-cast in `findVirtual` is how a stub returns its own TMethodHandle
where callers are typed against `java.lang.invoke.MethodHandle` — distinct to
javac, the same class after TeaVM's T-prefix mapping).

## Gate receipts

- **G0.3 println — PASS (after fix round 1).** Node, `out-pln2-fixed`:
  10,001 lines, 1,257,790 bytes, `cmp` clean and md5
  `87560c8508aabfee4c75be8ae4392e27` on both the JVM and Node outputs
  (before fix: same byte count, one effective line, 32-byte head repeated).
  Receipt commands in the lane work log; tree = base + the one-line
  `JsConsolePrintStream` change, OPT=1 build, BUILD-MS 390,124, severe 0.
- **G0.4 reflection — PASS (all four layers fixed; receipts at the end of
  this section).** Layer summary with provenance (tree = this branch,
  JDK 21.0.13 / Node v24.22.1 / TeaVM 0.14.1 / Clojure 1.12.0 on the actual
  PATH for every measurement):
  - **Layer 1 (property NPE):** TSystem shadow sets
    `java.specification.version` / `java.vm.specification.version` = "21"
    (see "Fixes applied" #2). Conformance's TD-4 is this exact defect —
    see "Reconciliation" below.
  - **Layer 2 (invoke stubs):** real `TMethodType`, `Lookup.findVirtual`,
    `TMethodHandle.invoke` (see "Second layer" above). Conformance's TD-5.
  - **Layer 3 (empty reflection metadata):** no `ReflectionSupplier` is
    registered anywhere on the pipeline classpath (all 70 jars scanned), so
    TeaVM generated NO reflection metadata for any class (`String.getMethods()`
    = 0 vs JVM 93). Fixed at the producer by a build-plugin supplier:
    `multi-bodied/teavm/plugin/spike/OpenReflectionSupplier.java` +
    `plugin/META-INF/services/org.teavm.classlib.ReflectionSupplier`.
    **Supplier recipe, as measured rung by rung (probe programme, 2,200 MB
    heap):** scope = `java.lang.*` + a curated list of `clojure.lang` data
    classes (PersistentVector & kin, Keyword, Symbol, Var, Atom, Ref,
    Numbers, …; function classes `clojure.core$*`/user `ns$*` stay out —
    direct-linked in this pipeline). Returns declared methods minus:
    (a) model-native methods, (b) methods whose bodies directly call the
    runtime-native layer (`org.teavm.*` callees / `*LowLevel` names —
    `Object.clone`, `System.arraycopy/gc`, `Runtime.totalMemory` were the
    measured poisons: 38 severe `@Import` errors without this filter, 0
    with), (c) generic-signature accessors (`getTypeParameters`/`getGeneric*`
    — linking `TExecutable.getTypeParameters` flips the generator's
    needTypeVars on), (d) backend-substituted methods
    (`@DelegateTo`/`@Import`/`@GeneratedBy` — wrapping
    `System.currentTimeMillis` dragged the C-backend import
    `teavm_currentTimeMillis` into a WasmGC module), (e) classes declaring
    generic type parameters (upstream generator NPE:
    `GenericTypeParameter.extractAllBounds()` runs `List.of(interfaceBounds)`
    with `interfaceBounds == null`; 6 identical NPEs from `java.lang.*`
    scope alone), (f) synthetic `$$` classes (invalid wasm: broken generated
    getter for `Retention$$_impl`). **Field metadata is disabled**: the
    generated field getter for `ClassLoader.resources` (a platform-backed
    `ResourceContainer`) is type-wrong (`expected (ref null 4), got
    externref`) and invalidates the module — an upstream backend defect,
    named here with its repro; method metadata is the interop surface
    Reflector resolves first. The unbounded supplier (every queried class)
    does NOT survive the build — under class-hierarchy analysis the
    class-value flow reaches effectively the whole programme (~3,400
    classes) and the analyser died with `OutOfMemoryError: GC overhead
    limit exceeded` at 2,200 MB after ~7 CPU-minutes; wholesale
    `java.lang.*` + `clojure.lang.*` OOM-killed at ~10 CPU-min. Final
    recipe build (probe programme): BUILD-MS 110,083, 3,463 classes,
    severe 0, wasm 14,670,449 bytes; `String.getMethods()` on the body =
    **83** (JVM 93; the delta is exactly the excluded generic-accessor /
    model-native / backend-substituted methods above), has-`length` true,
    `getDeclaredMethods` and `Object.getMethods()` populated.
  - **Layer 4 (two stacked bugs in the invoke path itself), found by staged
    probes (direct hinted invoke works → Reflector path trapped):**
    (4a) `AccessibleObject.canAccess` semantics: my Layer-2 canAccess
    branch first returned `Method.isAccessible()` (the override flag,
    default false) — the JDK contract is true for a public member of a
    public class regardless of the flag; fixed in
    `stubs/.../invoke/TMethodHandle.java` (instance check, then
    `isAccessible() || (public member && public declaring class)`).
    (4b) **Null varargs:** Clojure 1.12 `Reflector.boxArgs` **returns null
    for zero-parameter methods** (Reflector.java:630-631), so every
    no-arg reflective call is `m.invoke(target, null)`. The JDK treats a
    null args array as empty; upstream TeaVM 0.14.1 `TMethod.invoke`
    (line 76) and `TConstructor.newInstance` (line 60) dereference
    `args.length` unconditionally → hard host trap
    `RuntimeError: dereferencing a null pointer` inside `Method::invoke`
    (uncatchable by `catch Throwable`). Fixed by new shadows
    `fix/org/teavm/classlib/java/lang/reflect/TMethod.java` and
    `TConstructor.java` (upstream files + one marked line each:
    `if (args == null) args = new Object[0];`).
  - **Final receipts (2026-11-10 evening ET; builds OPT=1, TEAVM_HEAP=2200m,
    gated starts load1 ≤ 8):**
    - Staged probe (pure Reflector call): `U3 reflector-noarg: 5`,
      `PROBE4 DONE`, exit 0 (pre-fix: host trap in `Method::invoke`).
    - `refl` (the gate shape, 100k unhinted `(.length s)`): Node exit 0,
      **`REFL VALUE 888890`** (= JVM reference exactly), `JAVA.VERSION 21`,
      `REFL DONE`; build severe 0, wasm 14,662,713 bytes.
    - **`hp` gate row:** `node out-hp-final/run-gc.js out-hp-final/classes.wasm
      1 reflective-call` → exit 0, **`HP reflective-call best 4380.27
      med 4380.27 ms`**, `HP DONE`; build BUILD-MS 63,146, 3,582 classes,
      severe 0, wasm 15,080,738 bytes. (Timing is a completion receipt,
      PROVISIONAL per the G0.1 caveat; the gate is row completion + the
      value equality carried by `refl`'s identical workload.)
  - **Named limitations (measured, C1 material, not gate blockers):**
    (i) field reflection is metadata-empty (see Layer 3 — upstream field
    getter defect); Reflector's field fallback therefore still fails where
    a programme needs reflective *field* access. (ii) Reflective
    construction of classes reached only by name (conformance's TD-6,
    `#=` AOT constants) is the same metadata family but a constructor/
    name-flow shape this supplier does not cover. (iii) Reflective
    invocation **on** `java.lang.reflect.*` objects (e.g. unhinted
    `(.getName m)` on a `Method`): the methods enumerate but the backend
    does not link their callers (analyser flow gap) → host trap; measured
    on the probe programme after all four layers (direct calls and
    reflective calls on application classes work). (iv) Generic classes
    and generic-signature accessors are excluded from metadata (upstream
    generator NPE, Layer 3e).

## Reconciliation with c0-conformance (coordinator note, 2026-11-10 ~19:00 ET)

Read: `c0-conformance.md` on `lane-m/cohost-on-eve-0931` @ 6219831f (fetched
via the GitHub API; `fetch_file.py` needs a SHA, branch names 404 — resolved
via `/git/ref/heads/...`).

- **TD-5 / println:** the conformance report states the fix as a
  **transplant of this lane's** `JsConsolePrintStream` change (deliverable 6)
  — the merged file is **byte-identical** to this branch's (diff clean,
  2026-11-10 19:0x ET). Same defect, same one-line fix (`off += count;`);
  G0.3 closes on this lane's own runs (md5 `87560c85…` receipt above + the
  post-reconciliation re-verification below).
- **TD-4 / Reflector:** conformance's TD-4 is **this lane's deliverable 5,
  verbatim** (their words: "this is C0 deliverable 5 verbatim"), fixed by
  transplant of this lane's `TSystem` ("copied verbatim… Credit: c0-defects
  lane"). Verified by content: merged `TSystem.java`, `TMethodType.java`,
  `TMethodHandles.java` are byte-identical to this branch's. **One
  divergence:** the merged `TMethodHandle.java` is this lane's
  *pre-canAccess-fix* version (transplanted before Layer 4a was measured);
  this branch's corrected version supersedes it and should win the merge.
  Discriminator for "same vs distinct": the crash trace is identical
  (`String.equals ← Reflector.isJava8 ← Reflector.<clinit>`, null
  specification-version property) — same defect, not a distinct one.
- **Imports taken from the merged tree into this branch** (per the
  coordinator's direction): `build.sh` and
  `stubs/META-INF/teavm.properties` (TD-7 javax mapping), plus the TD-7 stub
  files they operate on (`stubs/org/xml/sax/**` ×8,
  `stubs/org/teavm/classlib/javax/**` ×6) — fetched at 6219831f, byte-equal
  to the merged tree by construction (same blobs). This branch's G0.3
  re-verification below ran through the imported `build.sh`.
- **Branch existence:** this branch has existed since bank `1c2a8897`
  (2026-11-10 16:20 ET); banks `1c2a8897`, `458d5ef1`, `4d4c8ab3`,
  `18465516` all returned `verified=True`, and the ref was re-resolved
  firsthand today (`/git/ref/heads/lane-m/teavm-c0-defects` →
  `184655168cde…` before this final bank).

## Upstream TeaVM 0.14.1 defects named by this lane (each with a repro above)

1. `JsConsolePrintStream.ByteEncoder.write` never advances `off` (G0.3;
   fixed in shadow).
2. `TSystem` omits both specification-version properties → any
   `getProperty(...).equals(...)` consumer NPEs (G0.4 L1; fixed in shadow).
3. No `ReflectionSupplier` registered on the pipeline classpath → empty
   reflection metadata body-wide (G0.4 L3; fixed via plugin supplier).
4. `ReflectionMetadataGenerator` NPE in
   `GenericTypeParameter.extractAllBounds()` for parameters without
   interface bounds (`List.of(null)`), fired programme-wide once
   type-variable generation flips on (worked around; not fixed upstream).
5. Generated field getters type-wrong for platform-backed field types
   (`ClassLoader.resources`, externref) — invalid module (fields disabled).
6. Synthetic `$$_impl` classes yield invalid wasm when made reflectable.
7. `TMethod.invoke` / `TConstructor.newInstance` deref a null varargs array
   the JDK accepts (G0.4 L4b; fixed in shadows).

## Section-10 flag (§10 of the brief)

None. No new VM structure: the supplier is build-time plugin metadata, the
rest is classlib shadows/stubs following the existing pattern. No J venue
need.

## Post-reconciliation G0.3 re-verification

Fresh full-pipeline build of `pln2` through the imported merged `build.sh`
on this branch's final tree (2026-11-10 ~19:2x ET; BUILD-MS 52,630, 3,457
classes, severe 0): Node exit 0, output 10,001 lines / 1,257,790 bytes,
`cmp` clean against the JVM output, md5
`87560c8508aabfee4c75be8ae4392e27` on both sides — identical to this lane's
original G0.3 receipt. **G0.3 PASS stands on this lane's own runs, before
and after reconciliation.**

## Load discipline note

A standing rule landed in `AGENTS.md` mid-lane (Nov 10, operator: local-box
load discipline): heavy local starts only at load1 ≤ 8, one heavy leg per
lane. From its arrival, this lane's remaining heavy starts (refl round-2
build, hp build) are load-gated in `chain3.sh`; in-flight legs were allowed
to finish.
