# Chicory self-hosting spike — Stage 1: SCOPE

Lane: `spike/chicory-selfhost` (valuescript). Banked 2026-11-23, written 11:40 AM ET.

Question this spike answers: can Chicory (pure-Java Wasm runtime) be compiled through ValueScript's TeaVM
sister into a Wasm module that loads and runs linked VS programs, and in principle runs itself?

Citation form: `<repo>@<sha>:<path>:<line>`. The four trees cited are pinned in §0.

## §0 Step 0 — gates

| # | gate                                            | result                              | evidence                                                                                                                                                        |
| - | ----------------------------------------------- | ----------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1 | fresh clone, HEAD = base tip                    | **PASS**                            | `git ls-remote origin main` → `6b3cda03e7d2bc451b248bdede1f92b09e81dd3b`; local HEAD the same; branch `spike/chicory-selfhost` cut from it. main has not moved. |
| 2 | TeaVM sister located, from the tree             | **PASS, with a correction** (below) | directory `multi-bodied/teavm/`, build entry `multi-bodied/teavm/build.sh`, carries Clojure 1.12.0 and jzlib 1.1.3 — §1(a)                                      |
| 3 | Chicory pinned from its own sources             | **PASS, with a correction** (below) | `com.dylibso.chicory:runtime:1.7.5`, `com.dylibso.chicory:wasm:1.7.5`; git tag `1.7.5` = `181f6175ec08d3a08de1bbad8db09b8f20ef271c`                             |
| 4 | one linked VS program + its wasmtime invocation | **PASS**                            | §0.4                                                                                                                                                            |

### Correction 1 — the sister is not in valuescript's tree

At base `6b3cda03` the valuescript tree only _names_ the sister (`scripts/vs-wasm-leg:58`, `:629`, `:3911` — clj
options "whose semantics belong to the deps resolver or the TeaVM sister" are refused by name). Neither the
valuescript tree nor atom.broker's checked-out tree contains TeaVM code (`git grep -il teavm` in atom.broker: 0 files).
cohost.cljc@`1db42b2` carries only the adapter that _talks to_ the sister (`src/cohost/hosts/teavm.clj`, "stock
Clojure 1.12 compiled to WasmGC by the campaign's TeaVM fork", sister-only by ruling).

The sister's code lives on **unmerged atom.broker branches** `lane-m/teavm-*` (52 refs on the remote). The newest tip,
which this spike pins, is **`lane-m/teavm-c1-j6` @ `8023e82ae`** (committed 2026-11-21 6:58 PM ET). Every sister
citation below is `atom.broker@8023e82ae:multi-bodied/teavm/…`. Anyone repeating this spike needs that branch; nothing
on valuescript main or atom.broker main reproduces it.

### Correction 2 — Chicory "1.6.0 is current" is stale

Chicory's own remote (`git ls-remote --tags https://github.com/dylibso/chicory`) carries tags through `1.7.5`. Maven
Central `com/dylibso/chicory/runtime/maven-metadata.xml` reads `<release>1.7.5</release>`, `lastUpdated
20260324180209`. Tag `1.7.5` = `181f6175`, "Release version update 1.7.5", committed 2026-03-24. The root `pom.xml:7`
reads `<version>1.7.5</version>`. Latest stable is **1.7.5**, above the 1.5.0 floor.

The difference is material, not cosmetic. WasmGC support entered in 1.7.0: `InterpreterMachine.java` has 24 `case`
arms over `STRUCT_*` / `ARRAY_*` / `REF_CAST` / `REF_TEST` / `BR_ON_CAST`, and `OpCode.java:213-223` defines the 0xFB
GC opcodes. The sister emits WasmGC (§1(a)). On 1.6.0, stage 3 step 4 (the runner loading itself) is dead before it
starts; 1.7.5 at least keeps it open.

EH and threads, verified in the 1.7.5 interpreter itself:

- EH: `TRY_TABLE` / `THROW` / `THROW_REF` at `runtime/…/InterpreterMachine.java:193`, `:249`, `:261`.
  `OpCode.java` defines `THROW(0x08)`, `THROW_REF(0x0A)`, `TRY_TABLE(0x1F)` and **no legacy** `TRY`/`CATCH`/`DELEGATE`/`RETHROW`.
- Threads: atomics plus `MEM_ATOMIC_WAIT32/64` and `MEM_ATOMIC_NOTIFY` at `InterpreterMachine.java:1002-1008`; shared
  limits at `wasm/…/types/MemoryLimits.java:31,60,94`.

### §0.4 The contract: one linked VS program

Source (scratch, reproduced verbatim here so the result is checkable):

```clojure
(ns spike.chicory)
(defn add3 [a b c] (+ a b c))
(defn kerr [n] (try (if (> n 2) (throw (ex-info "big" {:n n})) n) (catch :default e (:n (ex-data e)))))
(println "add3" (add3 1 2 39))
(println "kerr" (kerr 7))
```

Produced by the normal toolchain: `bin/vs compile p.vs -o p.wasm` (wasmtime 45.0.1 from the v45.0.1 release tarball,
sha256 `98c69766…7e68f37`; `docs/REFREEZE-REPORT.md:36` names that as the pinned host). Link line `L 1434024 23 5 32`,
template `valuescript-core+lib.wasm`. Output `p.wasm` is 1,434,639 bytes. Compile wall time 62 s (spike number,
4-core session box).

**The invocation the runner must satisfy** (the artifact's own flags, `scripts/vs-wasm-leg:127-128`, `:2943`):

```bash
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$PWD::/" p.wasm
```

Observed: stdout `add3 42` / `kerr 7`, exit 0, 656 ms wall. Without `-W exceptions=y` the module fails to parse.
Without `threads`/`shared-memory` it fails to instantiate.

## §1(a) The TeaVM sister's actual shape

**What it is.** An owned fork of TeaVM, artifact `0.14.1-c1` (`fork/gradle.properties:23`; `fork/FORK.md`: tag 0.14.0
plus the published-jar deltas of `TThread.java` and `Renderer.java`). Its only target is **WasmGC**:
`driver/spike/Build.java:71` `tool.setTargetType(TeaVMTargetType.WEBASSEMBLY_GC)`.

**Build entry.** `multi-bodied/teavm/build.sh <work> <main-ns> <out> <src-root>…`. The pipeline:

1. Fetch Clojure 1.12.0, spec.alpha, core.specs.alpha and ASM 9.8 (`:70-75`), and jzlib 1.1.3 (`:78`).
2. Build the fork's per-module jars with Gradle (`:84-95`; wrapper wants Gradle 9.3.1,
   `fork/gradle/wrapper/gradle-wrapper.properties`; the wrapper jar itself is not in git — `fetch-fork-upstream.sh`
   restores it from upstream tag 0.14.0). Classpath = `fork-classpath.sh` (18 module jars).
3. Compile `stubs/` (JDK gap fills) and `driver/` (`:102-114`).
4. AOT-compile the Clojure main with direct linking (`:118-121`).
5. Optionally copy `PREBUILT` classes into the app root (`:123-131`).
6. Record which namespaces load by running once on a stock JVM (`INITS`).
7. Generate the class-by-name table and compiled-in resources, then compile `plugin/`.
8. Run TeaVM: `spike.Build` over `CP=driver:stubs:plugin:table:res:app:$CLJ:$FORK_CP:asm:jzlib` (`:194`, `:238`).
   The driver exits **2 on any severe problem** (`Build.java:92`).
9. Copy the runtime glue: `wasm-gc-runtime.js` unzipped from the fork core jar, plus `run/run-gc.js` (`:242-243`).

**How a JVM library enters.** By being on the TeaVM classpath of step 8. jzlib is the carried example: fetched at
`:78`, placed on `CP` at `:194`. Clojure 1.12.0 is the other (`:70`, `$CLJ` in `:194`). TeaVM then compiles whatever
is reachable from the entry. The only build-script route for classes not on that fixed `CP` is `PREBUILT=<dir>`
(copied into `$WORK/c/app`). `SRC_ROOTS` feed only the Clojure AOT step (`:118-121`), not TeaVM.

**JDK surface.** TeaVM 0.14 classlib (`fork/classlib/src/main/java/org/teavm/classlib/java/**`), plus `stubs/**`
mapped to `java.*` / `javax.*` by `stubs/META-INF/teavm.properties`. The stubs add, among others:

- `TMessageDigest` (SHA-256 only, `:32-37`), `TUUID`;
- `java.util.concurrent` locks, latches and executors;
- `TMethodHandles` / `TMethodHandle` / `TMethodType`;
- `TFileChannel`, `TProcess`, `TSocket`, `TProxy`.

`plugin/` does three things:

- Answers `Class.forName` from a build-time table (`ForName.java`, `NsTable`).
- Serves class-path resources compiled in (`Resource*.java`).
- Rewrites TeaVM's `@Async` (coroutine) primitives (`StubPlugin.java:365-395`). It keeps
  `Thread.sleep` / `switchContext` / `Object.monitorEnterWait` / `Object.waitImpl` /
  `ArrayBlockingQueue.waitForChange` async. Under `spike.desyncAll` every other wait becomes
  `SyncOps.wouldBlock` ("would block forever (a TeaVM body has one thread)", `SyncOps.java:13-15`).

**Output module structure.** One `classes.wasm` (WasmGC). It imports linear memory as `env.memory`
(`fork/core/…/backend/wasm/WasmGCTarget.java:304-305`), with an optional `eve.region` memory (`:306-311`). EH is emitted
as `try_table` (0x1F): the fork lowers legacy `try`/`catch` at emission (`render/WasmBinaryRenderingVisitor.java:1139-1162`).
The host-import surface the sister's C host supplies (`host/wasmtime_host.c:553-945`):

- `teavmJso` (a JS-object emulation: `getProperty`, `createClass`, `callMethod`, `wrap*`/`unwrap*`, …);
- `wasm:js-string` builtins;
- `teavm`, `teavmDate`, `teavmMath`, `teavmConsole`, `teavmAsync`;
- `eve.region` / `eve.journal` / `eve.body` / `late`.

**How the output runs.** Two ways, both outside the stock wasmtime CLI:

1. Node: `node run-gc.js classes.wasm` → `TeaVM.wasmGC.load` + `exports.main(argv)` (`run/run-gc.js:30,36`).
2. The sister's C host (`host/wasmtime_host.c`, 1,597 lines) over a **custom-built wasmtime v50.0.1 C API with cargo
   feature `gc-copying`**. `host/wasmtime_host.sh:30-49` refuses anything else, and `:8` says
   "The stock `wasmtime` CLI cannot supply teavmJso."

So a sister-built runner is a WasmGC module that needs JS glue or the C host. VS's linked programs, by contrast, need
only the stock wasmtime CLI (§0.4).

## §1(b) Chicory's module map (from 1.7.5's POMs and sources)

The root `pom.xml` lists 28 modules; the interpreter path needs **two**:

| artifact                                                                                                          | needed? | why (evidence)                                                                                                                                                                                                                                                                                                                                           |
| ----------------------------------------------------------------------------------------------------------------- | ------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `wasm` (parser, types, validation)                                                                                | **yes** | no compile-scope deps (`wasm/pom.xml`: only test-scoped `wasm-corpus`, junit)                                                                                                                                                                                                                                                                            |
| `runtime` (Instance, InterpreterMachine, Memory)                                                                  | **yes** | compile deps: `wasm` only (`runtime/pom.xml`); runtime+wasm = 123 main `.java` files, 21,326 lines                                                                                                                                                                                                                                                       |
| `wasi`                                                                                                            | **no**  | needs `log`, `runtime`, `wasm` plus build-time `annotations-processor`. Its sources import `java.nio.file.*` (Files, Path, SimpleFileVisitor, attribute views…) and `java.nio.channels.*` (FileChannel, SeekableByteChannel) — a filesystem stack TeaVM's WasmGC classlib does not back. The 21 WASI imports VS needs are bound by hand instead (§1(d)). |
| `compiler`, `build-time-compiler(-cli)`, `compiler-maven-plugin`, `codegen`                                       | **no**  | AOT: generates JVM bytecode (ASM) to run on a JVM — no JVM exists inside a TeaVM image                                                                                                                                                                                                                                                                   |
| `annotations/*`                                                                                                   | **no**  | host-module codegen machinery; the runner binds host functions through the programmatic API                                                                                                                                                                                                                                                              |
| `simd`                                                                                                            | **no**  | separate module (profile-gated in `pom.xml`); VS output has 0 `v128` instructions                                                                                                                                                                                                                                                                        |
| `log`                                                                                                             | **no**  | neither `runtime` nor `wasm` main imports `com.dylibso.chicory.log`                                                                                                                                                                                                                                                                                      |
| `wabt`, `wasm-tools`, `dircache`, `cli`, `fuzz`, `jmh`, `*-tests`, `test-gen-*`, `wasm-corpus`, `docs-lib`, `bom` | **no**  | tooling / tests                                                                                                                                                                                                                                                                                                                                          |

Bytecode level: `maven.compiler.release` 11 (`pom.xml:51`).

## §1(c) Intersection risk list — JDK facilities the interpreter core touches vs what the sister carries

Each JDK facility the interpreter core touches is a row with a status:

- **present**: the sister's classlib or stubs provide it.
- **absent**: proven missing from both.
- **unknown**: the spike decides.

The `runtime`+`wasm` main-source import census is the input: `grep '^import java'` over the 123 files.

| #   | facility                                                                                                     | where Chicory uses it                                                                                                                                      | reachable?                                                                                                                                   | sister                                                                                                                                              | status                                                                                              |
| --- | ------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| R1  | `java.lang.invoke.VarHandle.fullFence()`                                                                     | `OpcodeImpl.java:906-939` (static init of the opcode library); `ByteBufferMemory.java:33` → `:676` (static init of the default memory)                     | **yes, from any instantiation**: `OpcodeImpl` is the interpreter; `ByteBufferMemory::new` is the default factory (`Instance.java:1005,1009`) | no `TVarHandle` in `fork/classlib/…/java/lang/invoke/` (holds only `TMethodHandle*`, `TMethodType`, `TLambdaMetafactory`, …); none in `stubs/`      | **absent** — predicted build kill at step 1 (driver exits 2 on severe, `Build.java:92`)             |
| R2  | `sun.misc.Unsafe` via `Class.forName` + `getDeclaredField` + `setAccessible` + `getMethod` + `Method.invoke` | fallback when R1 throws `NoSuchMethodError`: `OpcodeImpl.java:916-936`, `ByteBufferMemory.java:681-700`                                                    | only if R1's call is rewritten to throw                                                                                                      | not in classlib; the plugin's `Class.forName` answers from a build-time table only                                                                  | **absent at run time**; matters only if R1 is resolved by a throwing stub                           |
| R3  | `java.security.DigestInputStream`                                                                            | `Parser.java:264-265`, on **every** parse (`parse(byte[])`/`parse(InputStream)` → `parse(Supplier)`, `:231-237`, `:259-266`)                               | **yes** (digest is on unless the system property says `none`, `:100-101`)                                                                    | not in `fork/classlib/…/java/security/` (11 files, none DigestInputStream); not in `stubs/`                                                         | **absent** — second predicted build kill                                                            |
| R4  | `MessageDigest.getInstance("SHA-256")`                                                                       | `Parser.java:263`                                                                                                                                          | yes                                                                                                                                          | `stubs/…/security/TMessageDigest.java:32-37` (SHA-256 only)                                                                                         | **present**                                                                                         |
| R5  | `ByteBuffer` / `ByteOrder` absolute LE `get/put{Short,Int,Long,Float,Double}`                                | `ByteBufferMemory.java` page buffers (`:52-59`)                                                                                                            | yes                                                                                                                                          | `fork/classlib/…/nio/TByteBuffer.java` declares every one                                                                                           | **present**                                                                                         |
| R6  | `ConcurrentHashMap`                                                                                          | shared-memory wait states (`ByteBufferMemory.java:64`)                                                                                                     | yes (VS memory is shared)                                                                                                                    | `TConcurrentHashMap`                                                                                                                                | **present**                                                                                         |
| R7  | `synchronized` + `Object.wait(long,int)` / `notifyAll`                                                       | atomic wait/notify (`ByteBufferMemory.java:112-204`), grow lock (`:223`)                                                                                   | compiled in; VS output executes 0 `memory.atomic.wait`/`notify`                                                                              | monitors and `Object.waitImpl` stay coroutine-async under the plugin's default arm (`StubPlugin.java:365-370`)                                      | **unknown** — must compile; never runs for VS today                                                 |
| R8  | `Thread.currentThread().isInterrupted()`                                                                     | `InterpreterMachine.java:3141` (`checkInterruption`, every call)                                                                                           | yes                                                                                                                                          | `TThread.java:114,194`                                                                                                                              | **present**                                                                                         |
| R9  | `MethodHandles.byteArrayViewVarHandle` / `arrayElementVarHandle`                                             | `ByteArrayMemory.java:35-45`                                                                                                                               | **no** — no reference outside its own file                                                                                                   | `TMethodHandles` has no such method                                                                                                                 | **not on path**: the runner must not name `ByteArrayMemory`                                         |
| R10 | `java.nio.file.Files` / `Path`                                                                               | `Parser.parse(Path)`, `:243-252`                                                                                                                           | no — the runner calls `parse(byte[])`                                                                                                        | `TFiles`/`TPath` exist in the fork classlib                                                                                                         | **not on path**                                                                                     |
| R11 | dynamic class loading / reflection in the core                                                               | none besides R2 (`ImportFunction.java:29` only formats `getClass().getCanonicalName()` into an error)                                                      | —                                                                                                                                            | `getCanonicalName` in classlib                                                                                                                      | **present** (no reflection needed)                                                                  |
| R12 | threads                                                                                                      | none created: the only `Thread` uses are R8 and `interrupt()` after an `InterruptedException` (`ByteBufferMemory.java:132`)                                | —                                                                                                                                            | one-thread body                                                                                                                                     | **present** (not needed)                                                                            |
| R13 | lambdas / indy string concat (release 11 bytecode)                                                           | throughout (`Function`, `Supplier`, method refs)                                                                                                           | yes                                                                                                                                          | `TLambdaMetafactory` in classlib                                                                                                                    | **unknown** — TeaVM handles both in general; spike decides for this code                            |
| R14 | Java recursion per wasm call                                                                                 | `InterpreterMachine.java:63-110`: every wasm `call` → Java `call()` → `eval()`; `StackOverflowError` → `ChicoryException("call stack exhausted")` (`:101`) | yes                                                                                                                                          | in a TeaVM WasmGC image, Java recursion is host-engine recursion, and an engine stack overflow is a trap, not a catchable Java `StackOverflowError` | **unknown** — the VS contract asks for a 64 MiB wasm stack (`max-wasm-stack=67108864`)              |
| R15 | exnref registry                                                                                              | `THROW` registers a `WasmException` in the instance (`InterpreterMachine.java:249-259`)                                                                    | yes (197 `throw` sites in `p.wasm`)                                                                                                          | plain Java collections                                                                                                                              | **unknown** for long runs (growth not measured); harmless for the spike's programs                  |
| R16 | stage 4 only: running a sister image                                                                         | the runner's own imports: `env.memory` + `teavmJso` / `wasm:js-string` / `teavm*` (§1(a))                                                                  | stage 4 only                                                                                                                                 | the C host re-implements a JS object model in 1,597 lines of C                                                                                      | **unknown** — the runner would have to carry the same emulation, in Java, as Chicory host functions |

Aside: cohost.cljc@`1db42b2:src/cohost/hosts/teavm.clj` (ns docstring) says "the fork classlib has no java.nio.file".
At `8023e82ae` the fork classlib _does_ contain `nio/file/TFiles.java` and `TPath.java`. The adapter's real claim is
narrower ("the fork's dependency analysis rejects File.toPath in this namespace"). That claim is not re-derived here
because nothing on the runner's path needs it.

## §1(d) What "runs a VS program" demands beyond instantiation

Measured on `p.wasm` (§0.4) with wasm-tools 1.263.0 (`wasm-tools print`) and `WASMTIME_LOG=wasmtime_wasi=trace`:

- **Imports: 21, all `wasi_snapshot_preview1`**, no others:
  `args_sizes_get`, `args_get`, `fd_prestat_get`, `path_open`, `fd_read`, `fd_write`, `fd_close`, `fd_filestat_get`,
  `proc_exit`, `random_get`, `environ_sizes_get`, `environ_get`, `clock_time_get`, `poll_oneoff`, `fd_pread`,
  `path_filestat_get`, `path_create_directory`, `path_unlink_file`, `path_remove_directory`, `path_rename`, `fd_readdir`.
  Chicory resolves imports at instantiation (`Instance.java:919-921`: `UnlinkableException("unknown import, could
  not find host function…")`), so all 21 must be bound.
  **Called at run time by this program: 5** — `random_get`, `environ_sizes_get`, `environ_get`, `fd_write` (stdout),
  `proc_exit`.
- **Exports:** `memory`, `_start`, and six thread hooks (`vec_set_current_thread_id`,
  `vec_transient_set_current_thread_id`, `sarr_set_current_thread_id`, `alloc_set_current_thread_id`, `ks_sync`,
  `alloc_release_thread_pages`). `_start` is the only entry: it runs boot-init, then each form's `$entry` in order, then
  `proc_exit 0` (`scripts/vs-wasm-leg:107-109`). "Run a named form" therefore means **run `_start` and check that
  form's output**. The link exports no per-form entry, and changing that would be an emitter/link change — an operator
  fork, not a spike step.
- **Memory model:** memory is defined **in the module** (not imported): `(memory 263 32768 shared)` — 263 pages
  (16.4 MiB) initial, 2 GiB max, shared. Atomics: 341 `i32.atomic.*`, 15 `i64.atomic.*`, 2 `atomic.fence`, **0**
  `memory.atomic.wait` / `notify`. There is no thread-spawn import, so this program runs on one wasm thread over shared
  memory. Bulk memory: 1,717 passive and 65 active data segments, 927 `memory.init`, 10 `memory.copy`, 6 `memory.fill`,
  3 `memory.grow`.
  Under Chicory the guest memory is a Java object (`ByteBufferMemory`, 64 KiB `ByteBuffer` pages). Inside a TeaVM image
  that object lives in the WasmGC heap — not in the runner's `env.memory` linear memory.
- **Exception tags:** one tag `(tag (param i32))`, defined in-module, neither imported nor exported. It never crosses the
  host boundary: VS code throws and catches it inside the guest (45 `try_table`, 197 `throw`, 0 legacy `try`). Every
  instruction is in a form Chicory implements.
  The boundary rule that matters is the reverse direction. Chicory routes only a host-thrown `WasmException` to guest
  handlers (`InterpreterMachine.java:116-128`: the host `apply` at `:116`, `catch (WasmException e)` at `:124`). Any other Java exception from a host function unwinds through `eval`,
  past every guest `try_table`. So `proc_exit` implemented as a Java exception cannot be caught by guest `catch_all` —
  the same observable rule as wasmtime's.
- **Other features used:** `call_indirect` (25) over one 1,872-entry funcref table, `i32.trunc_sat_*` (35), mutable
  globals (2,310). No SIMD, no tail calls, no GC, no multi-memory.
- **Stack:** the contract grants 64 MiB of wasm stack. See R14.

## Provenance

- valuescript `spike/chicory-selfhost` @ base `6b3cda03`.
- Sister: atom.broker `lane-m/teavm-c1-j6` @ `8023e82ae`.
- cohost.cljc @ `1db42b2`.
- Chicory tag `1.7.5` @ `181f6175`.
- Tools: openjdk 21.0.13, Maven `/opt/maven`, Gradle 8.14.3 (system; the fork's wrapper names 9.3.1), node v22.23.5,
  wasmtime 45.0.1 (83166ba31), wasm-tools 1.263.0.
- Every measurement above was taken fresh in this session on this box (4 cores, 15 GiB). The VS program was compiled
  into a fresh scratch directory.
