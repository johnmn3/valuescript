# JVM body survey — a JDK in wasm as a multi-bodied cohost body

Survey banked 2026-11-09 (lane-m/multi-bodied-cohost, STATUS bank
5). Every claim sourced from the project's own repo/docs, fetched
firsthand; fleet prior verdicts reconciled from
`~/workspace/wasm-hosts-research/REPORT.md` + `notes-python-jvm.md`.

## Verdict

**NO-GO for the body as specified.** No route in the field runs a
real, dynamic JVM as an ordinary WASI command under a
wasmtime-class minimal embedder today. The fleet report's verdict
**stands, unchanged** — and is strengthened: GraalVM's own current
docs now say in so many words that `wasmtime` will not run Web
Image output.

The biggest movement is about the two names in the question:
**jolt-openldk and OpenLDK are not wasm projects at all.** They
are a native route to "Java libraries / stock Clojure with no JVM
process" — a different body shape than the one ruled on (see the
reframe at the end).

## The names in the question

**jlt-commons/jolt-openldk** — *"Java libraries from jolt through
OpenLDK on SBCL, no JVM (alpha)."* No WebAssembly anywhere. It
loads SBCL as a native shared library into a native jolt process;
OpenLDK reads `.class` files/jars, translates Java bytecode to
Lisp, SBCL compiles to native code. Builds on jolt 0.8.22 + SBCL
2.6.9 (as `libsbcl`) + OpenLDK @ `949939d`; still reads an
installed JDK 25's class library at runtime ("a JDK 25 has to be
installed even though it never runs"). Hosts: macOS arm64, Linux
x86-64/arm64, CI-verified. License EPL-2.0 + GPL-3.0-Classpath
(bridge file). Created 2026-10-09, 103 commits, **0 releases**,
README banner: *"Alpha. This project is days old… Don't build
anything you can't easily rework on top of it yet."* It is a
Clojure (jolt) API for calling Java libraries, with dynamic
Maven-coordinate jar resolution at init. It cannot be a wasm
body; it is the only artifact in the census delivering "call
Java libraries, resolve jars dynamically, no JVM process" —
natively, inside an existing fleet host (jolt).
https://github.com/jlt-commons/jolt-openldk

**"hickory"** — no project by that name ports a JVM/JDK to wasm.
Disambiguation: *Hickory* (org.clj-commons/hickory) is a Clojure
HTML-parsing library — a thing you would run inside a body, not
a runtime. *Hickory DNS* is a Rust DNS server (its proto crate
compiles to wasip1) — no JVM connection. ***Chicory*
(dylibso/chicory) is a pure-Java WebAssembly runtime — it runs
wasm *inside* a JVM, the reverse direction**; it cannot be a JVM
body. Most plausible reading: "hickory" is a mis-remembering of
Chicory, prominent in exactly these wasm-host conversations.
https://github.com/dylibso/chicory

**OpenLDK** (atgreen/openldk) — a JIT compiler and Java runtime
written in Common Lisp: bytecode → Lisp → SBCL native code,
targeting the installed JDK 25 class library, with JNI/FFM via
its own libffi bridge. **No wasm target of any kind.** License
GPL-3.0 + Classpath exception. Own status words: under
development, not performance-competitive, bytecode verification
incomplete (not a security boundary), finalization unimplemented.
Its Clojure claim is real and its own: *"Clojure 1.12.4 boots
and runs its REPL, including protocols, records, atoms and
futures… `make clojure` builds a warm image with clojure.core
loaded that starts in under a second."* Also claimed: javac,
Spring Boot 4, Quarkus, Scala 2.13, Kotlin 2.2, Groovy 4.
https://github.com/atgreen/openldk ·
https://github.com/atgreen/openldk/blob/master/docs/APPLICATIONS.md

## Route census

| Route | What it is | Host shape | Stock Clojure dynamic? | Jar loading? | License | State |
|---|---|---|---|---|---|---|
| jolt-openldk | jolt + SBCL/OpenLDK in-process bridge to Java libs | native process — no wasm | n/a (host is Clojure) | yes, dynamic Maven resolution | EPL-2.0 + GPL-3.0-CE | alpha, 0 releases |
| OpenLDK | bytecode→Lisp JIT runtime on SBCL, JDK 25 classlib | native process — no wasm | **yes** (1.12.4 REPL, own docs) | yes, classpath jars | GPL-3.0 + CE | active, 3 releases |
| CheerpJ 5 | full OpenJDK distribution, own JVM, JIT-to-JS; WasmGC engine in preview | **browser/JS only** | yes in principle (whole bytecode language, unmodified jars) | yes, dynamic, virtual FS | **proprietary** (free tier: personal/FOSS/1-person, CDN-only; self-host paid) | **v5 2026-11-02**: Java 21+25, full JDK (javac/jshell in-browser), WasmGC opt-in, prod in v6 |
| GraalVM Web Image | Native Image AOT → WasmGC wasm + JS launcher | **browser/Node JS only** (vendor's words) | no — AOT closed world, no eval | no — build-time only | GraalVM CE open; Web Image needs Oracle GraalVM 25.1+ | experimental; explicitly not targeting WASI |
| JavaBox (new, 2026) | OpenJDK 21 **Zero interpreter** compiled to wasm via Emscripten; in-JVM CompileServer with custom classloader | browser only (Emscripten `.mjs`, SharedArrayBuffer, Web Workers) | plausible, **unproven** (Clojure never run on it) | in principle via URLClassLoader; unproven | MIT wrapper (OpenJDK GPL-2.0+CE) | hobby: 11 commits, 0 releases, ~76 MB artifact, 512 MB heap cap, interpreter-only |
| TeaVM | AOT transpiler bytecode → JS/wasm | browser-first; **WASI target now upstream, runs under wasmtime** | **no — blocked by design** (reflection/classloaders/JNI restricted, JCL subset) | no | Apache-2.0 | mature; WASI support moved upstream (Fermyon fork deprecated) |
| JWebAssembly | 1:1 bytecode→wasm transpiler | browser-oriented | no — AOT; reflection/GC/threads are roadmap | no | Apache-2.0 | milestone-1 RC, "not production ready" |
| Bytecoder | transpiler to JS/OpenCL/wasm | browser | no | no | Apache-2.0 | same AOT class |
| Chicory / Endive | pure-Java wasm runtime | JVM host — **reverse direction** | n/a | n/a | Apache-2.0 | active; Bytecode Alliance hosted |
| OpenJDK upstream | — | — | — | — | — | **no upstream wasm/WASI port effort exists**; only the JavaBox fork and CheerpJ's reimplementation |

Direct answer to "does anything here run under wasmtime as a WASI
command today?": only a **TeaVM-WASI compiled Java-subset
program**. No JVM, no dynamic class loading, no Clojure.

## The deciding questions, per credible route

**CheerpJ 5.** Q1 yes (in-browser): works on compiled bytecode,
unmodified jars, reflection/proxies/custom class loaders — plus
v5's full JDK. **Q2 DISQUALIFYING:** browser/JS by architecture —
its JIT compiles hot bytecode *to JavaScript*; vendor positions
it exclusively as "a Java Virtual Machine for the browser"; no
WASI/wasmtime embedding offered or announced. **Q3 no:** browser
virtual filesystems (`/app/` HTTP, `/files/` IndexedDB) — no
mmap, no shared host memory; another process cannot see those
bytes, so cross-body CAS over a shared domain file is impossible
in principle. Threads are cooperative on one browser thread,
independently breaking the seat's contention assumptions.

**JavaBox.** Q1 plausible-unproven: real OpenJDK Zero (real GC,
class loader, interpreter) with demonstrated dynamic compilation
+ URLClassLoader loading; nobody has run Clojure on it. Q2
browser today, but the only route whose shape *could* change:
the port layer is an owned, forkable OpenJDK OS layer, not a
proprietary browser product. Q3 no today, named obstacles:
(i) all natives statically linked with a static symbol table
replacing dlsym — Eve's seat natives would bake in at link time;
(ii) files are Emscripten's packaged private FS — mmap there is
emulated privately, no second body can share the region;
(iii) JVM internal threads (finalizer/GC) may fail to start
under Emscripten pthreads (its own README); (iv) 512 MB cap.
What carries over is the seat's Java-level code (ByteBuffer/
VarHandle logic) once the native file layer beneath it is
replaced by the region import group.

**OpenLDK / jolt-openldk.** Q1 **yes — the strongest Q1 evidence
in the census** (stock Clojure 1.12.4 REPL per OpenLDK's docs;
dynamic Maven jars via jolt-openldk). Q2: not wasm at all — a
native SBCL library inside a native jolt process; as a body it
fails the wasm premise, which is a ruling question, not a
technical property. Q3 **yes, trivially, precisely because it
isn't wasm:** a normal OS process can `FileChannel.map`
MAP_SHARED the shared domain file with real VarHandle atomics —
the only route where Eve's existing JVM seat (`:clj`:
region/jvm-varhandle + journal-file/java) carries over
unmodified.

**GraalVM Web Image.** Q1 no (closed world). Q2 disqualifying in
the vendor's own words: *"You cannot run *.wasm directly in
Wasm runtimes because the generated module depends on
JavaScript-provided imports and runtime. Thus commands such as
`wasmtime hellowasm.js.wasm` will not work in the current
version"*; 2026 materials still list "no threading, networking,
or WASI support" and "Not targeting the Component Model and
System Interface (WASI)." Q3 no — nothing to attach a region
import group to.

## What moved vs the fleet report; what stands

Moved: (1) **CheerpJ 5** (2026-11-02) — Java 21/25, full JDK
in-browser, WasmGC engine opt-in — more browser, not less;
licensing tiers now explicit. (2) **JavaBox exists** — the first
real-OpenJDK-codebase entry in the field (the fleet census had
none). (3) **TeaVM WASI moved upstream** — a wasmtime WASI
command is now real for Java-subset programs; the Clojure answer
is unchanged. (4) **GraalVM hardened its own statement** —
JS-host-only is now the vendor's text, not an inference.
(5) Chicory grew (Bytecode Alliance "Endive") — still reverse
direction.

Stands: Web Image = AOT/no-eval/JS-only (strengthened). CheerpJ
= only productised dynamic JVM in wasm, proprietary,
browser-only. TeaVM blocked for Clojure by design. The
structural split stands: **WASI has no dlopen and no shared file
mapping, and every dynamic JVM needs dynamic code loading** —
dynamic routes are browser-shaped, WASI-shaped routes are AOT.
JavaBox is the first entrant that even sits on the seam.

## Priced proof (best route: JavaBox)

Chosen because the falsification is cheap, the code is forkable
(MIT wrapper, OpenJDK fork in-tree), and each step kills a named
assumption. (A 1-day CheerpJ browser check — load `clojure.main`
from a jar on the free CDN tier — would prove Q1 semantics only;
it proves nothing about the body.)

1. **Baseline in its own shape (~1 day, downloads only).**
   Prebuilt artifacts (~76 MB) or the direct build (Emscripten
   SDK 5.0.2 + boot JDK; first build compiles HotSpot — hours,
   unattended). Kill point: none expected.
2. **Stock Clojure inside it (1–3 days) — the real Q1
   falsification.** Stock jars (clojure + spec.alpha +
   core.specs.alpha) in the file package, boot `clojure.main`,
   evaluate, then require a namespace from a second jar — the
   dynamic-loading test. Kill points: DynamicClassLoader/
   defineClass paths hitting Zero/Emscripten gaps; JVM internal
   threads failing under Emscripten pthreads (README warns of
   exactly this); 512 MB ceiling during core.clj bootstrap.
   **This is where it dies if it dies.**
3. **Out of the browser (3–10 days, expected failure).** Node
   first (Emscripten supports it), then wasmtime. Near-certain
   kill: the module imports Emscripten's JS glue surface, not
   WASI — it does not instantiate under wasmtime without a port-
   layer rewrite. Deliverable of the step: the import list —
   that prices Q2 honestly.
4. **Region-op retarget sketch (paper, 1 day, only if 2
   passes).** Map the OS layer's needs (open/read/write, mmap,
   futex, clock) onto the fixed region table or name each
   un-mappable one.

**Total: ~1 engineer-week to a defensible verdict**, dominated
by step 2; step 3's failure is itself the bankable result.
Beyond the proof, productising = adopting an OpenJDK fork
(WASI retarget, statically linked Eve natives, thread/GC
repair) against a one-author hobby upstream — a multi-month
fork-maintenance commitment, not a lane task.

For JavaBox to qualify, what must change **in the route** (the
embedder ruling does not move): (a) its Emscripten OS layer
retargeted from JS syscalls to WASI + the fixed region import
group, a standalone module wasmtime can instantiate; (b) its
thread model surviving without SharedArrayBuffer/Web Workers,
or on wasmtime's thread primitives; (c) Clojure demonstrated
booting and dynamically loading a jar on Zero within its memory
limits.

## The reframe for the operator

If the requirement is the **semantics** (official core.clj,
dynamic eval, jar processing, full dev experience) rather than
the wasm shape, **OpenLDK already delivers it natively today**:
stock Clojure 1.12.4 REPL per its own docs, dynamic jars via
jolt-openldk, and the only trivial Q3 in the census (Eve's `:clj`
seat carries over unmodified) — at the price of the body being
a native SBCL/jolt process (OpenLDK is GPL-3.0+Classpath)
instead of a wasm instance. That is a ruling question, not a
research gap.

## Target tag

**No distinct wasm-JVM tag exists** in anything surveyed (no
`:jvm-wasm` or equivalent in any route's sources). The house tag
for the JVM seat is **`:clj`** (cohost's `#?` arms order `:jolt`
and `:cljw` ahead of `:clj`; Eve's `:clj` arm is the
MappedByteBuffer/VarHandle seat). A wasm-JVM body, if one ever
qualified, would either share `:clj` — claiming full JVM
semantics, currently true of no wasm route — or need a tag the
ecosystem does not have. None is invented here.

---

## Delta — 2026-11-09 (successor seat): the Node probe

The operator's inquiry was run as a falsification probe against
this survey's "browser-only" filing of JavaBox. **Verdict:
RUNS-ON-NODE.** The deployed artifact (repo @ `506756b7`,
prebuilt from the project's demo site), unmodified, instantiates
under Node v24.22.1 with zero browser shims — its glue
self-detects Node and supplies its own worker_threads surface —
boots OpenJDK 21.0.10, answers the CompileServer protocol,
compiles and runs Java, and **boots stock Clojure 1.12.0 to a
working eval** (`:clj-eval-marker 42`), inside a 123 MB heap
(the deployed configuration; this survey's 512 MB figure does
not match the artifact as deployed). The import bill is 99 wasm
imports (98 functions + 1 shared memory) under one namespace —
the Emscripten JS surface, paid by the artifact's own glue
under Node.

Two walls survive, both measured: **user-created Java threads
silently never execute** (`start()` returns; runnables never
run — `ran=000` on a flag probe, total exactly 0 on a counter
probe), and the filesystem is an in-memory image with **no
host-file mapping**, so no shared Eve domain file through the
artifact as deployed. The NO-GO for a *body* therefore stands,
but its grounds narrow: not "browser-only", not defineClass,
not the boot memory ceiling — threads and file mapping, both
behind the OS-layer retarget this survey already named. Full
record: `JAVABOX-NODE-PROBE.md` in this directory. Evidence for
the operator's (v) ruling; no reframe taken here.
