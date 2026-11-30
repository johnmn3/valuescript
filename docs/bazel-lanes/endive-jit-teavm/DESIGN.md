# Track B: TeaVM compiled into the wasm, for endive's JIT

Lane `claude/perf-endive-jit-teavm` (cohost; John-directed, 2026-11-30 10:09 AM ET), cut from integration
`claude/zealous-lamport-t99phl` @ `3bfc095ecd`. Track A (emit wasm directly) is `claude/perf-endive-jit`, a separate worker.
Status: **proof done**: TeaVM-compiled-to-wasm compiles fib inside wasmtime, byte-identical to the JVM (§5); verdict in §6.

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
- TeaVM compiles that program to C: **2,685 classes**, ~19.5k methods, 0 severe problems after the fixes below,
  ~20 s on the JVM; wasi-sdk 27 (clang 20) turns the C into an **12.7 MB wasm32-wasip1 module** (`-O2`, 5–13 min by load, one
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

  9. *Zeroed GC memory on WASI* (`wasi-port/memory.c`): TeaVM's GC expects its heap, region table and card table to
     start zeroed, which anonymous `mmap` guarantees. It clears the region and card tables only on a full GC. The
     malloc-backed branch (TeaVM's own Emscripten branch, reused for WASI) can return previously freed, dirty memory.
     A young GC then read stale `Region.start` values and walked the heap from odd addresses: sweep looped forever
     (wasm `-O2`) or trapped out of bounds (`-O0`). That was the "32-bit/UB" blocker. It looked like it depended on
     the optimization level, but it depended on memory contents. `GcProbe` (allocation + exceptions) reproduced it
     in 140 classes. Fix: `calloc`, the mmap contract. Proven by reproduction and not by assumption: opt-bisect at
     limit 0 still failed, and so did `#pragma clang optimize off` on every function and plain `-O0` on the new probe.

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

- Size: 12.7 MB of image plus the class files TeaVM reads (54 MB unpacked for the whole TeaVM class path; the
  reachable subset is much smaller but must ship). Cloudflare's Worker size limit is far below the unpacked set.
- Memory: TeaVM's dependency analysis is allocation-heavy; the image is configured with a 1.5 GiB heap. Workers
  allow 128 MB.
- Latency: TeaVM is a whole-program AOT compiler; a per-method JIT needs a much smaller slice (parser + SSA +
  optimizer) driven directly, not `TeaVM.build`.
- The metaprogramming plugin and anything else that needs class loading cannot run in-module.

## 5. Proof and receipts

**Proof: TeaVM, compiled by TeaVM to wasm32-wasip1, compiles `fib` inside wasmtime, byte-identical to the JVM.**
`ejt.TeaVMInWasm` runs TeaVM's whole pipeline inside the module: class-path parsing, dependency analysis, SSA
optimization, and the WasmGC backend. It reads the class path through WASI preopens and writes
`fib.wasm` = 30,326 B, sha256 `743fd23071099dda09765a59f7d08b8762d6f0b2b34a0a52cc80841e92367606`. That is the same
output as the JVM run and the native image.

Perf-C, 2026-11-30 ~1:52 PM ET. Machine `grok-bot-vm-524857728` (8 vCPU, 15 GiB). Sources at `cdbe602a5d`.
**Load: 1-min loadavg 15.7–18.1 during every row (other agents' work; the box's quiet norm is ~3.5)**. All rows ran
back to back at that load. The task is always `ejt.TeaVMInWasm /cp ejt.guest.FibMain <out> 1`. "ms" is the in-module
compile time the program measures; "wall" is the whole process.

| Engine | Runs ms (wall s) | Median ms | Spread | Output |
|---|---|---|---|---|
| **TeaVM-in-wasm** (12.7 MB, wasi-sdk 27 `-O2`, wasmtime 45.0.1 `-W exceptions=y`), fresh process each | 1,408 (3.63) / 1,016 (2.19) / 983 (2.12) | **1,016** (wall 2.19 s) | 983–1,408; run 1 cold (module load) | identical, `743fd230…` |
| TeaVM-in-wasm, one process, 3 reps | 1,240 / 1,381 / 1,497 | 1,381 | +21 % over reps (heap grows; each rep builds a new TeaVM) | identical |
| TeaVM-compiled native image (gcc 14 `-O2`, x86-64) | 1,466 (1.53) / 1,133 (1.15) / 1,070 (1.09) | 1,133 | 1,070–1,466 | identical |
| JVM reference (JDK 21.0.13, `-Xmx3g`, cold process) | 3,572 (3.80) / 4,086 (4.26) / 4,449 (4.65) | 4,086 | 3,572–4,449 | identical |

At this load, the wasm image compiles fib **about 4× faster than a cold JVM** and on par with the native image.
Earlier, quiet-box JVM figures were 1.5–2.2 s cold and 0.6–0.8 s warm; a warm JVM is still the fastest. The earlier
native `-O0` row (6.1 s median at load ~100) is superseded.

Commands, from `/tmp/ejt-work`. `TCP` is the TeaVM 0.14.1 jars from `~/.m2`. `cproot/` holds one directory per jar
plus `zz-guest/`. `overlay/` holds the sister C-backend classes plus `wasi-port/*.c|h`. `tpatch/` holds the compiled
`teavm-patches`.

- C generation: `java -Xmx6g -Dejt.minHeapMiB=64 -Dejt.maxHeapMiB=1536 -cp "overlay:tpatch:$TCP:jzlib-1.1.3.jar:driver:probe" ejt.Build ejt.TeaVMInWasm out-tiw-c c 2`
  This produces 2,685 classes and 19,529 methods, with 0 severe problems.
- wasm: `clang --target=wasm32-wasip1 -O2 -D_WASI_EMULATED_{MMAN,SIGNAL,PROCESS_CLOCKS} -mllvm -wasm-enable-sjlj
  -mllvm -wasm-use-legacy-eh=false all.c -lwasi-emulated-{mman,signal,process-clocks} -lsetjmp -Wl,--stack-first
  -Wl,-z,stack-size=33554432 -Wl,--max-memory=4294967296`. It is one translation unit and builds in 4m50s at load ~13.
  `--stack-first` makes a stack overflow trap instead of overwriting data.
- Run: `wasmtime run -W exceptions=y --dir cproot::/cp --dir wasm-out::/out out-tiw-c/tiw.wasm /cp ejt.guest.FibMain /out 1`
- Native: `gcc -O2 -w -o tiw-native2 all.c -lm -lrt -pthread`; `tiw-native2 cproot ejt.guest.FibMain nat-out 1`
- JVM: `java -Xmx3g -cp "tpatch:$TCP:probe" ejt.TeaVMInWasm cproot ejt.guest.FibMain jvm-out 1`
- Reproducer: `ejt.GcProbe 2000 [nothrow]`, generated with a 16–64 MiB heap. JVM = native = wasm:
  `8434363904016372607`, or `5764664410110850929` with `nothrow`.

Not measured: the module's peak linear memory. The image reserves a 1.5 GiB maximum heap, with 64 MiB initial.
`fib.wasm` itself is WasmGC and imports the TeaVM JS runtime, so it is checked by hash against the JVM, not executed.

## 6. Verdict

- **Proven: TeaVM compiles TeaVM, and the result runs as wasm.**
  - TeaVM's whole pipeline, including the WasmGC backend, becomes a 12.7 MB wasm32-wasip1 module.
  - Inside wasmtime it compiles `fib` in a median ~1.0 s at load ~17, byte-identical to the JVM.
  - It took nine real patches (§2), with no stand-ins. Two of them are general TeaVM C-backend bugs that any
    32-bit or WASI user would hit: the dynamic class pool alignment and the zeroed-memory contract. One is a bug in
    any C-target program that uses unmanaged class literals as data.
- **No-runtime-compile hosts (Cloudflare Workers):**
  - The `.wasm` that in-module TeaVM writes cannot be instantiated there, so TeaVM-in-wasm is *not* a JIT on such a host.
  - What it can be is §3 option 2 or 3: an in-module optimizing front end feeding a register-bytecode interpreter or
    closure dispatch. That gives a constant-factor gain over endive's interpreter, not JIT speed.
  - It remains gated by §4. The module is 12.7 MB before class files. TeaVM's whole-program analysis needs heap far
    above Workers' 128 MB (unmeasured; see above). TeaVM is whole-program, where a JIT wants a per-method slice.
  - Recommendation for Cloudflare: **AOT at bundle time** (§3 option 1).
  - On compile-capable hosts, Track A's direct wasm emission is the better JIT.
  - Worth continuing only as a slice: parser + SSA optimizer driven per method, measured against 128 MB. The pieces
    proven here (C target → wasm32-wasip1, WASI runtime port, compile-time plugin table) carry over to that slice.
