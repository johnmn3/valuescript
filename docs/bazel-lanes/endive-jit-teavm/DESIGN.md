# Track B: TeaVM compiled into the wasm, for endive's JIT

Lane `claude/perf-endive-jit-teavm` (cohost; John-directed, 2026-11-30 10:09 AM ET), cut from integration
`claude/zealous-lamport-t99phl` @ `3bfc095ecd`. Track A (emit wasm directly) is `claude/perf-endive-jit`, a separate worker.
Status: **native proof done; wasm32 blocked on a 32-bit/UB bug (§5)**; the verdict and receipts sections are filled in as
they are measured.

## 0. The question

On the JVM, endive's JIT turns hot wasm functions into JVM bytecode (fib: 339 ms warm against 12,720 ms
interpreted). Once TeaVM compiles endive to wasm, that JIT has no JVM to hand bytecode to. Track B asks: compile
TeaVM's own compiler into the same wasm, so the JIT step runs inside the module. John's target: hosts that do not
allow compiling new wasm at runtime (Cloudflare Workers: no `WebAssembly.compile`/`instantiate` from runtime bytes).

## 1. Where things live (recon at 3bfc095ecd)

| what | where |
| --- | --- |
| endive (Chicory under its current name, `run.endive` 1.2.0, Maven Central) | pinned by `spike/chicory-selfhost/pins.sha256`; JVM uses in `hosts/jvm/deps.edn` aliases `:endive-jit`, `:endive-bench`, `:endive-point` (on `claude/bazel-w7-invs-runner`, commit `08d8abb9d3`, `hosts/jvm/src/vs/host/endive_point.clj`) |
| endive built by TeaVM | `spike/chicory-selfhost/build-runner.sh` over the TeaVM sister fork (atom.broker `multi-bodied/teavm` @ `8023e82ae`), endive patches in `spike/chicory-selfhost/endive-patches*`; `TARGET=c` = TeaVM's C backend; status in `docs/chicory-selfhost/STATUS.md` |
| TeaVM fork fixes (C backend reflection intrinsics, string pool, SecureRandom, Runtime.exit) | `spike/chicory-selfhost/sister-patches/fork/**` |
| TeaVM Bazel rule | `bazel/rules_vs/teavm/`, lane notes `lanes/teavm-rule/`, `docs/bazel-plan/w6b-teavm/` |
| teavm-driver's mailbox | `bazel-grok/teavm-driver` |
| upstream TeaVM used here | 0.14.1 from Maven Central (`~/.m2/repository/org/teavm/*/0.14.1`) |
| this lane's sources | `spike/endive-jit-teavm/` |

## 2. Feasibility: TeaVM compiled by TeaVM

Measured on the box (TeaVM 0.14.1, C target, `ejt.Build`):

- The program `ejt.TeaVMInWasm` is TeaVM's whole pipeline as a library call: class parsing (relocated ASM),
  `ClasspathClassHolderSource` with the classlib mapping, precise dependency analysis, the SSA optimizer at
  ADVANCED, and the **WasmGC backend** writing a `.wasm`. On the JVM it compiles `ejt.guest.FibMain` (recursive fib)
  to a 30,326 B WasmGC module, sha256 `743fd230…2367606`, identical across runs (first 1.9 s, warm 0.6–0.8 s).
- TeaVM compiles that program to C: **2,684 classes**, ~19.5k methods, 0 severe problems after the fixes below,
  ~20 s on the JVM; wasi-sdk 27 (clang 20) turns the C into an **11.4 MB wasm32-wasip1 module** (`-O2`, 7 min, one
  translation unit).
- What stood in the way, and what was done (each a real fix, none a stand-in):
  1. *Missing classes*: TeaVM's classlib zip support needs jzlib (added, the spike's pinned jar);
     `java.security.MessageDigest` does not exist in TeaVM's classlib (the probe stopped using it).
  2. *C backend reflection intrinsics* (`IllegalArgumentException("methodCount")`): the chicory spike's existing
     sister patches apply to upstream 0.14.1 unchanged (overlay of 7 classes + `core.c`/`core.h`).
  3. *Class-loader resources*: TeaVM's system `ClassLoader.getResourceAsStream` is JS-only natives. Patch
     (`teavm-patches/classlib/.../TClassLoader.java`): on C the system loader has no resources; the embedder hands
     TeaVM a `DirClassLoader` that reads the class path directories.
  4. *Reflective construction*: TeaVM creates `@PluggableDependency` plugins with `Class.forName` + `newInstance`,
     which an image cannot do. Patch: `org.teavm.vm.spi.CompileTimeClasses` (name → constructor) consulted first by
     `DependencyAnalyzer`; `ejt.gen.GenPlugins` (build time, JVM) scans the class path and generates the table
     (8 plugins). On the JVM the table is empty and TeaVM behaves as released.
  5. *Plugins by ServiceLoader*: installed by name in TeaVMPluginReader's order (Platform, JCL, JSO). The
     **metaprogramming plugin cannot run in-module** (it executes compile-time code through a JVM class loader);
     programs that use it (e.g. `ResourceBundle`) are out of reach for TeaVM-in-wasm.
  6. *TeaVM's C runtime on wasm32-wasip1* (`spike/endive-jit-teavm/wasi-port/`): `fiber.c` (no signals/POSIX
     timers: sleep via `nanosleep`), `memory.c` (heap from `malloc`, TeaVM's own Emscripten branch), `file.c`
     (no `pwd.h`, no `chmod`), and a **TeaVM 32-bit bug**: `arrayclass.c`'s dynamic class pool is not 8-aligned on
     wasm32 while class pointers are packed `>> 3` (trap "uninitialized element" on the first array clone). Exceptions
     use setjmp/longjmp lowered to wasm exception handling (`-mllvm -wasm-enable-sjlj`, wasmtime `-W exceptions=y`).

  7. *TeaVM C file system* (`teavm-patches/core/.../CFileSystem.java`): `getByPath` cached entries only through a
     weak reference and could return an entry the GC had just cleared (NPE in `File.length`). It now keeps a strong
     reference while the entry is returned.
  8. *Unmanaged class literals* (`teavm-patches/core/.../CodeGeneratorUtil.java`, `wasi-port/arrayclass.c`,
     `wasi-port/core.c`): TeaVM's own compiler uses `Address.class` and friends as *data* (e.g.
     `WasmGCDependencies.contributeBuffers` → `ValueType.parse`), but the C backend emits those literals as
     `teavm_getClassObject(NULL)`: a segfault natively, and on wasm32 a silent write near address 0 (the run hung
     with no output). Patch: such literals become a real, named, instance-less class created once in the dynamic
     class pool (`teavm_unmanagedClassObject`), and `teavm_getClassObject(NULL)` is guarded.

## 3. What the JIT can emit on a host with no runtime compile

A host that refuses `WebAssembly.compile` on runtime bytes leaves exactly these options:

1. **Ahead of time, at bundle time** (fastest, and possible everywhere): the guest jar is known when the bundle is
   built, so endive's build-time compiler + TeaVM run on the JVM and the guest's code ships inside the one module.
   This is not a JIT; it is the honest best answer for Cloudflare when the code is known in advance.
2. **TeaVM-in-wasm as the optimizing tier of an interpreter**: hot wasm function → endive's compiler (ASM, emits
   class bytes; no class loading needed to *produce* them) → TeaVM parser + SSA optimizer in-module (inlining,
   GVN, constant folding, loop-invariant motion) → lowered to a compact register bytecode with superinstructions,
   run by a dispatch loop precompiled into the module. No new module is instantiated. Expected gain over endive's
   stack interpreter is a constant factor (register form, fewer dispatches), not JIT speed. TeaVM's own
   `org.teavm.model.Interpreter` is not that engine: it boxes every value and calls methods by reflection.
3. **Closure compilation**: the optimized IR becomes a tree of precompiled handler functions reached through a
   `funcref` table (`call_indirect`/`call_ref`), again with no new module.
4. On hosts that *do* allow compilation (wasmtime, browsers, Node): TeaVM-in-wasm's WasmGC backend writes a module
   and the host instantiates it. But TeaVM is a whole-program compiler (class ids, vtables and the runtime are laid
   out per program), so in-module it can only produce self-contained modules; Track A's direct wasm emission is the
   better JIT there.

## 4. Risks

- Size: 11.4 MB of image plus the class files TeaVM reads (54 MB unpacked for the whole TeaVM class path; the
  reachable subset is much smaller but must ship). Cloudflare's Worker size limit is far below the unpacked set.
- Memory: TeaVM's dependency analysis is allocation-heavy; the image is configured with a 1.5 GiB heap. Workers
  allow 128 MB.
- Latency: TeaVM is a whole-program AOT compiler; a per-method JIT needs a much smaller slice (parser + SSA +
  optimizer) driven directly, not `TeaVM.build`.
- The metaprogramming plugin and anything else that needs class loading cannot run in-module.

## 5. Proof and receipts

Perf-C, 2026-11-30 ~1:10 PM ET. Machine `grok-bot-vm-524857728` (8 vCPU, 15 GiB). Sources at `902b6ad5e8`
(spike/endive-jit-teavm). **Load was 77–121 (1-min loadavg) during every run, ~25× the box's normal 3.5**: other
agents' builds. The times below are therefore upper bounds; spreads are wide for that reason.

Task in every row: `ejt.TeaVMInWasm /cp ejt.guest.FibMain <out> 1`. That is TeaVM's whole pipeline: parse the
class path, dependency analysis, SSA optimization, WasmGC backend. It compiles recursive `fib` to `fib.wasm`.

| Engine | Runs (ms) | Median | Spread | Output |
|---|---|---|---|---|
| JVM reference (JDK 21.0.13, `-Xmx3g`, cold process) | 7,914 / 51,305 / 7,922 | 7,922 | 7.9–51.3 s (load spike on run 2) | 30,326 B, sha256 `743fd230…2367606` |
| **TeaVM-compiled native image** (TeaVM C → gcc 14 `-O0`, x86-64) | 5,854 / 6,096 / 6,346 | 6,096 | ±4 % | 30,326 B, sha256 `743fd230…2367606`: **byte-identical** |
| TeaVM-compiled wasm32-wasip1 image (wasi-sdk 27 `-O2`, 12.7 MB, wasmtime 45 `-W exceptions=y`) | did not complete | – | – | see below |

At load ~3.5 the earlier JVM figures were 1.5–2.2 s cold and 0.6–0.8 s warm.

Commands (from `/tmp/ejt-work`; `TCP` is the TeaVM 0.14.1 jars from `~/.m2`, `cproot/` is one directory per jar
plus `zz-guest/`):

- JVM: `java -Xmx3g -cp "tpatch:$TCP:probe" ejt.TeaVMInWasm cproot ejt.guest.FibMain jvm-out 1`
- C generation: `java -Xmx6g -Dejt.minHeapMiB=64 -Dejt.maxHeapMiB=1536 -cp "overlay:tpatch:$TCP:jzlib-1.1.3.jar:driver:probe" ejt.Build ejt.TeaVMInWasm out-tiw-c c 2`
  This produces 2,685 classes and 19,529 methods, with 0 severe problems.
- Native: `gcc -O0 -w -o tiw-native all.c -lm -lrt -pthread`; `tiw-native cproot ejt.guest.FibMain nat-out 1`
- wasm: `clang --target=wasm32-wasip1 -O2 -D_WASI_EMULATED_{MMAN,SIGNAL,PROCESS_CLOCKS} -mllvm -wasm-enable-sjlj
  -mllvm -wasm-use-legacy-eh=false all.c -lwasi-emulated-{mman,signal,process-clocks} -lsetjmp
  -Wl,-z,stack-size=33554432 -Wl,--max-memory=4294967296`. This takes 13 min in one translation unit at this load. Per-file
  compilation fails because the sister `core.c` needs single-unit declaration order.
  Run: `wasmtime run -W exceptions=y --dir cproot::/cp --dir wasm-out::/out tiw.wasm /cp ejt.guest.FibMain /out 1 progress`

### wasm32 status (the open blocker)

- `-O2` image: starts, and the class path, TeaVM, and the Platform/JCL/JSO plugins come up in ~5 s. It then fails on
  the first class in `DEPENDENCY_ANALYSIS`: `ArrayIndexOutOfBoundsException` in
  `UnusedVariableElimination.optimize` line 63 (`used[i] = true` for `i <= parameterCount`), via
  `PreOptimizingClassHolderSource`. The same C, compiled for x86-64, does not fail. The program's variable count
  comes out smaller than its parameter count only on wasm32.
- `-O0` image: stalls before `ResourceProvider.ofClassPath` returns (> 6 min, no progress), where `-O2` takes
  seconds.
- Behaviour that differs by optimization level and by pointer width points to a 32-bit or undefined-behaviour bug in
  TeaVM's C backend or runtime. TeaVM's C target has only been exercised on 64-bit, and fix 6 was already one such bug.
  It is not a design limit. The box has no gcc multilib, so `-m32` native debugging under gdb is not available. Next is
  wasm-side bisection: `-O1`, or `-O2` with `-fno-strict-aliasing -fwrapv`, then probes in the parser.

## 6. Verdict

- **Feasible: TeaVM compiles TeaVM.** The whole pipeline, including the WasmGC backend, becomes a standalone
  TeaVM-compiled image. Eight real patches were needed, each listed in §2, and none of them is a stand-in. The image
  produces output byte-identical to the JVM, and is not slower than the JVM cold under the same load.
- **wasm32 is not proven yet.** The image builds and starts under wasmtime, but a pointer-width or optimization-level
  bug stops the compile. Until it is fixed, no in-wasmtime compile time can be claimed.
- **No-runtime-compile hosts (Cloudflare Workers):**
  - The `.wasm` that in-module TeaVM writes cannot be instantiated there, so TeaVM-in-wasm is *not* a JIT on such a host.
  - What it can be is §3 option 2 or 3: an in-module optimizing front end feeding a register-bytecode interpreter or
    closure dispatch. That gives a constant-factor gain over endive's interpreter, not JIT speed.
  - Even that is gated by §4. The image is 12.7 MB before class files. TeaVM's analysis wants a heap far above Workers'
    128 MB. TeaVM is whole-program, where a JIT needs a per-method slice.
  - The recommended route for Cloudflare is **AOT at bundle time** (§3 option 1).
  - On compile-capable hosts, Track A's direct wasm emission is the better JIT.
  - TeaVM-in-wasm is worth continuing only as a slice: parser + SSA optimizer driven per method, sized and measured
    against 128 MB.
