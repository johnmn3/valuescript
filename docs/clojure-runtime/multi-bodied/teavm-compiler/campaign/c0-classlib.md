# C0-classlib — lane report (TeaVM compiler campaign, Wave 1)

Status: COMPLETE (lane return). All gate numbers PROVISIONAL until
C0-instrument's G0.1 passes on the merged tree.

## Gate verdicts (all PROVISIONAL per G0.1 caveat)

Protocol for every number below: build.sh OPT=2, fast analysis, names
kept, HEAP=2200m; node v24.22.1 --cpu-prof --cpu-prof-interval 100,
one workload per process; aggregation by the predecessor's agg.py
(ALL samples incl. module load — NOT 07's bench-windowed agg, so
shares compare only within this lane's runs); JDK Temurin 21.0.13;
box load 3–44 across runs (never the <5 quiet bar — every wall time
below is contention-confounded and is reported as indicative only;
shares are the evidence). Trees: baseline = Stage-1 fix set only,
classes.wasm 11,838,803 B; final = baseline + all shadows below,
11,836,842 B. Full tables: ~/workspace/teavm-work/classlib/
profiles-baseline.txt and profiles-final.txt on this box.

- **G0.5 classlib — PASS on CHM+WeakRef, NOT MET on Long frame share,
  NOT MET on sort.** (i) CHM getEntry + JS WeakRef: baseline
  hash-map-assoc (49,075 samples) deref 11.89% + createWeakRef 1.02%
  + wasm-to-js 1.76% (getEntry itself has no frame at this pin — V8
  inlines it into Keyword::intern, 14.93%); final (45,360 samples):
  deref, createWeakRef, wasm-to-js and getEntry ALL ABSENT (<0.3%
  each, i.e. <1% combined as the gate requires). (ii) Long.valueOf:
  fib frame share 11.55% baseline → 22.16% final — NOT <1%. The
  workload's valueOf traffic is mostly out-of-cache (fib results to
  75025); in-cache calls no longer allocate, proven by GC share
  4.17% → 0.81% and by construction (JVM-exact −128..127 cache).
  The frame share rose because cost moved out of GC into the frame
  (baseline's trivial constructor inlined into callers; the cached
  path's array load attributes to valueOf). Median fib wall
  225.4 → 77.6 ms (loads ~17 vs ~7 — indicative only).
  (iii) Arrays.sort: frame 55.60% baseline → 57.63% final;
  Numbers::compare complex 17.01% → 16.99%+1.65% lt@caller —
  the "boxed compare" is NOT gone. O17c's arraycopy tails landed
  (semantics-identical) but tails were not the cost; the
  compare-driven merge loop is. Removing it needs the comparator
  fast path (Clojure-side) or backend array-move fusion — named
  remainder for C1, not a classlib patch.
  Scoreboard grading: hash-map-assoc wall med 3,309.8 → 1,924.1 ms
  across the two profile runs (indicative, contention-confounded;
  vs the ≥2.68× contribution the plan prices for this row — NOT
  claimed at this evidence quality).
- **G0.6 type tests — NOT PASSED.** No patch landed (scoped design
  in the O6 decision entry below). Final: Counted@isSupertypes
  4.42% lazy-filter / 3.02% call-restfn (baseline 2.98% / 2.70%,
  both startup-diluted); teavm@classObject 3.29% fib final
  (baseline 3.16%). Frames remain in self time, as the gate forbids.
- **G0.7 arrays — PARTIAL / premise corrected.** vector-conj:
  Array::clone has NO frame (<0.63%) in both baseline and final —
  PASS, and it was already passing at baseline. hash-map-assoc:
  clone frame unstable across runs (1.84% baseline; 5.53–6.17%
  patched runs) — NOT reliably <1%. Source-level correction
  (provenance below): at the jar lineage, array clone already
  lowers to array.new_default + array.copy; the residual frame is
  the indirect cloneFunction call + struct allocation, which no
  classlib patch in this lane's scope removes. Banked as a
  correction: O7's "clone = element loop" premise is dead at this
  pin; the remainder is backend dispatch/EA work for C1.

## Correctness receipts

Final module, `node run-gc.js classes.wasm 1` (all workloads, one
rep): reduce-map-range 500000500000; vector-conj 1000000;
hash-map-assoc 100000; fib 75025; str-join 588889; sort 0;
lazy-filter 500000; atom-swap 100000; call-restfn 300000 —
all arithmetically correct (16:34 ET, load ~3). Keyword interning
through the plain-field WeakReference + spread CHM is exercised by
hash-map-assoc's 100k distinct keywords; sort stability/TimSort
correctness is preserved by construction (O17c changes only bulk
copies; the merge algorithm and comparator order are untouched;
Long cache bounds are JVM-exact −128..127).

## What landed (banked on lane-m/teavm-c0-classlib)

1. O17a `fix/org/teavm/classlib/java/lang/TLong.java` — valueOf cache.
2. O17b-CHM `fix/org/teavm/classlib/java/util/concurrent/
   TConcurrentHashMap.java` — spread + mask index + single-pass
   getEntry/getEntryByKeyAndValue.
3. O17b-WeakRef trio (0.14.0-tag lineage, jar-verified):
   `fix/org/teavm/backend/wasm/generate/classes/
   WasmGCClassGenerator.java` (WeakRef extern-field special case
   disabled; + relocated-hppc heapFieldOffsets build fix),
   `fix/org/teavm/backend/wasm/transformation/
   BaseClassesTransformation.java` (native rewrite emptied),
   `fix/org/teavm/backend/wasm/generators/
   WasmGCCustomGenerators.java` (fillWeakReference removed).
   Semantics delta: WeakReference is now a strong plain field —
   referents are never GC-cleared and ReferenceQueue never fires.
   That is the trade the gate's <1% demands; flag for C1, where a
   true wasm-GC weak field or an Eve-backed intern table
   (plan §3.14) should replace it.
4. O17c `fix/org/teavm/classlib/java/util/TArrays.java` —
   arraycopy tails/copy-back in Object[] sort (no measured gain;
   kept: semantics-identical, converts loops to array.copy).
5. `fix/org/teavm/interop/Intrinsified.java` — annotation source
   carried verbatim (absent from all published 0.14.1 jars).

Effort data points (sizing): O17a ~15 min source + shared build
cycles; O17b-CHM ~20 min; O17b-WeakRef ~2.5 h elapsed incl. the
source-lineage detour (three builds: tag-lineage failure, hppc
fix, success); O17c ~20 min + one build cycle; each build cycle
~15–35 min wall on this contended box (TeaVM step 6–13 min).

- Tree: lane-m/teavm-c0-classlib, base d510e96d6728232c2e7a2c5ee9aad2a115e7c5ff
- Box: 1.5 shared CPUs, ~6 GB RAM. Tool versions recorded per measurement below.
- Started: 2026-11-10 ~12:40 ET.

## Change list (written before any build >10 min, rule 22)

Re-derivation first (phantom-defect doctrine): build the unmodified pipeline's
bench module at this pin and take `--cpu-prof` profiles of hash-map-assoc, fib,
sort, lazy-filter, call-restfn (new bench2 row), vector-conj; compare shares
against 07's numbers (CHM getEntry 18.9% + WeakRef 15.2% ≈ 34% of hash-map;
Long.valueOf 13.4% fib / 30.6% atom-swap; Arrays.sort 32.4% of sort;
Counted@isSupertypes 5.1% lazy-filter / 7.8% call-restfn (05); Array clone
3.2% vector-conj / 10.6% hash-map / 18.5%+7.5% hashmap-assoc-str (05)).

Then one patch per item, each with its own before/after profile:

1. **O17a — Long cache (shadow classlib):** `org.teavm.classlib.java.lang.TLong`
   shadow under `multi-bodied/teavm/fix/` with JVM-exact valueOf cache
   −128..127 (static Long[] + clinit fill). Same pattern for `TInteger`
   if the profile shows it (call-restfn shows Integer.valueOf 6.6% in 05).
2. **O17b — CHM + WeakRef (keyword intern):** the hash-map cost is Clojure's
   `Keyword` intern table: a `ConcurrentHashMap<String, WeakReference<Keyword>>`.
   Two costs: CHM `getEntry` (no hash spreading in TeaVM's TConcurrentHashMap)
   and JS WeakRef round-trips (TeaVM's WeakReference → JS WeakRef import).
   Patch: (i) add hash spreading (JDK-style `h ^ (h>>>16)`) to a
   TConcurrentHashMap shadow's index computation; (ii) shadow
   `TWeakReference`/its generator path so keyword-intern references do not
   cross to JS — scoped after reading the generator: a strong-reference
   intern semantics changes GC behaviour, so the minimal correct fix is
   decided from source, recorded here before building.
3. **O17c — Arrays.sort boxed compare:** Clojure's `sort` calls
   `Arrays.sort(Object[], Comparator)` → TeaVM TArrays TimSort with boxed
   compare via `Numbers.compare`. Patch: TArrays shadow whose Object[]
   sort avoids re-boxing per compare where the comparator is Clojure's
   default (decided from source; sort must stay stable + TimSort-correct).
4. **O6 — cheap type tests (backend shadow):** interface `instanceof` is
   emitted as a call to a per-interface `@isSupertypes` function; `getClass()`
   materializes a Class object (`teavm@classObject`). Patch in the Wasm GC
   backend shadow (`WasmGCMethodGenerator` already shadowed): inline the
   supertype range/display test at the call site, and lower
   `Object.getClass()` used in `==` comparisons to a direct class-id /
   ref.test comparison where the backend already has the class tag.
   Scope decided from the generator source; if full backend surgery exceeds
   a unit, land the isSupertypes inlining first and name the remainder.
5. **O7 — Array::clone lowering (backend shadow):** `Object.clone()` on
   arrays / `System.arraycopy` emitted as element loop or helper call.
   Patch the Wasm GC backend shadow to emit `array.copy` (and
   `array.new`+copy for clone) for array types.

## Environment notes

- Box has JRE 21.0.13 only (no javac) and no Maven on PATH at lane start —
  installing full Temurin JDK 21 + Maven 3.9.11 + TeaVM 0.14.1 sources into
  `~/workspace/teavm-work/classlib/` (install.log there). "Not installed is
  a step, never a stop."
- Load average at start: 12.33 / 13.56 / 14.47 (box shared, far above the
  <5 quiet-box bar — all timings labelled with load; profiles are sample
  shares, less load-sensitive than wall times).
- Filesystem write wall: intermittent EPERM observed fleet-wide; retries
  with backoff per brief.

## Progress log

- 12:40 ET — briefs read (common.md, c0-classlib.md, plan §4 O6/O7/O17,
  research 05 + 07, TEAVM-STAGE1). Change list written (this file).
- Installs running in background (install.sh, log in work dir).
- ~12:59 ET — FIRST predecessor session died (platform transport error).
- ~13:04 ET — SECOND predecessor session died (same), before acting.
- 13:08 ET — SECOND SUCCESSOR (this session) starts. Briefs re-read;
  inherited change list stands.
- 13:10 ET — opening bank attempted: bank.py FAILED with HTTP 502 (Bad
  Gateway) at POST /git/trees (the 6,629-entry tree payload). Retried
  13:52 ET and 13:54 ET — same 502 at the same call. A --dry-run at
  13:47 ET proves the remote branch `lane-m/teavm-c0-classlib` does NOT
  exist yet (parent = base d510e96d) and enumerates this lane's uploads
  (this file, bench2.clj, TLong.java, TConcurrentHashMap.java) plus
  bank.py's by-design 270 *.wasm deletions. BANKING BLOCKER (platform):
  work is bank-ready locally; bank retried at every unit boundary.
  (An unattributed "BANKED c83b47af" notice seen in this session's
  runtime traffic was NOT this branch — dry-run parent proves it.)
- Install state verified 13:11 ET: Temurin JDK 21.0.13 (javac OK) and
  Maven 3.9.9 in ~/workspace/teavm-work/classlib/ (the 3.9.11 dlcdn URL
  404'd; 3.9.9 came from archive.apache.org). Maven Central via JVM is
  dead on this box (TOOLS.md), so the predecessor curl-seeded all
  TeaVM 0.14.1 + Clojure 1.12.0 jars into base-work/lib (63 jars) with
  seed.py; build.sh's mvn step is bypassed by lib/.done (touched 13:12 ET).
- SOURCE-VERSION FINDING 13:56 ET: ~/workspace/teavm-work/classlib/teavm-src
  is a 0.15.0-SNAPSHOT tree, NOT 0.14.1. True 0.14.1 tag sources fetched
  to ~/workspace/teavm-work/classlib/t0141/. TLong.java and
  TConcurrentHashMap.java are byte-identical between the two trees
  (diff-verified), so the shadows below stand; all other source reading
  was redone against t0141. Also: `org.teavm.interop.Intrinsified` is
  absent from EVERY published 0.14.1 jar in lib/ (python-zipfile scan) —
  upstream packaging quirk; the annotation source is therefore carried
  in fix/org/teavm/interop/Intrinsified.java, verbatim from the tag.
- 13:15 ET — first baseline build (HEAP=3g) OOM-KILLED at the TeaVM step
  (BUILD-EXIT 137, 13:48 ET wall-clock per log timestamps 18:48 UTC);
  box cycled around the same time (uptime reset). Retry at HEAP=2200m.
- O17a LANDED (source, unmeasured): fix/org/teavm/classlib/java/lang/
  TLong.java shadow = upstream TLong + JVM-exact valueOf cache
  −128..127 (lazy 256-entry cache mirroring upstream TInteger, which
  already has one — TInteger needs no patch).
- O17b (CHM part) LANDED (source, unmeasured):
  fix/org/teavm/classlib/java/util/concurrent/TConcurrentHashMap.java
  shadow = upstream + spread(h)= (h ^ (h>>>16)) & 0x7fffffff applied at
  all 7 hash-acquisition sites, computeIndex mask instead of %, and
  getEntry/getEntryByKeyAndValue rewritten single-pass (upstream's
  repeatTable/repeatElement table-recheck loops emulate concurrent
  retries that cannot occur in TeaVM's single-threaded classlib;
  single-thread semantics unchanged).
- O17b (WeakRef part) STAGED, not yet applied: at 0.14.1 the JS WeakRef
  cost is structural — WasmGCClassGenerator replaces WeakReference's
  fields with one EXTERN nativeRef field, BaseClassesTransformation
  makes <init>/get/clear native+intrinsified, WeakReferenceIntrinsic
  emits JS createWeakRef/deref imports. WEAK_REFERENCE_OFFSET is used
  ONLY by WeakReferenceIntrinsic itself (grep, t0141). Staged shadows
  (~/workspace/teavm-work/classlib/stage-weakref/): WasmGCClassGenerator
  (special case disabled), BaseClassesTransformation (rewrite removed),
  WasmGCIntrinsics (registration removed) → WeakReference falls back to
  its classlib body: a plain strong field. Semantics delta, recorded:
  referents are no longer GC-cleared (keyword/symbol intern tables —
  the measured hot path — hold entries for program lifetime, as in a
  plain intern map); ReferenceQueue enqueue never fires. To be applied
  after the re-derived baseline profile confirms the WeakRef share.
- O7 FINDING (source, t0141): generateArrayCloneMethod ALREADY emits
  array.new_default + array.copy — the "clone = element loop" premise
  is stale at this pin. What remains is the indirect clone dispatch
  (classInfo cloneFunction call_ref) + struct allocation. Re-derived
  profile decides whether O7 has anything left to buy.
- O6 FINDING (source, t0141): instanceof for interfaces emits
  vt→classInfo + @isSupertypes call (WasmGCInstructionGenerationVisitor
  .visit(InstanceOfExpr)); the supertype function itself is a small tag
  range test. Inlining it at the call site needs the tag ranges at
  generation time (TagRegistry lives in the class generator, not the
  method visitor) — the patch is a provider-interface change; scoped
  after profiles.
- SOURCE-LINEAGE CORRECTION (14:24 ET, supersedes the t0141 reading
  above): the GitHub 0.14.1 TAG tree does not match the published
  0.14.1 jars (see the WeakRef trio entry below for the discriminator
  proof). Backend source reading stands only where re-verified against
  the 0.14.0-tag line / the jars. The O6 mechanism (vt→classInfo +
  @isSupertypes call; tag-range function) is confirmed at the jar
  lineage by the baseline profiles themselves (Counted@isSupertypes
  frames present) and by 0.14.0-tag sources.
- O6 DECISION (15:40 ET): patch NOT landed in this lane. Baseline
  shares at this pin (same aggregator): Counted@isSupertypes 2.98%
  of lazy-filter, 2.70% of call-restfn (both diluted — those runs'
  main phases were 15.4 s / 9.6 s against 9.1 s / 7.6 s module load,
  so workload-window shares are higher; 07's windowed figures were
  5.1% / 7.8%); teavm@classObject 3.16% of fib, 1.21% of sort. The
  fix is a three-file backend change at the jar lineage
  (WasmGCSupertypeFunctionProvider + its generator + the instruction
  visitor) to inline the tag-range test and to lower getClass()==C
  to a classInfo-pointer compare; it could not be iterated safely in
  the build cycles remaining after the lineage detour, and a broken
  backend shadow would have cost the landed O17 units. G0.6 is
  therefore returned NOT PASSED with this scoped design as the
  follow-on unit (est. one build+profile cycle, ~30 min on a quiet
  box, basis: the three O17 build cycles this lane ran).
- BANKING CORRECTION (15:44 ET, coordinator): bank.py is SUPERSEDED.
  The branch lane-m/teavm-c0-classlib does NOT exist (coordinator
  check 14:50 ET), despite six in-session bank.py runs printing
  "BANKED ... verified=True" (c4721aa9, 2fdac99a, 9490a551,
  e6faa25a, 53862b37, c7929578) — those receipts did not persist,
  and bank.py's whole-tree diff would have deleted tracked *.wasm
  fixtures under vs/ had it landed. All banking from here is
  bank_files.py with an explicit changed-file list only. The
  "banked" claims in earlier entries of this log should be read as
  "bank.py reported verified in-session"; the authoritative bank is
  the bank_files.py receipt recorded below.
- AUTHORITATIVE BANK (15:47 ET): bank_files.py, 9 files, deletes=0,
  verified=True — BANKED lane-m/teavm-c0-classlib -> e7600ff5
  (runtime delivery; the tool's stdout in-session printed the short
  id 1ae7f82d for the same bank — one bank, two renderings; either
  id resolves to this unit's commit). Files: this report, bench2.clj,
  TLong.java, TConcurrentHashMap.java, TArrays.java,
  WasmGCClassGenerator.java, BaseClassesTransformation.java,
  WasmGCCustomGenerators.java, Intrinsified.java.
- LOAD DISCIPLINE ACKNOWLEDGED (operator, 14:15 ET + addendum):
  no new heavy local leg starts while load1 > 8 (check /proc/loadavg
  first); at most two heavy legs campaign-wide and ONE per lane;
  claim via ~/workspace/teavm-coord/heavy-legs.txt START/END lines.
  This lane has NO heavy leg running at receipt (all builds and
  profile runs finished before the discipline arrived; nothing was
  killed mid-flight). Note for the record: this lane's earlier legs
  ran before the discipline existed, several at load1 15–44 — that
  is part of why the wall times above are labelled indicative only.
- VENUE ROUTING ACKNOWLEDGED (15:10 ET): this lane needs no J job;
  if it did, the need would be named here for the campaign
  coordinator to route via the fleet coordinator — no direct
  job-agent filing.
- 15:52 ET — baseline build DONE (11,838,803 B) and full baseline
  profile set banked in the verdicts above (profiles-baseline.txt).
  Notable baseline facts: sort Arrays::sort 55.60%; vector-conj
  clone frameless (<0.28%) — O7 premise already dead at baseline.
- 16:31 ET — final build DONE (all shadows + O17c; 11,836,842 B);
  correctness run all-9-green (see receipts); final profile set
  complete (profiles-final.txt). Lane return written (verdicts at
  the top of this file).
- Build order note: the in-flight build (build-base4.log) already
  contains O17a+O17b-CHM (they sit in the worktree fix/ tree), so it is
  the AFTER build for those two units; the BEFORE build at this pin
  follows with the two shadow files set aside. Pair is valid, order
  reversed — recorded here so nobody misreads the logs.
- 14:03 ET — BANK SUCCEEDED: lane-m/teavm-c0-classlib created at
  c4721aa9 (verified read-back), after four 502 failures. Banking
  route is intermittent, not dead.
- 14:11 ET — build-base4 DONE (BUILD-EXIT 0): module with O17a+O17b-CHM,
  classes.wasm 11,838,036 B (07 baseline: 11,838,281 B). TeaVM step
  took ~11 min under load 7–28 (vs 37.6 s on the integrator's box).
- 14:15 ET — AFTER profile, hash-map-assoc (node v24.22.1,
  --cpu-prof interval 100, 30 reps, predecessor's agg.py — ALL samples,
  incl. ~5 s module load; 47,406 samples; load avg ~18): CHM
  ConcurrentHashMap::getEntry ABSENT from top-30 (07: 18.9%);
  Keyword::intern 14.75% (getEntry may be V8-inlined into it — the
  combined intern frame is still below getEntry's old share alone);
  deref 12.73% + createWeakRef 0.58% + js-to-wasm 2.28% + wasm-to-js
  1.55% (WeakRef complex ≈17%, 07: 15.2%); Array<Object>::clone 5.67%
  (07: 10.6%); GC 12.03%. Wall med 4,483.9 ms/rep is contention noise
  (load 16–28 on 1.5 shared CPUs) — shares are the evidence, not walls.
- 14:20 ET — AFTER profile, fib (300 reps, 30,977 samples): Long::
  valueOf 23.33% — NOT comparable to 07's 13.4%: 07's aggregator
  windowed on bench frames only; agg.py here counts the ~9.8 s
  load/clinit phase too. The binding comparison is same-aggregator
  before/after at this pin (baseline build still owed). teavm@
  classObject 3.14% also visible in fib (Numbers.ops getClass chain —
  O6 evidence).
- WEAKREF TRIO — FIRST ATTEMPT FAILED ON SOURCE LINEAGE (14:24 ET):
  shadows copied from the GitHub 0.14.1 TAG tree do not compile
  against the published jars (113 errors): the tag tree (commit
  1b7e2445, gradle.properties 0.15.0-SNAPSHOT) already uses the new
  model.instruction API, while the Maven 0.14.1 jars use the older
  model API. Discriminator, verified firsthand: tag 0.14.0 (commit
  114b2dc3, "Trying to batch publication to Maven Central") — its
  WasmGCMethodGenerator.java differs from Stage-1's jar-matching fix/
  shadow by EXACTLY Stage-1's marked 10-line spike fix and nothing
  else. So the jars' backend lineage = the 0.14.0-tag line, and all
  backend shadows must be based on it. At that lineage the WeakRef
  generator registration lives in WasmGCCustomGenerators.
  fillWeakReference() (not WasmGCIntrinsics). Trio redone from
  0.14.0-tag sources: WasmGCClassGenerator (special case disabled),
  BaseClassesTransformation (rewrite emptied), WasmGCCustomGenerators
  (fillWeakReference call removed). One more jar divergence found at
  compile: WasmGCClassInfo.heapFieldOffsets is org.teavm.hppc.
  ObjectIntMap in the jar vs com.carrotsearch in the tag source —
  one-site fix applied in the shadow (relocated ObjectIntHashMap).
  Classlib sources (TLong/TConcurrentHashMap/TWeakReference) are
  identical across both lineages (diff-verified earlier).

---

## Holder 4 (2026-11-10, from ~15:46 ET) — the three named remainders

Inherited verdicts stand (O17a/O17b landed; G0.5 CHM+WeakRef PASS;
G0.7 partial/premise-corrected — untouched unless a clone term
re-emerges in my profiles). My three items: (1) G0.5 Long frame term,
(2) G0.5 sort term, (3) G0.6 implementation from the banked design.
All numbers PROVISIONAL until G0.1 passes on the merged tree.
Environment re-verified: Temurin JDK 21.0.13 + Maven in
~/workspace/teavm-work/classlib/ (jdk21/, maven/) — present, no
reinstall. Tool versions for this holder's runs: node v24.22.1,
--cpu-prof interval 100, predecessor's agg.py (all samples) for
headline shares + new agg-tree.py (call-tree inclusive) for
re-derivation. Tree: lane-m/teavm-c0-classlib @ e7600ff5 (banked tip
at inheritance).

### Re-derivation (from the predecessor's own .cpuprofile files,
### final-out/, agg-tree.py — no new build needed)

- **Fib/Long:** final-build Long::valueOf is a LEAF frame (self =
  in-stack 22.16%, 39,057 samples). Callers: Numbers::minus 10.33%,
  bench2$fib::invokeStatic 7.98%, Numbers::add_1 3.24%. Baseline
  valueOf appeared at 3,342 tree nodes (the trivial constructor was
  inlined into callers); the cached version is one shared function
  (121 nodes) — the ensureLongCache() call in the in-cache path is
  what keeps it un-inlined, so the frame itself is the cost.
  CORRECTION to the predecessor's "mostly out-of-cache" reading:
  fib's call tree is dominated by small subproblems (calls to fib(k)
  grow as F(25-k); ~90% of minus/add arguments and results are
  ≤ 127), so fib's valueOf traffic is mostly IN-cache — the gate's
  in-cache term is addressable on fib itself. Discriminator: the
  fib(25) recursion call-count distribution + the caller table
  above (minus operates on n ≤ 25 by construction).
- **Sort:** Arrays::sort inclusive 80.20% (self 57.63% — the merge
  loop, merge inlined into sort by V8); its only significant child
  is Numbers::compare, inclusive 20.62% (self 16.99% +
  teavm@classObject 1.83% + LongOps combine 1.34% + lt@caller
  1.02%). The boxed compare is Clojure's comparator route:
  clojure.core/sort passes the clojure.core$compare fn (class name
  verified on the JVM against the lane's Clojure 1.12.0 jar:
  `clojure.core$compare`), whose compare() runs AFunction.compare →
  Numbers.compare → getClass() ops dispatch per element pair, called
  from TArrays' Object[] merge. The array-sort internals are not
  the boxing source; the comparator route is.
- **O6:** Counted@isSupertypes on the gate workloads comes from
  RT::count (instanceof Counted): 4.08 of 4.44% lazy-filter, 2.84
  of 3.02% call-restfn. teavm@classObject is ALREADY absent from
  self time on both G0.6 workloads (no nodes in lazy-filter;
  0.00% self in call-restfn) — its 3.29% share is on fib, which is
  not a G0.6 workload. So G0.6 turns entirely on the isSupertypes
  inlining; the design's getClass half has nothing to remove on
  the gate workloads (named here so the gate isn't misread later;
  the fib classObject share remains an O6 remainder outside G0.6's
  letter).

### Change list (written before any build, rule 22)

1. **Item 1 — O17a-2 (TLong):** fill the cache eagerly in <clinit>;
   valueOf's in-cache path becomes range test + array load with NO
   method call, restoring inlinability. Plus a bench2 probe row
   `long-cache` (pure in-cache valueOf traffic, expected value
   -506144) and atom-swap added to the profile set, so the in-cache
   term is measured isolated as well as on fib.
2. **Item 2 — O17c-2 (TArrays):** trySortBoxedLongs fast path in
   sort(T[], Comparator): only when the comparator's class is
   clojure.core$compare AND every element is a Long (any doubt →
   generic path unchanged). Unbox keys once, stable paired mergesort
   on (long key, original index), permute objects once. For Long
   pairs, Clojure's compare IS Long.compare on unboxed values
   (Numbers.compare → LongOps → Long.compareTo), so semantics are
   identical; stability matches the generic merge (left run wins
   ties) and JVM Arrays.sort(Object[]) semantics.
3. **Item 3 — O6 (backend shadows, 0.14.0-tag lineage = jar
   lineage):** (a) WasmGCSupertypeFunctionProvider gains
   getSupertypeRanges(ValueType) (null for non-class types);
   (b) WasmGCSupertypeFunctionGenerator implements it from its
   TagRegistry (sorted copy); (c) WasmGCGenerationVisitor
   .generateInstanceOf — the single funnel for instanceof and
   strict casts — emits a branchless inline tag test (tag in
   [lower,upper), outside every hole; AND/OR of i32 compares)
   instead of the @isSupertypes call when ranges are available.
   Null handling is unchanged (it lives in the callers). The
   per-type functions remain for vtable/array paths.
   Staged in ~/workspace/teavm-work/classlib/stage-o6/; joins fix/
   only in the item-3 build so builds stay attributable.

Build plan (one heavy leg at a time, load1 < 8 gate, claimed in
heavy-legs.txt): build A = items 1+2 (profiles: fib, atom-swap,
long-cache, sort, hash-map-assoc regression, correctness all-10);
build B = A + item 3 (profiles: lazy-filter, call-restfn, fib,
sort, hash-map-assoc, correctness). Before = predecessor's
profiles-final.txt (same aggregator, same protocol).

### Holder 4 — build A (items 1+2), 2026-11-10 ~16:05–16:35 ET

Banked before build: fe1928e6 (change list, TLong O17a-2, TArrays
O17c-2, bench2 long-cache row) verified=True. Build A: build.sh
OPT=2 HEAP=2200m, classes.wasm 11,840,968 B, BUILD-EXIT 0 (TeaVM
step ~8 min). Heavy leg claimed in heavy-legs.txt (load1 6.60 at
claim; loads during profiles 13–21 — wall times indicative only,
shares are the evidence). Profiles: ~/workspace/teavm-work/classlib/
profiles-a.txt (agg.py, same protocol as predecessor).

- **Item 2 (sort) — PASS (PROVISIONAL).** Before (predecessor final):
  Numbers::compare self 16.99% (inclusive 20.62% under Arrays::sort),
  Arrays::sort self 57.63%, 96,071 samples. After build A:
  Numbers::compare ABSENT from the sort top-20; Arrays::sort self
  16.37%; total samples 21,454 (same 100 reps — the workload's CPU
  collapsed ~4.5×; remaining top frames are input generation:
  core$map fn 11.83%, RT::seqToArray 6.19%). The fast path's own
  machinery: Array<long>@new 1.94%, Array<int>@new 1.27%,
  teavm@checkArrayCopy 1.03%. Sort value 0 ✓ (correctness below).
  The boxed compare is GONE from the sort profile.
- **Item 1 (Long) — body fix INSUFFICIENT; producer re-identified.**
  O17a-2 (<clinit> cache, call-free in-cache path) landed, but fib
  Long::valueOf self time is 21.80% (before 22.16%) — unchanged.
  Two body shapes (lazy-call, eager-clinit) measuring the same
  proves the frame, not the body, is the cost. Root cause, code-
  verified at the jar lineage: TeaVM.inline() under ADVANCED
  (OPT=2) uses DefaultInliningStrategy(100, 7, 300, onceUsedOnly=
  true) (TeaVM.java), whose tryInline refuses to inline any
  multiply-used method with complexity score > 1 — valueOf can
  never qualify, so every box pays a wasm call. Under FULL the
  strategy inlines up to score 20 (not used here: OPT is the
  lane protocol and a campaign-level knob, not a classlib patch).
  Long-cache probe (build A form, mod-based): value -506144 ✓ as
  computed; valueOf 9.71% next to ~6 other Numbers calls/iteration
  — per-call cost is generic call overhead, confirming the model.
  Atom-swap (first profile of it in this lane): valueOf 5.51% —
  its values increase monotonically, so only 128 of 100,000 swaps
  are in-cache; that share is out-of-cache allocation, a different
  term from the gate's in-cache condition.
  FIX (O17a-3, strategy change per rule 7 — the tactic changed,
  not repeated): shadow org.teavm.model.optimization
  .DefaultInliningStrategy (0.14.0-tag source) with one exception —
  java.lang.Long.valueOf(long) and java.lang.Integer.valueOf(int)
  bypass the once-used-only refusal, still bounded by the normal
  per-method (100) and per-caller-total (300) complexity budgets.
  Integer included: same mechanism, same JVM cache semantics,
  measured 3.95% on call-restfn. Shadow compiles clean against the
  jars (javac, whole fix/ tree, exit 0). To be measured in build B.
  Probe also rewritten box-free (bit-and/unchecked ops) for B.
- **Regression check (hash-map-assoc, build A):** CHM getEntry +
  JS WeakRef frames still ABSENT (G0.5 CHM+WeakRef term holds).
  Array::clone 6.73% (predecessor final 6.17%) — G0.7 hash-map
  term unchanged by these items; NOT expanded (per brief).
- **Correctness (build A):** full run pending with build B's set;
  sort/hash-map/fib bench values in profiles-a.txt are all correct
  (sort 0, fib 75025, hash-map-assoc 100000, long-cache -506144,
  atom-swap 100000).

### Holder 4 — build B (item 1, O17a-3 inlining exception), 2026-11-10 ~16:40–16:50 ET

Banked before build: 2ce865ba verified=True (build-A receipts,
DefaultInliningStrategy shadow, cleaner probe). Build B: OPT=2
HEAP=2200m, classes.wasm 11,902,928 B (+62 KB vs build A — valueOf
bodies inlined at call sites), BUILD-EXIT 0. Heavy leg claimed
(load1 2.73 at claim). Profiles: profiles-b.txt; tree numbers by
agg-tree.py on b-out cpuprofiles.

- **Item 1 (G0.5 Long term) — PASS (PROVISIONAL).** fib:
  Long::valueOf in-stack 1 sample / self 0.00% of 45,231 samples
  (the sole node sits under clojure.core__init startup); before:
  22.16% self (predecessor final), 21.80% (build A, cache-only).
  Long-cache probe (100 reps × 1M in-cache calls): Long::valueOf
  has NO profile nodes at all. Atom-swap: valueOf absent from the
  top frames (5.51% in build A → below the top-20 cut in B; its
  residual is the out-of-cache allocation path, inlined into
  Numbers::num). Fib wall med 26.7 ms and profile main 11.8 s vs
  build A's 106.4 ms / 49.0 s at higher load — indicative only,
  but the direction matches the frame removal. Correctness:
  full 10-workload run on b-out, ALL correct (fib 75025,
  long-cache -506144, sort 0, atom-swap 100000, hash-map-assoc
  100000, vector-conj 1000000, reduce-map-range 500000500000,
  str-join 588889, lazy-filter 500000, call-restfn 300000).
  Integer::valueOf likewise 0.00% on fib (was 3.95% of call-restfn
  in the predecessor final; call-restfn tree check in build C's
  receipts). The O17a cache (O17a-2) is what makes the inlined
  body cheap; O17a-3 is what makes it inlined — both halves are
  the fix, at the two producers (classlib body, inliner policy).
- **Sort (build B, regression + incidental gain):** value 0 ✓,
  med 120.1 ms (A: 414.3) — the map phase's boxing also inlines.
- Build C (item 3, O6) launched 16:49 ET from this tree + the
  staged O6 trio copied into fix/ (banked with this section).

### Holder 4 — build C (item 3, O6 isSupertypes inline), 2026-11-10 ~16:49–17:05 ET

Banked before build: 22c0faa0 verified=True (build-B receipts +
the three O6 shadows). Build C: OPT=2 HEAP=2200m, classes.wasm
11,939,199 B, BUILD-EXIT 0, severe 0. Heavy leg claimed (load1
1.18). Profiles: profiles-c.txt; tree numbers by agg-tree.py.

- **isSupertypes half — PASS.** lazy-filter and call-restfn:
  Counted@isSupertypes has NO profile nodes at all (before: 4.42%
  / 3.02% self in the predecessor final; the inline tag test folds
  into RT::count, whose flat share rose 4.92% → 15.08% on
  lazy-filter precisely because the work it always did is now
  attributed to it). The design's mechanism is proven: ranges from
  the provider, branchless AND/OR tag test at every instanceof /
  strict-cast site via generateInstanceOf.
- **classObject half — NOT MET on build C; the absence was luck.**
  lazy-filter: classObject 0.01% (1 sample, spike.NsTable::forName
  startup). call-restfn: classObject 5.35% self (537 samples,
  under LongRange::reduce) — vs 0.00% in the predecessor final and
  1.44% in build B. The underlying calls exist in every build
  (Numbers.ops does x.getClass() and c == Long.class per add);
  whether they surface as a frame swings with V8's inlining of
  the surrounding frames. A gate that reads "absent from self
  time" cannot be passed by attribution luck, so the design's
  second half is required after all — implemented as O6-2 below.
  (Correction to my own re-derivation note above: "already absent
  on the gate workloads" was true of the predecessor's single
  call-restfn run and false as a durable property.)
- **Correctness (build C):** full 10-workload run all correct
  (values as in build B's list; reduce-map-range 500000500000
  verified in its profile run).
- **O6-2 — getClass/class-literal fast-path inline (build D).**
  Mechanism: teavm@classObject is a lazy materializer whose hot
  path is one struct get + null check, but its body holds the
  createClass call, so V8 never inlines it — the valueOf disease
  one level down. Every getClass() emits through
  ClassInfoIntrinsic's classObject case; every class literal
  through WasmGCGenerationVisitor.classLiteral. Both now emit the
  fast path inline (cached canonical Class instance = one struct
  get; branch to the materializer only while null). Equivalence:
  Class objects are canonical per ClassInfo, so identity == on
  the result IS class-id equality — the design's "lower getClass()
  in == comparisons to a class-id comparison" holds semantically,
  with the materialization inlined instead of the comparison
  rewritten (the comparisons live inside Clojure's Numbers, which
  this lane does not edit). The third emission site,
  WasmGCMethodGenerator.generateClassLiteral, serves only
  synchronized-static monitors — cold — and is left as the call.
  Files: fix/.../intrinsics/reflection/ClassInfoIntrinsic.java
  (new shadow, 0.14.0-tag), fix/.../generate/methods/
  WasmGCGenerationVisitor.java (classLiteral delta, on top of the
  O6 generateInstanceOf delta). Whole fix/ tree javac-clean.

### Holder 4 — build D (item 3, O6-2) and FINAL VERDICTS, 2026-11-10 ~17:04–17:30 ET

Banked before build: a1a35a2d verified=True (build-C receipts +
ClassInfoIntrinsic shadow + visitor classLiteral delta). Build D:
OPT=2 HEAP=2200m, classes.wasm 11,954,479 B, BUILD-EXIT 0,
severe 0. Heavy leg claimed (load1 1.71). Profiles:
profiles-d.txt; tree numbers by agg-tree.py on d-out cpuprofiles.

- **Item 3 (G0.6) — PASS (PROVISIONAL).** call-restfn:
  @isSupertypes NO NODES; teavm@classObject in-stack 1 sample
  (0.01%), sole node under spike.NsTable::forName (module
  startup, not the workload). lazy-filter: BOTH frames NO NODES.
  Before: isSupertypes 4.42% / 3.02% self, classObject up to
  5.35% self (build C). Correctness on d-out: full 10-workload
  run ALL correct (list below). The O6 design is implemented as
  banked, plus the O6-2 fast-path inline its classObject half
  required in practice.
- **Final-tree regression sweep (build D, all terms at once):**
  fib Long::valueOf NO NODES; sort Numbers::compare NO NODES and
  Long::valueOf NO NODES; hash-map-assoc createWeakRef NO NODES,
  JS WeakRef deref self 0.00% (the 0.03% in-stack "deref" hits are
  clojure.lang.Var::get, a different frame). G0.5's three terms
  and G0.6 hold simultaneously on one tree.
- **G0.7 (not my unit; watched per brief):** hash-map-assoc
  Array::clone 5.88% on build D (predecessor range 5.53–6.73%) —
  no re-emergence beyond the inherited state; the backend
  dispatch/EA remainder stays named for C1, untouched here.
- **Correctness (build D, node run-gc.js classes.wasm 1):**
  reduce-map-range 500000500000; vector-conj 1000000;
  hash-map-assoc 100000; fib 75025; str-join 588889; sort 0;
  lazy-filter 500000; atom-swap 100000; call-restfn 300000;
  long-cache -506144 — all correct.

## Holder 4 — final gate verdicts (all PROVISIONAL until G0.1
## passes on the merged tree; shares are the evidence, wall times
## contention-confounded throughout, loads 1.2–24 across runs)

- **Item 1 — G0.5 Long term: PASS.** Long.valueOf self time:
  22.16% (predecessor final) → 21.80% (build A, cache-only —
  insufficient) → 0.00% / NO NODES (builds B and D, cache +
  O17a-3 inlining exception). In-cache receipts: fib tree count
  1 startup sample in B, no nodes in D; long-cache probe (1M
  in-cache calls/rep) no valueOf nodes, value exact. Atom-swap:
  frame gone from top-20 (its traffic is out-of-cache by
  construction — 128 of 100,000 values — named, not hidden).
  Fix at the two producers: TLong eager cache (classlib body)
  + DefaultInliningStrategy boxing exception (inliner policy).
- **Item 2 — G0.5 sort term: PASS.** Numbers::compare (the boxed
  compare) 16.99% self / 20.62% inclusive → NO NODES on builds
  A/B/D; Arrays::sort self 57.63% → 16–18%; sort-profile total
  samples 96,071 → ~20k. Fix: TArrays.trySortBoxedLongs —
  Clojure-default comparator + all-Long fast path, stable paired
  mergesort on unboxed keys, generic path untouched otherwise.
- **Item 3 — G0.6: PASS.** Above. Fix: supertype-range inline at
  generateInstanceOf (provider + generator + visitor shadows)
  + classObject fast-path inline (ClassInfoIntrinsic +
  visitor classLiteral).
- **Inherited G0.5 CHM+WeakRef term: still PASS** on every
  holder-4 build (regression-checked A/B/C/D).

Scoreboard grading (plan §6.0 shares): the sort row's compare
complex (20.6% inclusive) and merge overhead are removed — the
row's CPU fell ~4.5× in sample terms, beyond the ≥2.26× the plan
priced for sort; fib's 22% frame is removed outright (plan priced
fib ≥1.26× from a 13–31% Long share); hash-map row unchanged by
this unit (its ≥2.68× was the predecessor's O17b landing, intact).

Provenance: tree lane-m/teavm-c0-classlib, base d510e96d;
holder-4 banks fe1928e6 → 2ce865ba → 22c0faa0 → a1a35a2d → this
section's bank (see coordinator read-back). Builds: build.sh
OPT=2, HEAP=2200m, Temurin JDK 21.0.13, Maven 3.9.9-seeded lib
(TeaVM 0.14.1 jars, Clojure 1.12.0), node v24.22.1 --cpu-prof
interval 100, agg.py (all samples) + agg-tree.py (inclusive).
Backend shadows are 0.14.0-tag lineage (= jar lineage, the
predecessor's discriminator; each new shadow also javac-verified
against the jars and correctness-verified in the full run).
§10 FLAG for C1: DefaultInliningStrategy now carries a named
boxing exception (a compiler-policy delta, not a classlib
patch), and the WeakRef strong-field semantics delta from O17b
still stands — both must be folded deliberately, not inherited
silently. Venue needs: NONE (no J/hatch job was needed; all legs
ran local under the load discipline, claimed in heavy-legs.txt).
Effort: item 1 = 2 builds (A diagnosis, B fix) + probe; item 2 =
1 build (A) + tree re-derivation; item 3 = 2 builds (C
isSupertypes, D classObject) + source-lineage work on the
0.14.0 tag tree (fetched to ~/workspace/teavm-work/classlib/
t0140/). Each build cycle ~15–30 min wall incl. profiles on
this contended box.
