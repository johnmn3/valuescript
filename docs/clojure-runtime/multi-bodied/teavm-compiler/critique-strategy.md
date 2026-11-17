# Critique: strategy (build vs adopt, sequencing) of TEAVM-COMPILER-PLAN.md

Independent critic, strategy lens. Written 2026-11-10, about 11:20 AM ET, on `lane-m/cohost-on-eve-0931`
(`/home/user/mb931`). I read [`../TEAVM-COMPILER-PLAN.md`](../TEAVM-COMPILER-PLAN.md) (all 1,098 lines), research
reports 05 (summary and §2), 07 and 08 in full, and the opening of the two sibling critiques
([`critique-feasibility.md`](critique-feasibility.md), [`critique-alignment.md`](critique-alignment.md)). I ran no
benchmark. The only commands I ran were `date` and `uptime` (load 0.00–0.44) and a few greps of the reports. I made two
web checks, both cited below.

Provenance tags: **[read in doc: path §/line]**, **[read in source: path:line]**, **[cited: URL]**,
**[computed]** (arithmetic on numbers already measured in the reports), **[inference]**.

My brief was to make the strongest case against the plan's choices. Where the plan holds up, I say so. Where another
critic already raised a point, I cite them and do not repeat it.

---

## 0. Verdict in one paragraph

The plan diagnoses the problem correctly. Its §2.3 reading of report 07 (GC and the lazy-seq leak, boxing, classlib,
not dispatch) is right. But its **schedule does not follow its diagnosis**. The cheapest measured wins are the
classlib fixes, cheap type tests, array lowering and locals clearing. Only the last of these sits in C1. The others
sit in C4, and the dependency graph puts C4 behind all of C1. C1 also contains the saturating points-to solver, the
Eve host row, cohost atom shadowing and the no-eval demo. Start-up (C3, a binding operator requirement) is drawn behind
C2's open-world base and interpreter. So the plan front-loads infrastructure: one research-grade item (the solver)
blocks every measured win except the leak fix. The plan also has no calendar or checkpoints, so "what does the first
year deliver" cannot be read off it at all. On build vs adopt, the plan rejects GraalVM Web Image without measuring it,
yet C1 (saturating analysis) and C3 (heap snapshot) rebuild exactly the two things Native Image is known for. The plan
also leaves the engine question pinned to the Node versions on this box. Node 26 ships V8 14.6, which is past the V8
release where wasm deopt became the default. The plan never considers it.

---

## 1. Required changes, ranked

### S-1. Split out a "C0: measured quick wins" stage that depends on nothing, and cut C4's and C5's dependency on C1's solver

**What is wrong.**
- The graph has `C1 ─► C4` and `C1 ─► C5` [read in doc: plan lines 508–515]. C1's gates include G1.6 (the precise or
  saturating analysis fits in 7 GB), G1.7 (the Eve seat) and G1.8 (the no-eval demo) [read in doc: plan §6 C1 gates].
  The plan says outright that "G1.6 is a prerequisite for C2 … and C5" [read in doc: plan §6 C1 "Unblocks"].
- Most of the measured, non-speculative wins are not in C1. They are O6 (type tests), O7 (arrays), O17 (classlib) and
  O16 (module shape). All of them sit in C4 and so wait on the solver.
- None of them needs a points-to analysis:
  - O17 is a library change: a `Long` cache, an intern table, hash spreading, sort [read in doc: 07 §5.3, §8 item 4].
  - O6 and O7 are backend lowering changes [read in doc: 07 §3.2, §5.2].
- C5's profile-guided inlining does not need precise points-to either. The profile supplies the receiver types. That is
  exactly the HotSpot design the plan cites, and HotSpot has no whole-program points-to analysis [inference].
- The plan's own §4 deprioritizes closed-world devirtualization of `IFn`, because `IFn.invoke(Object)` has 917 targets
  [read in doc: plan §4 "What is deliberately not a priority"]. So the precise analysis buys little speed. Its real
  consumer is resumable one-class compilation (3a).

**Evidence that the quick wins are the largest cheap terms.** The bounds below are upper bounds. Each assumes the named
self-time share disappears entirely [inference: Amdahl on measured shares].

| Row (07 O2 baseline, ms) | Measured cost removed | Upper-bound result | vs JVM warm (Stage-1 column) |
|---|---|---|---|
| reduce 168.5 | the leak (O1); the semi-space bound is 94.0 [read in doc: 07 §4.3] | 94.0 | 6.26× → 3.05× [computed] |
| str 59.3 | the leak (O1); semi-space bound 23.1 [read in doc: 07 §4.3] | 23.1 | 5.65× → 1.99× [computed] |
| hash-map 273.6 | CHM `getEntry` 18.9% + JS `WeakRef` 15.2% [read in doc: 07 §2.2, §5.3] | ≥ 180.3 | 3.66× → ≥ 2.68× [computed] |
| sort 67.1 | `Arrays.sort` 32.4% [read in doc: 07 §2.2] | ≥ 45.4 | 3.46× → ≥ 2.26× [computed] |
| fib 13.2 | `Long::valueOf` 13.4% + `Numbers::ops` 14.2% [read in doc: 07 §2.2] (partly O6: `getClass` builds a `Class` object [read in doc: 05 §2.2]) | ≥ 9.6 | 2.16× → ≥ 1.26× [computed] |

None of these rows needs the solver, deopt, T0 or T2.

**The change to make.**
1. Insert **C0** with no predecessors. C0 contains O1 (locals clearing), O17 (classlib), O6, O7, the `Reflector` crash,
   the `println` defect, M8 on a newer Node (S-3), and M5, the bisect of the closed-world trap (S-4).
2. Gate C0 with bench2 + hp rows, each against its own measured baseline.
3. Remove `C1 ─► C4`. C4's remaining items depend on C0 only.
4. Make C5 depend on C0 and on the instrumented build, not on G1.6.
5. Move the saturating solver (C1 deliverable 7, G1.6) into C2, the stage whose deliverable (3a) actually consumes it,
   and add a gate that names the consumer: "3a needs fact X that fast analysis cannot give".

### S-2. Put start-up (C3) right after C0. It is a binding requirement and does not need the open-world base

**What is wrong.** The graph draws `C2 ─► C3` [read in doc: plan line 510]. C3 therefore waits on an open-world base,
T0, 3a and a run-time class registry. Yet the operator ruled that "start-up must be fast: a pre-compile / pre-cache step"
[read in doc: plan §1]. C3's deliverables are the heap serializer, the `teavm@initializer` split, the code index and
Module sharing. None of them consumes T0 or 3a [read in doc: plan §6 C3]. The initializer split also unblocks eager
compilation; today `--no-liftoff` never reaches `main` [read in doc: 07 §7].

**Change.** Make C3 depend on C0 (and on M13, the snapshot load time) only. If heap-snapshot classes must stay compatible
with run-time classes later, write that as a constraint on the snapshot format. It is not a reason to wait.

### S-3. Re-base the engine floor on a current Node. The plan's "no engine deopt on any Node" reasoning is pinned to two old versions

**What is wrong.**
- The plan measured Node 22 (V8 12.4) and Node 24 (V8 13.6) and concluded that "our design must not rely on engine
  deopt on any Node installed today". It then recommends Node 24 as the floor [read in doc: plan §2.4, D1].
- V8 shipped wasm deopts and speculative `call_indirect` inlining in Chrome M137 [cited:
  https://v8.dev/blog/wasm-speculative-optimizations — "shipped with Google Chrome M137"].
- Node 26.0.0 (released 2026-05-05) ships V8 14.6.202.33 [cited:
  https://besthub.dev/articles/node-js-26-0-0-temporal-api-enabled-v8-14-6-upgrades-end-of-old-versioning-3080285d5ec6 ;
  https://alternativeto.net/news/2026/5/node-js-26-enables-temporal-api-by-default-upgrades-v8-and-undici/]. That is
  after 13.7. Whether wasm deopt is on by default in Node 26's build is **unknown until `node26 --v8-options` is
  printed**. I infer it is likely on, since V8 shipped it in 13.7 [inference].
- Node 26 is not installed here. `/opt` holds no `node26` [read in doc: `ls /opt` in this session].
- The flag is not a cure-all. The feasibility critic measured that `--wasm-deopt` on Node 24 does not recover the
  slot-swap slowdown (X1) [read in doc: critique-feasibility.md §0]. So engine deopt changes C5's and O3's payoff, not
  C8's swap problem.

**Change.**
1. Add M8' to C0: install Node 26 and run bench2 + hp with its defaults and with the deopt flags.
2. Rewrite D1 as a choice between Node 24 and Node 26, with M8' as the measurement that decides it.
3. If engine deopt is on by default there, then for call-target speculation the plan's §9 "strongest counter-argument"
   is in force by default. O3's guarded-inlining work should then be limited to the cases V8 cannot see (S-6).

### S-4. Treat closed-world Binaryen (O18) and the open-world base (C2) as a conflict to decide, not a check to run later

**What is wrong.**
- The plan adopts Binaryen's closed-world pipeline as P1 in C4 [read in doc: plan §4 O18, §9]. It also builds an
  open-world base in C2, so that run-time `deftype`s can implement `IFn`, `Counted` and so on, and late-link against the
  base [read in doc: plan §6 C2].
- GUFA, TypeSSA, TypeMerging and type finalizing assume no new subtypes or writers will ever appear. That is what
  `--closed-world` means [cited: Binaryen GC Optimization Guidebook, via 08 §3.1]. A late-linked class that implements
  `IFn` breaks any constant-field or exact-type fact GUFA derived [inference].
- The plan reduces this to M6, "late link must also be re-checked after the type rewrites" [read in doc: plan §3.4].
  But a correct late link of one test class does not show that the optimized base is still *correct* when the new
  class's instances flow into optimized code [inference].
- The payoff is unmeasured on our module. The 1.9× figure is J2Wasm's average on Box2D, DeltaBlue, RayTrace and
  Richards [read in doc: 02 line 50, citing v8.dev/blog/wasm-gc-porting]. Report 07 measured O3 and -tnh as within noise
  [read in doc: 07 §4.1].

**Change.**
1. In C0, bisect the trap (M5) and measure the closed-world pipeline's payoff on bench2. This costs one GUFA run at
   473.6 s [read in doc: 07 §4.1], run in the background.
2. If the payoff exceeds the noise floor, decide the architecture: closed-world passes over the parts of the image that
   are sealed by construction (`clojure.lang` internals, JDK, Eve internals), and no closed-world rewrites over types a
   run-time class may extend (`IFn`, `ILookup`, `Counted`, protocol interfaces). Or ship two images.
3. If the payoff is within noise, drop O18 to P3 and remove it from C4.

### S-5. Add a time-boxed GraalVM Web Image spike before building the saturating solver and the heap serializer

**What is wrong.** The plan sets Graal and Web Image aside as "read only … nothing in this plan needs it" [read in doc:
plan §9]. It then commits to building two things Native Image already has:
- a saturating points-to analysis, citing GraalVM Native Image's PLDI 2024 paper as the model [read in doc: plan §3.4];
- a heap snapshot loaded from data segments [read in doc: plan §6 C3; 08 §3.2: Web Image is "Native Image's
  closed-world AOT (points-to analysis, heap snapshotting into a data section)"].

There is also existence evidence that Native Image's analysis handles `clojure.core`. Babashka ships a native-image
build of Clojure [read in doc: 08 §5.4]. TeaVM's precise analysis, by contrast, runs out of memory [read in doc: 07 §6].
And Graal's compiler already has PEA, profile-guided inlining, speculation logs and frame states with virtual objects:
the content of the plan's C6 [read in doc: 08 §3.2; 02].

The plan's two objections are weaker than stated:
- **License.** `web-image/` is GPL 2 without the Classpath Exception; the compiler is GPL 2 with it [read in doc: 08
  §3.2]. Used as an offline build tool that is not distributed, the GPL question is about the tool, not about our output
  or runtime. That is a legal question to put to the operator, not a technical exclusion [inference; not legal advice].
- **Closed world.** Web Image is closed-world [read in doc: 08 §3.2]. So is TeaVM today; the plan has to build the open
  world itself either way [read in doc: plan §6 C2].

The real obstacles:
- Web Image needs Oracle GraalVM 25.1+ and is "early and experimental", with no threads [read in doc: 08 §3.2].
- No performance number has been published [read in doc: 08 §3.2].
- T0/3a modules must late-link against its type layout, and that is untested [inference].
- The alignment critic argues for dropping the JVM sidecar [read in doc: critique-alignment.md §2]. That bears on
  running Graal at run time (T2), not on running it offline for the base.

**Change.**
1. Add M16: build the bench2 AOT jar with `native-image --tool:svm-wasm` and run bench2 on Node, unchanged. Record
   whether it builds, the build time and memory, the module size, and the times.
2. Decision rule: if Web Image runs bench2 and beats TeaVM by more than the noise floor on the geomean, open a decision.
   The options are a Web Image base with a TeaVM-emitted run-time tier (late linking against Graal's layout becomes the
   risk), or porting Graal's specific techniques into the fork. If it fails or loses, record why and keep the plan.
3. Until M16 reports, the solver (W2) does not start.

### S-6. Correct the "size of the prize" for deopt, and make resume-deopt (C7.3) and T2 (C8) conditional on measured residuals

**What is wrong.**
- The plan says V8's 1.19× (guarded inlining) vs 1.59× (with deopt) "is the size of the prize for C7" [read in doc:
  plan §3.4].
- Those are Dart *micro-benchmark* averages. The same post gives 1% to 8% for larger apps with the shipped configuration:
  richards about 2%, SQLite about 1%, Flute about 8%, Sheets up to 7% [cited:
  https://v8.dev/blog/wasm-speculative-optimizations]. All of those sit below this box's 25% noise floor [read in doc:
  07 §1].
- Deopt is still required for *correctness* when we speculate on Var roots, protocol tables or run-time classes. Restart
  deopt plus invalidation covers that (§3.7 items 1, 3 and 4). Resume deopt, with frame states that rematerialize
  virtual objects, is a performance mechanism. It is also the piece the plan itself calls novel with no published recipe
  [read in doc: plan §3.7, R8].
- T2 rests on region swaps. The feasibility critic measured that a posted Module's optimized code, and its speculation,
  is shared across workers, and that swaps do not recover on any Node tested (X1, X4) [read in doc:
  critique-feasibility.md §0]. Per-instance T2 install (C8 deliverables 3 and 4) is built on that mechanism.

**Change.**
1. In C7, build restart deopt, epoch invalidation and not-entrant first.
2. Build resume deopt only if, after C5 and C6, a gate row shows that guard-and-merge leaves a loss above the noise
   floor that resume deopt would remove. State that row up front.
3. C8 (T2 and OSR) starts only after (a) M7 shows run-time code is a material share of time in cohost mailbox traffic,
   and (b) the swap/pollution behaviour is re-measured on the chosen Node floor (S-3).
4. Until then, run-time code reaches optimized speed through 3a plus the engine.

### S-7. Build T0 first; make 3a conditional on M7 and on a profile of the 0.67 s

**What is wrong.** C2 builds both T0 and 3a, plus the resumable analysis state for 3a [read in doc: plan §6 C2]. The
measurement that weighs them, M7 (the AOT vs run-time split of real mailbox traffic), is blocked only on installing
`bb` or the Clojure CLI [read in doc: plan §8 R5]. That is a cheap step the plan leaves undone. The 0.67 s per class is
"whatever its size" [read in doc: plan §2.1]. That pattern suggests fixed pipeline overhead, which could be cut without
any resumable analysis [inference]. Where the time goes is unknown until a profile of one one-class build is taken.

**Change.**
1. Install the Clojure CLI and run M7 in C0.
2. Profile one 0.67 s single-class build.
3. Build T0 (needed for `eval` to work at all, G2.1) first.
4. Schedule 3a only with an expected delta from M7 and the profile.

### S-8. Give the plan time-boxed checkpoints and an expected delta per stage

**What is wrong.** "Effort for every stage is unknown" [read in doc: plan §12]. That is honest. But the plan also has no
checkpoint at which it re-decides, so nothing bounds how long infrastructure can run before speed is shown. The
alignment critic asks for a scoreboard and per-stage expected deltas [read in doc: critique-alignment.md §7]. I agree,
and add the strategy side.

**Change.**
1. After C0, publish the bench2 + hp geomean vs warm HotSpot.
2. Then, at each stage end, re-run the "strongest counter-argument" test (plan §9) as a measurement. That means: the
   current geomean, the residual per category from a fresh `--cpu-prof` (M3), and what share of the residual is
   Clojure-semantic (Var, numeric, protocol) versus what the engine could reach.
3. Stages C6–C8 start only when that residual names them.

### S-9. Fix the benchmark instrument before trusting it to show the gains the campaign is made of

**What is wrong.** The noise floor is 25%, and 45% for lazy-filter and atom-swap [read in doc: 07 §1]. A HotSpot-parity
campaign is mostly made of gains smaller than that. The C2 ablations in report 05 that matter most are 1.3×–2.9×
[read in doc: 05 §2.1]. Single optimizations like those the plan lists (O12, O14, O15, O16) will often land under 25%
[inference]. Gate G2.5 ("within the noise floor") cannot detect a 20% regression.

**Change.** Make a W9 deliverable in C0: a lower-noise harness. That means pinned CPUs (`taskset`), many more processes,
a statistic with confidence intervals rather than best-of-15, and instruction-count or allocation-count metrics (M12)
that do not depend on wall-clock noise. Then re-measure the floor and restate every gate threshold against it.

### S-10. Add what a HotSpot-class VM needs and the plan lacks

None of the following appears in the plan's deliverables or gates [read in doc: plan §6–§8]:

| Missing piece | Why it is needed | Concrete change |
|---|---|---|
| **Conformance suite** | The only correctness gates are bench values, the cohost battery and the C7 differential battery. Clojure ships its own test suite (`clojure.test-clojure.*` in the Clojure source tree) [inference: standard Clojure repo layout, not checked at our pin] | C0: run Clojure 1.12's test suite on the TeaVM body as a gate, with the pass/fail list banked. Every later stage keeps it green |
| **Differential fuzzing** | Speculation bugs show up as wrong values under unusual type mixes, which micro-benchmarks do not exercise | Generate random typed Clojure expressions (numeric contagion, nil, protocol extenders, redefs). Compare TeaVM-body results with the JVM seat. From C5 on |
| **Deopt stress mode** | Guards that never fail in benchmarks never test their exit paths | A build flag that fails every Nth guard and fires every epoch check. Run the conformance suite under it from C7 on. HotSpot and V8 carry such modes; that they do is an [inference], unchecked here |
| **Application-scale benchmarks** | bench2 and hp are micro-benchmarks. Report 05 itself warns they "overstate the effect of any one mechanism" [read in doc: 05 §1 caveats]. V8's own deopt data shows micro (1.59×) vs app (1–8%) diverging [cited above] | Add real programs: the Clojure test suite's run time, a JSON/EDN parse-and-transform workload, cohost's battery timed, the Eve hotpath. The G11 parity gate counts them |
| **Profiling and debugging tools** | Today attribution is a hand-written `agg.py` over V8 CPU profiles [read in doc: 07 §1] | Keep the name section in dev builds. Map wasm functions back to Clojure fn and line. Add inlining, deopt and invalidation trace logs (the `PrintInlining`/`--trace-deopt` analogues) and an IR dump per pass. W9 or W4, from C5 on |
| **Regression gate on the box** | No per-change gate exists; the operator ruled out GitHub CI [read in doc: CLAUDE.md rule 24] | A local script, run before every landing, that runs the conformance suite plus bench2 + hp and refuses a landing on a correctness failure or a regression past the restated floor (S-9) |

### S-11. Fork-maintenance scope needs a measured budget before C1 replaces upstream code

**What is wrong.** We take ownership of 175,503 classlib lines and about 100k core lines [read in doc: plan §12]. The
plan replaces dispatch, type tests, class init and analysis. Upstream changes the Wasm GC backend often: 0.15 and 0.16
were both mostly Wasm GC fixes [read in doc: 08 §3.4]. M15 (cherry-pick cost over one upstream month) is listed but
not sequenced before the replacements [read in doc: plan §12, §8 R11].

**Change.** Run M1 (base-version choice) and M15 in C0, before any replacement lands. Prefer rebasing onto 0.16 or HEAD
before the fork diverges, because the cost of a later rebase grows with every file we replace [inference].

---

## 2. Where the plan holds up under this lens

- **TeaVM as the bytecode front end.** Of the Wasm GC compilers, only TeaVM, Bytecoder, JWebAssembly and Graal read JVM
  bytecode. J2CL/J2Wasm reads Java source, has no reflection and is Bazel-only alpha [read in doc: 08 §2, §3.1]. So
  J2Wasm's *pipeline* reduces to its Binaryen recipe (S-4). Its front end is not adoptable. The plan is right here.
- **No sea of nodes, no e-graph** [read in doc: plan §3.3]. These are cited and proportionate.
- **Clojure-semantic speculation is the part V8 cannot do** [read in doc: plan §9; 08 §8 counter-argument]. That stands.
  The issue is ordering and conditionality (S-1, S-6), not existence.
- **CheerpJ, SCI and Espresso are correctly excluded** [read in doc: plan §9].

---

## 3. Optional improvements

1. **Borrow jolt's and jank's lesson more directly.** Both gained most by compiling Clojure semantics (unboxed
   arithmetic, pointer tagging) rather than recovering them from bytecode [read in doc: 08 §5.1, §5.5]. Jolt is at
   1.29× geomean and beats the JVM on fib [read in doc: plan §2.2]. Consider a small study of what jolt does on the five
   worst hp rows, as a source of recognisers for §3.3 item 6.
2. **Use `i31ref` earlier as an experiment, not P2.** Jank's largest single step was pointer tagging, 5×
   [read in doc: 08 §5.1]. A one-row probe (`fib-boxed` with an `i31` small-`Long` path) would say whether O23 belongs in
   C5 or C11. That is unknown until the probe runs.
3. **Ship profiles to V8 sooner.** O21 (`call_targets` and `branch_hint` sections) is cheap if V8 honours them. Whether
   Node 22/24/26 honour the compilation-hints sections is unknown until a probe runs. Move it next to S-3's measurement.
4. **Merge W2 into W4** if S-1 moves the solver into C2. That leaves one owner for "facts the optimizer uses".
5. **Restate G11** with intermediate parity targets per stage (for example "geomean ≤ X after C0", with X taken from
   C0's measurement). The final target should cite the MPLR 2025 band (best Wasm backends about 1.4× of native
   [read in doc: 08 §3.6]) as context, not as a ceiling.

## Sources

- Plan and reports: `docs/clojure-runtime/multi-bodied/TEAVM-COMPILER-PLAN.md`; `teavm-compiler/research/02,05,07,08`;
  `teavm-compiler/critique-feasibility.md`; `teavm-compiler/critique-alignment.md`.
- V8, "Speculative Optimizations for WebAssembly using Deopts and Inlining":
  https://v8.dev/blog/wasm-speculative-optimizations (fetched 2026-11-10, about 11:17 AM ET).
- Node 26.0.0 / V8 14.6: https://besthub.dev/articles/node-js-26-0-0-temporal-api-enabled-v8-14-6-upgrades-end-of-old-versioning-3080285d5ec6 ;
  https://alternativeto.net/news/2026/5/node-js-26-enables-temporal-api-by-default-upgrades-v8-and-undici/ ;
  https://nodejs.org/en/download/archive/v26.1.0
