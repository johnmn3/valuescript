# 08 — Prior art: JVM and managed languages on Wasm, and Clojure compilers — build vs adopt

Research report 08 for the TeaVM `:clj`-leg compiler scoping. Written 2026-11-10, 10:15–10:50 AM ET,
worktree `/home/user/mb931` (branch `lane-m/cohost-on-eve-0931`). Load average 1.2–1.9 during the session
[ran it: `uptime`]. Nothing here was benchmarked by me; the only numbers I computed are ratios from the
team's Stage-1 bench table quoted in the brief.

Provenance tags: **[ran it]** a command I ran this session · **[read in source: path:line]** · **[read in doc: path]**
a repo doc · **[cited: URL]** a web source (numbered in "Sources") · **[computed]** arithmetic on numbers already
in the brief · **[inference]** my reasoning, not a fact.

## Summary

No existing project gives us what the operator asked for, and none can be adopted whole. Every
production-grade "managed language → Wasm GC" compiler (J2CL/J2Wasm, GraalVM Web Image, Kotlin/Wasm,
dart2wasm, Scala.js-wasm) is a **closed-world AOT compiler** that runs **Binaryen** as its main optimizer and
leaves speculation to the engine; none of them loads code at run time [cited: 1,3,9,11,13,14]. The projects
that do run dynamic JVM code in a browser (CheerpJ, Doppio, JavaBox) are interpreters plus, at most, a JIT
that emits JavaScript or fresh Wasm modules at run time — CheerpJ is proprietary and its JIT targets JS
[cited: 5,6]. Of the inputs, only TeaVM, Bytecoder, JWebAssembly and Graal consume **JVM bytecode**, which is
what Clojure's compiler emits; J2CL, Kotlin, Dart and Scala.js consume source or their own IR [cited: 2,9,11,13;
inference for the consequence]. So the realistic paths are: keep TeaVM as the bytecode front end and Wasm GC
emitter, **adopt Binaryen's closed-world GC passes** (the thing that made J2Wasm and Sheets fast) for the frozen
base, **let V8 do speculative inlining and deopt** (shipped in Chrome M137, +59% average on Dart micro-benchmarks
from that alone [cited: 4]), and **build** only what nobody has: a Clojure-aware IR and the run-time class path
(interpreter + late-linked Wasm modules — the CheerpX / .NET jiterpreter pattern [cited: 7,8]). The strongest
argument against a HotSpot-class compiler of our own on top of TeaVM is that on Wasm the engine **is** the
optimizing tier: we cannot generate machine code, the engine already speculates, and a second speculative tier
above it pays twice for profiling, guards and deopt; the measured gap (geomean 2.95× of JVM over the 8 Stage-1
workloads [computed]) is of the size the best Wasm backends in an independent 2025 study still show against
native (≈1.4× best, >8× worst [cited: 10]), and part of it is the engine's, not ours.

---

## 1. Method

- Web sources: primary where available (v8.dev, web.dev, graalvm.org, github READMEs, release notes, papers).
  Where only a search summary was available, the claim is tagged with the URL the summary came from and worded
  no stronger than that source.
- Local: TeaVM 0.14.1 sources at `/home/user/w/teavm-spike/smoke/srcjar/core/org/teavm/` (paths below are
  relative to that), the team's existing survey `docs/clojure-runtime/multi-bodied/JVM-BODY-SURVEY.md`, and the
  Stage-1 bench numbers given in the brief.
- GitHub API activity dates (last push, archived flag) could **not** be read: the session proxy refuses
  `api.github.com/repos/*` for repositories not attached to this session [ran it: curl returned "GitHub access to
  this repository is not enabled for this session"]. Activity is therefore stated only from release notes or
  pages that show dates, and otherwise marked "not measured".

## 2. The landscape at a glance

| Project | Input | Output | Optimizer | Run-time code loading | License | State (Nov 2026) |
|---|---|---|---|---|---|---|
| J2CL / J2Wasm (Google) | Java **source** | JS (Closure) or Wasm GC | own passes + Binaryen, ~6 rounds, closed world | none; no reflection | Apache-2.0 | "fully working but … work-in-progress", "alpha" for outside use, Bazel only [cited: 2] |
| GraalVM Web Image | JVM bytecode (native-image) | Wasm GC + JS launcher | Graal compiler, closed world, points-to analysis | none (closed world) | `web-image/` GPL 2 (no Classpath Exception); compiler GPL 2+CE [cited: 15] | experimental; needs Oracle GraalVM 25.1+ and Binaryen ≥119; no threads, no WASI [cited: 3,16] |
| CheerpJ 4/5 | JVM bytecode, unmodified jars | interpreter (C++→Wasm) + JIT **to JS**; WasmGC engine opt-in | own JIT: inlining, devirtualization | yes (full OpenJDK class library) | proprietary; free tier CDN-only; self-host paid [cited: 5,17] | v5 2026-11-02 per team survey [read in doc: JVM-BODY-SURVEY.md:76] |
| TeaVM | JVM bytecode | JS, Wasm GC, C | own SSA passes (inlining, devirtualization, GVN, LICM, scalar replacement) | none; whole program only | Apache-2.0 | 0.16.0 released 02 Oct (year not shown; after 0.15.0 of 14 Jun) [cited: 18] |
| Bytecoder | JVM bytecode | JS, Wasm (own emitter), OpenCL | "optimizer stages" over own IR | not mentioned | Apache-2.0 | Java 8–20; activity not measured [cited: 19] |
| JWebAssembly | JVM bytecode | Wasm | none described | no; reflection "planned for 3.0" | Apache-2.0 | milestone-1 RC; GC via JS polyfill [cited: 20] |
| Doppio | JVM bytecode | interpreter in JS | none | yes | MIT | 2014 research; 24–42× slower than a native JVM on CPU benchmarks [cited: 21] |
| JavaBox | OpenJDK Zero interpreter via Emscripten | linear-memory Wasm | interpreter only | yes (URLClassLoader) | MIT + OpenJDK GPL2+CE | hobby; measured 1304–5364 ms on our bench (brief) [read in doc: JVM-BODY-SURVEY.md:78] |
| Kotlin/Wasm | Kotlin IR | Wasm GC | own + Binaryen on by default since 2.0.0-Beta5 | none | Apache-2.0 | Beta since Kotlin 2.2.20 (Sep 2025) [cited: 11] |
| dart2wasm | Dart kernel IR | Wasm GC | Type Flow Analysis + Binaryen | none (AOT) | BSD-3 | ships in the Dart SDK [cited: 10,12] |
| Scala.js-wasm | Scala.js IR | Wasm GC | Scala.js linker / incremental optimizer | none | Apache-2.0 | experimental since 1.17 (Sep 2024); 15% faster than its JS output geomean by 1.19 [cited: 13] |
| Guile Hoot | Scheme | Wasm GC (+tail calls) | Guile's compiler | **yes**: `(hoot eval)` interpreter in Wasm, REPL in 0.8 [cited: 22] | LGPL/Apache (not checked) | active |
| jank | Clojure source | C++ (JIT via Clang/LLVM) and LLVM IR | own Clojure-level SSA IR (May 2026) | yes (native JIT) | MPL-2.0 | alpha (Jan 2026) [cited: 23,24] |
| ClojureDart | Clojure source | Dart source | Dart compilers | REPL beta via Dart hot reload | EPL-1.0 (file in repo) | "production-ready" per README [cited: 25] |
| Clojerl | Clojure source | BEAM | BEAM JIT | yes | Apache-2.0 (not checked) | experimental; activity not measured [cited: 26] |
| SCI / babashka | Clojure source at run time | interpreter (on JVM, native-image, JS) | none | yes (that is its job) | EPL-1.0 | active; operator: "no sci yet" |
| jolt / champaca | Clojure → Chez; JVM bytecode → Chez | native Chez | Chez | yes | (team's own) | measured in brief: jolt geomean 1.29× JVM; champaca 6.5–139× slower |
| Espresso | JVM bytecode | Truffle interpreter + Graal PE JIT; embeddable in native image | Truffle/Graal | yes | GPL 2 | peak "several times lower" than HotSpot (early reports) [cited: 27] |

---

## 3. Java and JVM-language compilers to Wasm

### 3.1 Google J2CL / J2Wasm

**Approach.** J2CL is a transpiler from Java to Closure-style JavaScript; its Wasm backend (often called J2Wasm)
targets Wasm GC [cited: 2]. Its front end reads Java source (it is a "transpiler from Java"), not bytecode
[cited: 2]; to feed it Clojure we would need a bytecode→Java decompiler step [inference]. The README calls the Wasm
support "fully working but should be considered as work-in-progress", says J2CL is "not an official Google
product" and is "in 'alpha' release for developer preview", and the build is Bazel-only with no Windows support
[cited: 2]. License Apache-2.0 [cited: 2].

**Optimization.** The heavy lifting is Binaryen. The Binaryen GC Optimization Guidebook notes "J2Wasm uses 6 or so"
rounds of the optimization pipeline [cited: 1]. The closed-world flags matter: `--closed-world` enables "several
more important passes", `--gufa` (whole-program flow analysis, requires closed world) "can find when a location
must contain a constant, which can lead to devirtualization", and the guidebook recommends
`--type-ssa -O3 -O3 --type-merging -O3` and `--type-finalizing` last [cited: 1]. The guidebook explicitly names
J2Wasm's vtables as the case where a field written with one value lets reads be inferred program-wide, which is
how vtable calls become direct [cited: 1, via search summary].

**Performance.** The Google Sheets calc worker went Java (server) → GWT → J2CL JS → WasmGC [cited: 9]. Numbers,
all vendor-reported: JS engine was "over three times slower" than the Java server; the first WasmGC build was
"roughly two times slower than JavaScript"; speculative inlining + devirtualization "sped up calculation time by
roughly 40% in Chrome"; switching regex from re2j-compiled-to-Wasm to the browser `RegExp` gave "nearly a 100
times speedup of regular expression operations"; final WasmGC is "approximately twice as fast as JavaScript"
[cited: 9]. Read together: final WasmGC ≈ JS/2 and JS ≈ 3× Java server, so final WasmGC is roughly 1.5× the Java
server [inference: chaining two vendor ratios measured on different workloads at different times — indicative only].

**Dynamic class loading.** None. J2CL "does not support any of `java.lang.reflect.*` or any kind of runtime class,
object introspection", explicitly because reflection "hinders global dead code removal"; no array bounds checks;
`float` computed as `double` [cited: 28 (docs/limitations.md, fetched raw)].

**Can we use it?** Not as our compiler: wrong input (source, not bytecode), no run-time classes, Bazel-only, alpha
for outsiders [cited: 2, 28; inference for the conclusion]. **What to borrow:** (a) the Binaryen pipeline recipe
(closed world, GUFA, TypeSSA/TypeMerging, multiple rounds) — directly applicable to TeaVM's output, which Stage 1
already runs `wasm-opt -O2` over; (b) the Sheets lessons: strings and regex belong to the host, not to compiled
Java; replace JS-shaped data structures with portable ones [cited: 9]; (c) J2CL's JRE emulation in `jre/java/`
(Apache-2.0) as a source of stub implementations [cited: 28].

### 3.2 GraalVM Web Image (native-image `--tool:svm-wasm`)

**Approach.** Native Image's closed-world AOT (points-to analysis, heap snapshotting into a data section) with a
backend that emits Wasm GC plus a JS launcher [cited: 3, 16]. Requirements: Oracle GraalVM 25.1 or later,
Binaryen ≥ 119 for `wasm-as`; Node < 25 needs `--experimental-wasm-exnref` [cited: 3]. The docs call it "early and
experimental" and say "You cannot run *.wasm directly in Wasm runtimes because the generated module depends on
JavaScript-provided imports" (team survey quoted the same) [cited: 3; read in doc: JVM-BODY-SURVEY.md:131-139].
The Jfokus 2026 deck (Oracle): "Graal compiler targets WasmGC in a JavaScript embedding", "helloworld program
~1MB in size, before wasm-opt or compression", "Support for threading, networking, graphics, and others are still
missing", "Not targeting the Component Model and System Interface (WASI) yet", "Developed as part of the
open-source GraalVM Community Edition" [ran it: `pdftotext` on the deck; cited: 16].

**Performance vs JVM.** No published number found [cited: 3, 16 — neither contains one].

**Dynamic class loading.** None: closed world [cited: 3; read in doc: TEAVM-PLAN.md:147 notes native-image has
"the same no-`defineClass` limit"]. The Graal-family answer to dynamic code inside a native image is
**Espresso** (a JVM on Truffle, embeddable as "guest Java"), whose peak was reported "several times lower" than
HotSpot JIT in early releases [cited: 27]; I found no evidence Espresso runs inside Web Image [inference: not
claimed anywhere I read].

**License.** In `oracle/graal`, the README's table lists "Espresso, Ideal Graph Visualizer, Web Image" under
**GPL 2** and "GraalVM Compiler, SubstrateVM, Tools, VM" under **GPL 2 with Classpath Exception**; Truffle and SDK
are UPL [cited: 15]. Oracle GraalVM binaries ship under the GFTC, which Oracle's FAQ says permits free production
use and covers native-image output [cited: 29]. Whether CE builds include `svm-wasm` I could not confirm: the docs
require Oracle GraalVM 25.1+, while the deck says it is developed in CE [cited: 3, 16].

**Could Graal IR be our optimizer?** Graal's compiler is the closest open-source thing to "HotSpot-class" written
in Java (sea-of-nodes, speculative, partial escape analysis) [inference from general knowledge; see report 02 for
cited detail]. Three obstacles: (1) Web Image is closed world — the same wall TeaVM hits for run-time classes;
(2) Web Image itself is GPL 2 *without* the Classpath Exception, so forking it into our runtime is a licensing
decision, not a technical one [cited: 15]; (3) running Graal as a run-time JIT inside our Wasm program would mean
compiling Graal (≈ a large Java program that itself uses reflection and Unsafe) with TeaVM or Web Image — no one
has done it and I have no size or feasibility evidence [inference]. **Verdict:** a reference implementation to read
(phases, speculation log, deopt metadata design), and a candidate *offline* optimizer only if the operator accepts
GPL 2 for that tool; not a component to embed.

### 3.3 CheerpJ (Leaning Technologies)

**Approach.** A real JVM: interpreter + JIT in two tiers. "Bytecode starts in an interpreter, which also counts how
often each part of the code runs"; "Code that runs often is compiled to JavaScript by a JIT compiler while the
application runs"; the JIT inlines and devirtualizes [cited: 5]. The JVM itself is C++ compiled to Wasm with
Cheerp; OpenJDK natives are compiled to Wasm [cited: 5, 6]. "Java objects are ordinary JavaScript objects,
garbage-collected by the browser"; an experimental Wasm GC engine is behind a `wasmGC` option [cited: 5].
"Java threads are scheduled by CheerpJ and take turns on one browser thread" [cited: 5]. CheerpJ 5 (2026-11-02,
Java 21/25, WasmGC opt-in) per the team survey [read in doc: JVM-BODY-SURVEY.md:76].

**Performance vs JVM.** No vendor number found [cited: 5 — none given].

**Dynamic classes.** Yes — it is a JVM [cited: 5; read in doc: JVM-BODY-SURVEY.md:91-100].

**License.** Proprietary; free Community tier for non-commercial open source via the CDN; self-hosting is paid
(£5,000/yr add-on to the Small Business tier on the current page; older pages conflict) [cited: 17].

**What we learn.** The tier shape (interpreter that profiles → JIT for hot code, run-time devirtualization) is
the standard answer for dynamic JVM code in a sandbox. Its JIT emits **JS**, letting V8 do the machine-code work —
the same delegation we would make with Wasm. **Not adoptable** (license, browser-only, cooperative single thread
conflicts with cohost/Eve threading) [cited: 5, 17; inference].

### 3.4 TeaVM (our base)

**Approach.** Whole-program AOT from bytecode, own SSA IR, backends JS / Wasm GC / C [read in source:
`backend/{javascript,wasm,c}`; `backend/wasm/WasmGCTarget.java:103`, `backend/c/CTarget.java:159`,
`backend/javascript/JavaScriptTarget.java:117`]. Optimization passes in `model/optimization/`: `Inlining`,
`DefaultInliningStrategy` (complexity and depth thresholds, lines 32–33, 97, 108), `Devirtualization`,
`GlobalValueNumbering`, `LoopInvariantMotion`, `LoopInversion`, `ScalarReplacement`, `RedundantNullCheckElimination`,
`ClassInitElimination` among others [read in source: `model/optimization/`, ls]. Devirtualization fires only
when the dependency analysis yields exactly one implementation (`Devirtualization.java:107-108`) [read in source] —
which is why, under the fast class-hierarchy analysis Stage 1 is forced to use (precise analysis ran out of 11–12
GB per the brief), almost nothing over `IFn` devirtualizes [inference consistent with the brief's ADVANCED≈SIMPLE
observation]. Incremental-build machinery exists in `cache/` (`DiskProgramCache`, `IncrementalDependencyProvider`,
…) [read in source: `cache/`, ls] — relevant to a pre-compile/pre-cache step.

**Releases.** 0.14.0 (02 May): Wasm GC modules can dynamically link with Emscripten modules; reflection refactor;
**"The old non-GC WebAssembly backend and the WASI backend were removed"** [cited: 18b]. 0.15.0 (14 Jun): Java 17
to run TeaVM, reflection selection API, `Proxy`, flat instruction form, `try_table` [cited: 18c]. 0.16.0 (02 Oct):
Wasm GC invalid-module fixes (array/nullable inference, coroutines), `Math.min/max` intrinsics [cited: 18].

**Correction to a team doc.** `JVM-BODY-SURVEY.md:79,107,148` says TeaVM's "WASI target now upstream, runs under
wasmtime". The 0.14.0 release notes say the WASI backend was **removed**, and the 0.14.1 sources we build with have
only `CTarget`, `JavaScriptTarget` and `WasmGCTarget` and no WASI target class [cited: 18b; read in source: grep
for `class Wasi`/`WASI` found only `backend/wasm/wasm-runtime.c`]. Discriminator: release notes + the class list at
our pin. The survey's claim should be treated as stale until someone shows a WASI target at a named TeaVM version.

**Perf vs JVM (ours).** From the brief's table, TeaVM-Wasm-GC/JVM ratios: reduce+map 6.26, vector conj 2.68,
hash-map assoc 3.66, fib 2.16, str+interpose 5.65, sort 3.46, lazy filter 1.71, atom swap! 1.29; geomean **2.95×**
[computed]. Native jolt/JVM geomean over the same 8: **1.29×** [computed].

### 3.5 Bytecoder, JWebAssembly, Doppio

- **Bytecoder**: bytecode → own IR → "optimizer stages" → JS / Wasm / OpenCL; Java 8–20 on an OpenJDK 20
  classlib; Apache-2.0 [cited: 19]. Its manual says it emits Wasm binaries itself (no wabt/binaryen) using the GC
  and exception-handling proposals [cited: 19b, search summary]. Nothing on run-time classes. Nothing to adopt that
  TeaVM does not already give us [inference].
- **JWebAssembly**: milestone-1 "feature complete" RC; memory via "a polyfill on JavaScript side"; reflection
  planned for 3.0; Apache-2.0 [cited: 20]. Not a candidate.
- **Doppio** (PLDI 2014): a JVM interpreter in JS; "between 24X and 42X slower" than a native JVM on CPU-intensive
  benchmarks in Chrome; the tech report says 11–60× (geomean 29×) slower than **HotSpot's interpreter** [cited: 21].
  Lesson: a pure interpreter on a JS/Wasm host lands one to two orders of magnitude off — matching our JavaBox
  numbers (roughly 46–444× off JVM in the brief's table [computed: 1413.0/7.6 … 620.1/1.4]) — so run-time classes
  must not live in an interpreter on any hot path.

### 3.6 Other managed languages on Wasm GC

- **Kotlin/Wasm**: Beta in Kotlin 2.2.20 (Sep 2025); Binaryen on by default in production builds since 2.0.0-Beta5,
  and it is the main build-time cost (one user: production executable task >7 min) [cited: 11]. No credible
  JVM-vs-Wasm number found; JetBrains' 2023 claim was Compose on Wasm "comparable" to JVM [cited: 11b, search
  summary]. Lesson: Binaryen time scales with module size — budget it in the pre-compile step [inference].
- **dart2wasm**: AOT with whole-program Type Flow Analysis ("requires every reachable function to be
  pre-compiled") [cited: 12, search summary]. The Serrano & Findler MPLR 2025 study measured Dart 3.8.2 Wasm vs
  native on shootout benchmarks: wide variation; "fib executes almost 2x faster than the native backend"; bigint
  benchmarks much slower [ran it: pdftotext; cited: 10].
- **Scala.js-wasm**: experimental since 1.17.0 (2024-09-28); by 1.19.0 "the WebAssembly output is faster than the
  JavaScript output", "geomean of the running time is 15% lower", but "the JavaScript output is probably still
  faster" for interop-heavy code [cited: 13]. More important for us is Scala.js's **incremental whole-program
  optimizer** (Doeraene & Schlatter, OOPSLA 2016): it keeps state between runs and re-optimizes only what a change
  invalidates, reporting incremental runs "10 to 100 times faster than batch runs", and parallelizes [cited: 14].
  This is the closest published design to "frozen optimized base + new classes arriving later": a dependency
  graph from inlining/devirtualization decisions to the facts they assumed, invalidated on change [inference about
  applicability].
- **Guile Hoot**: Scheme → Wasm GC with an **in-Wasm interpreter for `eval`** (`(hoot eval)`, since 0.5) and a
  REPL (0.8); including the runtime module system and expander raised one build from 1.2 MB to 6.6 MB [cited: 22].
  In MPLR 2025, Hoot 0.6 vs native Guile ranged "about 1.2× to about 25×", with 5 of 21 benchmarks failing
  [cited: 10]. Lesson: a dynamic language on Wasm GC *can* carry its own eval in-module, at a size and speed cost.
- **The MPLR 2025 snapshot** (Serrano & Findler, Node 24.4.1/V8, Threadripper PRO): six managed-language Wasm
  backends vs their native compilers; "the best ones being, on average, about 1.4× slower than the native backend
  and the worst ones seeing average slowdowns of more than 8×"; "It is not uncommon to observe a penalty ranging from
  4× to 10× or even more"; only half ran every benchmark; the authors list missing stack switching, linking, threads
  and JSPI as the platform gaps [ran it: pdftotext; cited: 10]. **Java/Kotlin/J2Wasm/TeaVM were not in the study**
  [cited: 10, language list]. Our 2.95× vs a warm HotSpot sits inside that band [computed; inference for the
  comparison, since HotSpot ≠ "native backend"].

---

## 4. Run-time code generation and speculation on Wasm

| System | What it does at run time | Evidence |
|---|---|---|
| **V8 (Chrome M137+, Node with that V8)** | Liftoff records call targets per call site (mono/poly ≤4/mega); TurboFan inlines up to 4 targets behind guards; deopt back into Liftoff mid-function. Covers `call`, `call_ref`, `call_indirect`, tail variants. Dart micro-benchmarks: inlining alone 1.19×, with deopts **1.59×** average; richards ~2%, SQLite ~1%, Dart Flute ~8%; Sheets calc engine "up to 7%" from deopts | [cited: 4] |
| **CheerpX** | x86 interpreter + JIT that "generates new WebAssembly modules on the fly from hot x86 code"; one Wasm function per hot entry region; indirect calls "may be devirtualized using runtime information"; the JIT is itself Wasm | [cited: 7, vendor] |
| **.NET jiterpreter** (Blazor, .NET 8+) | Mono IL interpreter compiles hot *traces* of opcodes into Wasm functions at run time and patches the interpreter to jump into them; "isn't a full JIT" | [cited: 8] |
| **weval** (Fallin & Bernstein, PLDI 2025) | AOT partial evaluation of an interpreter written in Wasm, producing compiled code per guest function without a run-time JIT; 2.17× on SpiderMonkey, 1.84× on PUC-Rio Lua per a review; README says 3–5× over the generic interpreter for SpiderMonkey | [cited: 30, partly via search summary] |
| **Wizard** (Titzer, CGO 2024) | research Wasm engine: in-place interpreter + single-pass compiler sharing frames; instrumentation through the engine's deopt | [cited: 31] |
| **Hoot** | in-module interpreter for run-time `eval` | [cited: 22] |
| **TeaVM E1/E2 (ours)** | late-linking a separately compiled Wasm module into a running Wasm GC program works; 0.67 s per class | [read in doc: brief, TEAVM-E1-E2.md; TEAVM-SPIKE-REPORTS.md:156-166] |

What this means for scoping [inference]:

1. **The speculative tier already exists, below us.** V8 does exactly the "TurboFan-style" type-feedback inlining
   and deopt the operator named, for Wasm, today [cited: 4]. Our compiler's job is to emit code that V8's feedback
   can see: monomorphic-able `call_ref` sites, precise GC types, no needless casts. A second speculative layer of
   our own (profile in our runtime → regenerate Wasm with guards → our own deopt) is only worth building where V8
   cannot see the opportunity: Clojure-level facts such as "this Var's root has not changed", "this keyword lookup
   always hits a record field", "this `+` always sees longs". Those are semantic, not call-target, speculations.
2. **Run-time code = interpreter + module emission.** Every shipped system that runs new code in a Wasm sandbox
   does it with an interpreter tier plus fresh modules for hot code (CheerpJ to JS, CheerpX and jiterpreter to Wasm)
   [cited: 5,7,8]. Our 3a (one-class compile against a frozen base) is the "module emission" half; 3b (interpret
   run-time classes) is the interpreter half. Prior art says build **both**, tiered, not one or the other.
3. **AOT partial evaluation is a real alternative to a JIT on Wasm** (weval) [cited: 30]. Relevant if we ever
   want an interpreter for run-time classes that can be specialized ahead of time, but its unit is "interpreter +
   known bytecode", which fits the pre-compile/pre-cache step better than true run-time `eval`.

---

## 5. Clojure-native compilers

### 5.1 jank (Clojure on LLVM, C++ runtime)

- Clojure dialect "on LLVM with C++ interop", MPL-2.0, alpha [cited: 24]; alpha switched on in Jan 2026 per
  secondary reporting [cited: 23b, search summary]. C++ interop JIT-compiles C++ with Clang/LLVM [cited: 23b].
- **May 2026: own Clojure-level SSA IR.** Instructions such as `:var-deref`, `:dynamic-call`, `:named-recursion`,
  `:truthy`, `:branch`, `:cpp/call`; Vars and constants lifted to module level; C++ codegen now from the IR. Design
  and implementation including codegen rework took "about six weeks". No optimization passes run on the IR yet;
  inlining happens in analysis from `:inline`/`:inline-arities` metadata [cited: 23].
- **Fib 35 (Threadripper 2950X, OpenJDK 21, Clojure 1.12.4):** JVM ≈ 200 ms (criterium); jank went 5,522 → 2,309
  (arithmetic inlining) → 2,247 (fewer IR instructions) → 1,400 (`nil` access) → **282 (pointer tagging)** →
  **114 ms** (always-inline arithmetic) [cited: 23]. The book still warns jank can be "2x or even 10x slower than
  Clojure JVM" depending on benchmark [cited: 23b, search summary].
- **Lessons for us:** (a) the biggest single win was removing boxing of small integers (5× from pointer tagging)
  — on Wasm GC the equivalent is `i31ref` or unboxed `i64` paths for long arithmetic [inference; see report 03/05];
  (b) a Clojure-level IR is a weeks-scale job for one experienced author, not a years-scale one [cited: 23, "about
  six weeks"]; (c) the post is silent on Var redefinition after inlining (no deopt story) [cited: 23] — that is the
  part we must design, because cohost's REPL and run-time `def` are real.

### 5.2 ClojureDart

Compiles Clojure to Dart, then uses Dart's compilers; REPL is beta and "relies on the Dart hot reload mechanism";
EPL file in repo; "production-ready" by its own README; no performance claims [cited: 25]. Lesson: hosting Clojure
on a closed-world AOT target makes the REPL ride the host's hot-reload, not a Clojure `eval` [inference]. Dart's
AOT TFA is the whole-program analysis that makes this fast [cited: 12].

### 5.3 Clojerl (Clojure on BEAM)

Experimental; the 2020 Erlang Workshop paper found basic expressions faster than Clojure-JVM but complex ones
needing optimization; the author said transducers ran "an order of magnitude slower" than the JVM; last activity
seen 2023 by an aggregator [cited: 26, search summary]. Lesson: Clojure's performance profile depends on the host's
mutable-local and dispatch costs, not on the language [inference].

### 5.4 SCI / babashka on GraalVM native-image

SCI is an interpreter that runs on JVM, native-image and JS; its author's own deck says performance is "not as good
as compiled Clojure or a Truffle interpreter, but good enough for typical bash-like scripts", sweet spot "< 5
seconds" [cited: 32, search summary]. Babashka is the existence proof that a closed-world AOT image (native-image)
plus an interpreter for user code is shippable for Clojure [cited: 32]. Operator ruling "no sci yet" stands; the
architecture lesson (AOT core + interpreted user code) is the same as option 3b.

### 5.5 jolt (Chez) and champaca (JVM bytecode → Chez)

From the brief: native jolt geomean 1.29× JVM over the 8 workloads (beats JVM on fib 0.9 vs 7.6 ms), champaca
6.5–139× slower than JVM on the same AOT bytecode [computed; brief]. Lesson: translating JVM bytecode through a
foreign optimizer without JVM-shaped type info loses badly; compiling Clojure semantics directly (jolt) wins — the
same lesson as jank [inference].

---

## 6. Cross-cutting lessons

1. **Binaryen closed-world is the proven optimizer for Wasm GC producers.** J2Wasm, Kotlin/Wasm, Web Image
   (Binaryen required), dart2wasm all lean on it [cited: 1,3,11]. Sheets' devirtualization + speculative inlining
   was worth ~40% [cited: 9]. Our Stage 1 uses `wasm-opt -O2` only [brief]; GUFA/TypeSSA/closed-world are untried
   [inference: not in build.sh per the brief — worth a measured trial].
2. **Closed world conflicts with run-time classes — everyone picks closed world.** J2CL forbids reflection to keep
   dead-code removal [cited: 28]; Web Image and dart2wasm are AOT-only [cited: 3,12]. We need both: a closed-world
   optimized base and an open extension path. Scala.js's incremental optimizer is the published design for
   re-optimizing under change [cited: 14]; the late-link spike shows the open path works mechanically [read in
   doc: TEAVM-E1-E2.md via brief]. The tension: Binaryen's closed-world type rewrites (TypeSSA, TypeMerging,
   field removal) change the GC types a late-linked module must match [inference — needs a measurement: run
   `--closed-world` on the base, then try linking an E1-style class module against it].
3. **Host-native strings and regex.** 100× regex from using the host engine [cited: 9]. Clojure is string-heavy
   (str+interpose is our 5.65× row [computed]).
4. **Unboxing small integers dominates arithmetic.** jank's 5× from pointer tagging [cited: 23].
5. **Interpreters are 1–2 orders of magnitude slow.** Doppio, JavaBox, SCI [cited: 21, 32; brief]. Any interpreted
   tier must tier up quickly.
6. **Engine speculation is real and improving**, and helps managed-language producers most [cited: 4].

---

## 7. Build vs adopt vs borrow, per compiler component

| Component | Adopt | Borrow (ideas or code) | Build | Recommendation and basis |
|---|---|---|---|---|
| Bytecode front end (class parsing, SSA construction) | **TeaVM** (works on all of clojure.core today; Apache-2.0) | Bytecoder IR (Apache-2.0) | — | Adopt TeaVM [brief: Stage 1; read in source: `model/`]. J2CL/Kotlin/Dart/Scala.js cannot read bytecode [cited: 2,11,12,13]. |
| Clojure-semantics IR (Vars, IFn arities, keywords, protocols, boxing) | — | jank's IR shape (`:var-deref`, `:dynamic-call`, lifted vars) [cited: 23] | **Build** | Nobody has one that targets Wasm or the JVM-bytecode path; jank's took ~6 weeks for one author [cited: 23]. Our effort: unknown until a design doc names the op set and we prototype 2–3 passes. |
| Whole-program analysis for the frozen base | — | Dart TFA; Binaryen GUFA; Graal points-to (reading only) | **Build** a Clojure-aware, memory-bounded analysis | TeaVM precise analysis OOMs on clojure.core (11–12 GB, brief). Effort unknown until we measure GUFA's memory/time on our 13 MB module. |
| Devirtualization / inlining of `IFn` calls (AOT) | **Binaryen** `--closed-world --gufa`, TypeSSA/TypeMerging | J2Wasm's ~6-round pipeline [cited: 1] | small glue | Adopt first; it is a flag change to measure. Speedup unknown until measured on the 8 workloads. |
| Speculative inlining + deopt on call targets | **V8 (M137+)** does it for `call_ref`/`call_indirect` [cited: 4] | — | — | Adopt (free). Check Node 22's V8 version has it — unknown until printed; report 03 covers engine versions. |
| Clojure-level speculation (Var-root stability, numeric type, keyword→field) | — | HotSpot dependency/deopt design; Graal speculation log; Scala.js invalidation graph [cited: 14] | **Build** | Unique to us; needs a deopt mechanism we own (re-link a guarded module and swap the Var's fn). Effort unknown until the Var-invalidation design exists. |
| Run-time classes (fn/deftype/eval at run time) | — | CheerpX / jiterpreter tiering [cited: 7,8]; Hoot's in-module eval [cited: 22]; TeaVM E1/E2 late link | **Build** (3a + 3b tiered) | Prior art says interpreter + module emission together. 0.67 s/class (brief) is too slow for every `fn`; an interpreter tier covers cold code. |
| Wasm GC code emission | **TeaVM `WasmGCTarget`** | — | fork fixes (we already shadow 7 classes) | Adopt [read in source: `backend/wasm/WasmGCTarget.java:103`; brief]. |
| Post-link optimizer | **Binaryen** (`wasm-opt`) | — | — | Adopt; mandatory per every peer [cited: 1,3,11]. |
| Class library / JDK surface | TeaVM classlib + our 41 stubs | J2CL `jre/java` emulation (Apache-2.0) [cited: 28]; Graal substitutions (GPL2+CE — read only) | small stubs | Adopt + borrow. |
| Strings / regex | host JS strings & `RegExp` via imports | Sheets lesson [cited: 9]; TeaVM 0.11 moved `String` to a native JS string field [cited: 18d] | glue | Borrow. Speedup unknown until str/regex workloads are measured with host strings. |
| GC | Wasm GC (engine) | — | — | Adopt. How Eve's memory law applies to engine-GC'd JVM objects vs Eve's slab is a ruling question for report 06, not prior art. |
| Threads | — | CheerpJ's single-thread scheduling is the anti-pattern for us [cited: 5] | from cohost/Eve (operator ruling) | Not prior-art territory; standing ruling: cohost/Eve provide threads. |
| Pre-compile / pre-cache start-up | TeaVM `cache/` (DiskProgramCache etc.) | Native-image heap snapshot (image heap in data section) [cited: 16]; weval AOT specialization [cited: 30] | **Build** heap/ns-init snapshot | Our ns init is ~230 ms (brief); a heap snapshot is how Web Image avoids it [cited: 16]. |
| Profiler / feedback store | — | V8 feedback vectors design [cited: 4] | **Build** (persist profiles into Eve) | No prior art persists feedback across processes in a Wasm sandbox that I found. |

---

## 8. The strongest argument AGAINST building our own optimizing compiler on TeaVM

On Wasm, **the engine is the optimizing compiler, and it already does the "TurboFan-style" part.** We cannot emit
machine code, cannot patch code in place, cannot read hardware counters, and every Wasm module we emit is
recompiled by V8's Liftoff and TurboFan anyway. V8 already profiles call targets per site, inlines up to four with
guards, and deopts back to the baseline tier — shipped, for Wasm GC producers exactly like ours [cited: 4]. A
"HotSpot-class" tier of our own would add a second profiler, a second set of guards, and a second deopt mechanism
on top of V8's, each costing run time and module-emission latency (0.67 s per class today [brief]), to win back a
gap whose size is ordinary for managed languages on Wasm: our 2.95× geomean vs warm HotSpot [computed] sits between
the best (~1.4×) and typical (4–10×) penalties an independent 2025 study measured for six managed-language Wasm
backends vs their native compilers [cited: 10]. Meanwhile the peers that reached "about twice as fast as JS" did
it with closed-world Binaryen passes, host strings/regex, and engine speculation — not with their own JIT [cited:
9,1,4]. And TeaVM is the weakest analysis substrate of the options: its precise analysis does not fit clojure.core in
11–12 GB [brief], its devirtualizer needs a single proven implementation [read in source:
`model/optimization/Devirtualization.java:107-108`], and its own release cadence is spent on correctness of the
Wasm GC backend (0.16.0 fixes invalid modules) [cited: 18]. The cheaper bet is: Binaryen closed-world on the
frozen base, a Clojure-level IR that removes boxing and Var indirection *before* bytecode-level analysis (the jank
and jolt lesson [cited: 23; computed]), and a tiered run-time class path — and to measure how much of the remaining
gap is left before building any speculative tier of our own.

The counter-argument, for balance [inference]: V8 cannot speculate on Clojure semantics (Var roots, numeric
contagion, keyword lookups on records) because it never sees them as such — only as loads, casts and `call_ref`s.
Those speculations need a compiler that knows Clojure, and TeaVM's bytecode IR is a reasonable place to hang them
because it already parses everything clojure.core emits. That justifies a Clojure-aware optimizer; it does not by
itself justify a HotSpot-class general JIT.

---

## 9. Open items for the lead (measurable, not operator questions)

- Run `wasm-opt --closed-world --type-ssa -O3 --gufa -O3 --type-merging -O3 --type-finalizing` on the Stage-1
  module and re-bench the 8 workloads; record memory/time of the pass (J2Wasm recipe, [cited: 1]).
- Print the V8 version under the Node we bench with and confirm it is ≥ the M137-equivalent that has Wasm deopts
  [cited: 4] (report 03 may already have this).
- After closed-world Binaryen, re-run the TEAVM-E1-E2 late-link test to see whether type rewriting breaks linking
  of a new class module against the base [inference §6.2].
- Fix the stale TeaVM-WASI claim in `JVM-BODY-SURVEY.md` (§3.4 above) — the lead owns that doc.

---

## Sources

1. Binaryen wiki, "GC Optimization Guidebook" — https://github.com/WebAssembly/binaryen/wiki/GC-Optimization-Guidebook
2. google/j2cl README — https://github.com/google/j2cl
3. GraalVM Web Image reference manual (25.2 dev) — https://www.graalvm.org/dev/reference-manual/web-image/
4. V8 blog, "Speculative Optimizations for WebAssembly using Deopts and Inlining" — https://v8.dev/blog/wasm-speculative-optimizations
5. CheerpJ docs, "How does CheerpJ work?" — https://cheerpj.com/docs/explanation/architecture
6. CheerpJ 3.0 deep dive — https://labs.leaningtech.com/blog/cheerpj-3-deep-dive
7. CheerpX — https://labs.leaningtech.com/cheerpx ; https://medium.com/leaningtech/cheerpx-using-webassembly-to-run-any-programming-language-in-the-browser-3306e1b68f06
8. dotnet/runtime jiterpreter design doc — https://github.com/dotnet/runtime/blob/main/docs/design/mono/jiterpreter.md ; .NET 8 Preview 2 — https://www.infoq.com/news/2023/03/asp-net-core-8-p2/
9. web.dev, "Why Google Sheets ported its calculation worker from JavaScript to WasmGC" — https://web.dev/case-studies/google-sheets-wasmgc
10. Serrano & Findler, "A Snapshot of the Performance of Wasm Backends for Managed Languages", MPLR 2025 — https://users.cs.northwestern.edu/~robby/pubs/papers/mplr2025-sf.pdf
11. Kotlin 2.2.20 / Kotlin/Wasm Beta — https://www.infoworld.com/article/4056077/kotlin-2-2-20-boosts-webassembly-support.html ; Binaryen in Kotlin builds — https://slack-chats.kotlinlang.org/t/28964225/extremely-slow-compilation-9min-for-kotlin-wasm-project-on-c ; (11b) Kotlin/Wasm overview — https://kotlinlang.org/docs/wasm-overview.html
12. Dart compilers (TFA) — https://filipchabik.ghost.is/dart-compilers ; https://dart.googlesource.com/sdk/+/66d3eedb33d80273385bcba9aeaf988c07f3ef3f
13. Scala.js 1.17.0 — https://scala-js.org/news/2024/09/28/announcing-scalajs-1.17.0 ; Scala.js 1.19.0 — http://www.scala-js.org/news/2025/04/21/announcing-scalajs-1.19.0/ ; Wasm backend docs — https://scala-js.org/doc/project/webassembly.html
14. Doeraene & Schlatter, "Parallel Incremental Whole-Program Optimizations for Scala.js", OOPSLA 2016 — https://lampwww.epfl.ch/~doeraene/publications/oopsla16-incremental-optimizer.pdf
15. oracle/graal README, licensing table — https://github.com/oracle/graal
16. Shaun Smith (Oracle), "GraalVM + Wasm: Fast, Efficient, Portable Apps", Jfokus 2026 — https://www.jfokus.se/jfokus26-preso/Graalvm-Wasm-Fast-Efficient-Portable-Apps.pdf
17. CheerpJ licensing — https://cheerpj.com/licensing/
18. TeaVM releases — https://github.com/konsoletyper/teavm/releases ; (18b) 0.14.0 notes — https://teavm.org/docs/release-notes/0.14.0.html ; (18c) 0.15.0 — https://newreleases.io/project/github/konsoletyper/teavm/release/0.15.0 ; (18d) 0.11.0 — https://teavm.org/docs/release-notes/0.11.0.html
19. Bytecoder — https://github.com/mirkosertic/Bytecoder ; (19b) manual — https://mirkosertic.github.io/Bytecoder/
20. JWebAssembly — https://github.com/i-net-software/JWebAssembly
21. Vilk & Berger, "Doppio: Breaking the Browser Language Barrier", PLDI 2014 — https://www.microsoft.com/en-us/research/?p=191829 ; UM-CS-2013-011 — https://web.cs.umass.edu/publication/details.php?id=2301
22. Hoot 0.8.0 — https://spritely.institute/news/hoot-0-8-0-released.html ; Hoot 0.5.0 — https://www.spritely.institute/news/guile-hoot-v050-released.html ; Wastrel — https://wingolog.org/archives/2026/04/09/wastrel-milestone-full-hoot-support-with-generational-gc-as-a-treat
23. jank, "jank now has its own custom IR" (2026-05-08) — https://jank-lang.org/blog/2026-05-08-optimization ; (23b) jank book — https://book.jank-lang.org/print.html ; blog index — https://jank-lang.org/blog/
24. jank-lang/jank — https://github.com/jank-lang/jank
25. Tensegritics/ClojureDart — https://github.com/Tensegritics/ClojureDart
26. Clojerl, Erlang Workshop 2020 — https://icfp20.sigplan.org/details/erlang-2020-papers/5/Clojerl-The-Expressive-Power-of-Clojure-on-the-BEAM ; LambdaClass interview — https://blog.lambdaclass.com/clojerl-an-implementation-of-the-clojure-language-that-runs-on-the-beam/
27. Espresso (Java on Truffle) — https://www.graalvm.org/jdk21/reference-manual/espresso/ ; https://devclass.com/2021/01/20/graalvm_21/
28. J2CL limitations — https://raw.githubusercontent.com/google/j2cl/master/docs/limitations.md
29. GraalVM FAQ (GFTC) — https://www.graalvm.org/faq/ ; https://blogs.oracle.com/graal/graalvm-free-license
30. Fallin & Bernstein, weval, PLDI 2025 — https://cfallin.org/pubs/pldi2025_weval.pdf ; https://bernsteinbear.com/blog/weval
31. Titzer, "Whose baseline compiler is it anyway?", CGO 2024 — https://arxiv.org/pdf/2305.13241
32. Borkent, "Babashka: a native Clojure interpreter for scripting", GraalVM Workshop 2021 — https://graalworkshop.github.io/2021/slides/1_Babashka_a_native_Clojure_interpreter_for_scripting.pdf ; babashka/sci — https://github.com/babashka/sci

Local: `/home/user/w/teavm-spike/smoke/srcjar/core/org/teavm/` (TeaVM 0.14.1 sources);
`docs/clojure-runtime/multi-bodied/JVM-BODY-SURVEY.md`, `TEAVM-PLAN.md`, `TEAVM-SPIKE-REPORTS.md`.
