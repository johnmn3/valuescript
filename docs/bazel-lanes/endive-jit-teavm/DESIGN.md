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

Peak linear memory: measured in §7 (1,758,461,952 B with this 64..1536 MiB heap, nearly all of it the reserve).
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
  - It remains gated by §4. The module is 12.7 MB before class files. TeaVM-in-wasm with its heap capped at 16..64 MiB
    peaks at 116,195,328 B (§7). TeaVM is whole-program, where a JIT wants a per-method slice.
  - Recommendation for Cloudflare: **AOT at bundle time** (§3 option 1).
  - On compile-capable hosts, Track A's direct wasm emission is the better JIT.
  - Worth continuing only as a slice: parser + SSA optimizer driven per method, measured against 128 MB. The pieces
    proven here (C target → wasm32-wasip1, WASI runtime port, compile-time plugin table) carry over to that slice.

## 7. The per-method slice, sized for 128 MB (John, 1:59 PM: "Continue Track B toward a per-method TeaVM slice sized for 128 MB")

### 7.1 Baseline: where the whole module's memory goes

On the TeaVM C target the GC heap's *maximum* is reserved up front: `teavm_initHeap(min, max)` allocates the heap
(max), a GC work area (max/16), and the region and card tables. On wasm32 that reservation is calloc'd linear memory,
and linear memory never shrinks. Peak linear memory is measured black-box: `ejt.slice.MemPeak` bisects
`-W max-memory-size` in 64 KiB pages for the smallest limit the run still passes under. Heap use is the program's own
`heapPeak`, the largest `Runtime.totalMemory()` sampled at every phase.

| Module (task: compile whole `fib`) | Heap min..max | heapPeak (used) | Linear peak | Output |
|---|---|---|---|---|
| TeaVM-in-wasm, as proven in §5 | 64..1536 MiB | 67,108,864 B (never grew past min) | **1,758,461,952 B** (26,832 pages) | `743fd230…` |
| TeaVM-in-wasm, heap capped | 16..64 MiB | 29,881,640 B | **116,195,328 B** (1,773 pages) | `743fd230…` |
| **Per-method slice** (§7.2), every method of §7.3 | 4..32 MiB | 4,194,304 B (never grew past min) | **47,644,672 B** (727 pages) | byte-identical to the JVM |

The baseline's 1.64 GiB is the reservation, not use: the compile uses its 64 MiB minimum. Capping the reserve alone
already brings the *whole* compiler under 128 MB for fib: 110.8 MiB of which 42.6 MiB is the module's initial memory
(32 MiB stack + data). The slice needs 45.4 MiB, of which 11.3 MiB is initial (8 MiB stack) and 34 MiB is the 32 MiB
heap reserve plus its work area; it uses 4 MiB of heap.

**Port bug found by this measurement (fixed in 7380d4a7b3, fix 10).** `teavm_virtualAlloc` was a bare `calloc`. When
linear memory is at its limit (a runner's cap, or a Worker's), it returned NULL and TeaVM placed the heap or work area
at address 0. Under `--stack-first` that is the bottom of the stack, and the run went on silently. The first
bisection "fit" the slice in 181 pages despite a 32 MiB heap cap. A failed reserve now prints
`TeaVM heap: cannot reserve N bytes of linear memory` and aborts. Every peak above was measured after the fix; the
receipts in 7a8180a0c5 are void.

### 7.2 Design: one method, no dependency analysis, no plugins

`spike/endive-jit-teavm/slice/ejt/slice/MethodSlice.java`
(`MethodSlice <class-file> <method> <descriptor> <out.wasm> [reps]`) drives TeaVM's per-method pieces directly. It
never calls `TeaVM.build`.

1. **Parse.** The relocated ASM `ClassReader` builds a `ClassNode`, then `Parser.parseMethod` gives the SSA
   `Program`: unreachable-block removal, irreducible-graph splitting and phis are all TeaVM's own code. The unit is the
   hot method plus, transitively, the static methods of its class that it calls. Any call leaving the class is
   refused.
2. **Optimize.** TeaVM's ADVANCED per-method passes, in `TeaVM.getOptimizations` order, run to a fixed point:
   RedundantJump, ArrayUnwrapMotion, ScalarReplacement, LoopInvariantMotion, RepeatedFieldRead, GVN, RedundantNullCheck,
   ConstantCondition, UnusedVariable, ClassInit, UnreachableBasicBlock, RedundantPhi.
   - Their context is a one-class `ClassHolderSource` and a `ClassHierarchy` over it.
   - `getDependencyInfo()` throws, because none of these passes reads it (proven by every run).
   - SystemArrayCopy is a C-target pass and is left out.
3. **Allocate and decompile.** TeaVM's `RegisterAllocator`, then `Decompiler.decompileRegular` (with its AST
   optimizer) produce structured statements with typed variables.
4. **Lower.** `SliceLowering.java` maps the AST onto TeaVM's own wasm expression model (`org.teavm.backend.wasm.model`),
   which `WasmBinaryRenderer` writes. The subset is static methods over primitives:
   - arithmetic and bitwise ops, comparisons, `lcmp`/`fcmpl`/`fcmpg`, primitive casts;
   - `if`, loops with labelled `break`/`continue`, fall-through `switch` (`br_table`), `&&`/`||`/`?:`, calls within
     the unit.
   - Java semantics wasm lacks are spelled out:
     - `MIN / -1` gives `MIN` and `MIN % -1` gives `0` (wasm traps on both);
     - float-to-int casts use `trunc_sat` (NaN → 0, saturating);
     - `i2b`/`i2s`/`i2c` are emitted explicitly;
     - long shift counts are widened.
   - Division by zero traps; the host maps the trap to ArithmeticException.
   - Everything else is refused by name (`UnsupportedInSlice`). Such a method stays on the tier below; it is never
     compiled wrongly. Refused: objects, fields, arrays, exceptions, monitors, calls leaving the unit, a `<clinit>`.
5. **Build.** The slice is built with the same C target to wasm32-wasip1. The output wasm has no imports, so any wasm
   runner can load it.

| | Whole TeaVM-in-wasm | Slice |
|---|---|---|
| Classes / methods compiled into the module | 2,686 / 19,540 | **1,074 / 9,262** |
| Plugins installed at run time | Platform, JCL, JSO (+ the generated compile-time class table) | **none** |
| Class path read at run time | the whole TeaVM + classlib class path (54 MB unpacked) | **the one guest class file** |
| Module | 12,740,246 B (gzip -9 2,538,601) | **4,641,927 B**; stripped 4,192,138 B (gzip -9 **868,191**) |
| Heap / stack configured | 64..1536 MiB / 32 MiB | 4..32 MiB / 8 MiB; link-time `--max-memory=134217728` |

### 7.3 Proof

- **Semantics.** `SliceCheck` runs on the JVM over a guest (`slice/ejt/guest/SliceOps.java`) of 19 methods and
  117 cases (`SliceCheck <class> <name> <work> wasmtime`). Each case compiles the method through the slice, runs
  the emitted module (`--invoke`) and compares with the same method run on the JVM. A Java ArithmeticException
  must be a wasm trap. Result: **117 / 117 equal**. The cases cover:
  - fib, int and long div/rem including `MIN/-1` and `/0`, `lcmp`, d/f compares including NaN and `-0.0`;
  - saturating casts (`±1e19`, NaN), narrowing, shift counts of 0/31/32/63/64/77/-1;
  - labelled nested loops, a fall-through switch, recursion and same-class calls, `&&`/`||`/`!`;
  - float and double loops, and 64-bit mixing.
- **Byte identity.** With the slice module as the last argument, `SliceCheck` compiles every method a second time
  *inside* the slice module, under `-W max-memory-size=134217728`. **19 / 19 are byte-identical** to the JVM compile.
  One fix was needed first (2f4d1ea831): scratch locals were named from `WasmType.toString()`, which TeaVM's classlib
  renders differently from the JVM.
- **Second runner.** VS's own runner (`vs-aot`: Endive → C, `spike/chicory-selfhost/aot`) runs the same `slice.wasm`.
  fib, loops, dcmp, lcm, sw, casts and mix are byte-identical to the JVM compile.
- **Peak memory.** `-Dejt.bisectMemory=true` gives 727 pages = 47,644,672 B for every one of the 19 methods.

Perf-C, 2026-11-30 2:40–3:00 PM ET, `grok-bot-vm-524857728` (8 vCPU), **load 15–35 (other agents)**, sources at
7380d4a7b3 plus this commit. wasmtime 45.0.1 and `vs-aot` were built from this tree.

| Measure | Runs | Median |
|---|---|---|
| Slice compile *inside the module* (its own clock), 7 reps in one process: fib / loops / lcm / dcmp / mix | fib 1,0,0,0,0,0,0 ms; loops 2×7 ms; lcm 1–5 ms; dcmp 2–16 ms; mix 1–2 ms | ≤ 6 ms each |
| Slice process, wasmtime, no runner cache (`-C cache=n`), fib | 1.294 / 1.222 / 1.229 s | 1.23 s (≈ all module compile) |
| Slice process, `vs-aot`, native object built, fib | 0.054 / 0.071 / 0.068 s | 0.068 s |
| Slice, first `vs-aot` run (native build of the 4.6 MB module, once per module) | 50.0 s | — |
| Whole TeaVM-in-wasm 64..1536, fib, plain .wasm | 999 / 953 / 1,026 ms (wall 2.18 / 2.15 / 2.14 s) | 999 ms |
| Whole TeaVM-in-wasm capped 16..64, fib, plain .wasm | 1,318 / 1,222 / 1,607 ms (wall 1.49 / 1.38 / 1.76 s) | 1,318 ms |

### 7.4 Precompiled and cached, runner-neutral (John, 2:00 PM and 2:31 PM)

The compiler and runtime ship precompiled: the slice is a wasm module built ahead of time, and the cache holds its
**output**, a plain `.wasm` keyed by content. It is not any runner's native format.

`spike/endive-jit-teavm/launch/ejt-slice.vs`:
`ejt-slice <class-file> <method> <desc> --slice <slice.wasm> [--path <class-dir>]… [--aot-wasmtime] -- <runner argv…>`

- **Cache location.** `$EJT_SLICE_CACHE`, else `${XDG_CACHE_HOME:-~/.cache}/vs/ejt-slice`.
- **Key: every input.** Primary `sha256("slice:<sha slice module>\nclass:<sha class file>\nmethod:<name><desc>\npath:<dirs>\n")`.
  `<primary>.deps`, written on a miss from the slice's `<out>.deps`, lists `<sha> <path>` of every class file the
  unit read from the `--path` dirs (endive's `CompiledMachineShaded`, `OpcodeImpl`, …). A hit needs each to hash as
  recorded; the entry is `<sha256(primary \n manifest)>.wasm`. A changed slice, class, helper class or method is a
  new key, never a stale hit. Not caught: a new file that would shadow a listed one from an earlier `--path` dir.
- **Stat memo.** Each file's sha is kept at `<cache>/memo/<dev.inode.size.mtime-ns>` (the rule of
  `vs.toolchain.image` and vs-aot's digest), so a lookup hashes nothing it has hashed before, the 5.2 MB slice
  module included. Relative paths resolve against `$PWD`; an unreadable slice or class exits 66. (Bug found while
  measuring: under `--dir /::/` a relative `--slice` read as missing, hashed as nil, and the key no longer moved
  with the module. Fixed in the same commit.)
- **Miss.** Runs the slice once on *the caller's runner* (`{MODULE} {CLASS} {METHOD} {DESC} {OUT}` substituted into
  its argv) and publishes the output by rename.
- **Hit.** Runs nothing.
- **`--aot-wasmtime`.** The optional layer beside the neutral cache, off by default: it loads the slice from
  wasmtime's image via `vs.toolchain.image` (Track A's law). Nothing else in Track B depends on `.cwasm`. The earlier
  `.cwasm`-only `ejt-cwasm.vs` (2f4d1ea831) is removed.

Receipts, launched as `vs-aot --host --inherit-env --dir /::/ ejt-slice.wasm …`:

| Path | Runs (tool lookup ms · runner ms · wall s) |
|---|---|
| hit, fib | 131·0·0.416 / 73·0·0.351 / 60·0·0.181 / 61·0·0.184 / 118·0·0.399 (median wall 0.351 s) |
| miss, fib, runner `wasmtime run -W exceptions=y --dir /::/` | 122·84·0.535 / 134·133·0.514 / 115·123·0.497 (median 0.514 s) |
| miss then hit, loops, runner `vs-aot --dir /::/` | 121·48 then 128·0 |

The cached entry for fib is byte-identical to the JVM compile (`1c9afbd1…`). The tool's lookup (60–134 ms) was mostly
hashing the slice module on every call; the stat memo removes it.

**Stat memo, measured** (2026-11-30 4:58–5:00 PM ET, **load 38–40 from other agents**, n = 7 each, endive's
generated `func_100` of `fx/prog.wasm` with `--path` gen + endive runtime, the 4..32 slice at 5,206,782 B, cache
hit, `vs-aot --host --inherit-env --dir /::/ ejt-slice.wasm …`; "no memo" removes `<cache>/memo` before each run):

| Hit | Tool lookup ms (median) | Wall ms (median) |
|---|---|---|
| stat memo | 2 / 3 / 3 / 7 / 7 / 8 / 13 (**7**) | 239 / 288 / 299 / 305 / 308 / 312 / 470 (**305**) |
| no memo (hash slice + class + 2 deps) | 95 / 133 / 146 / 151 / 166 / 173 / 212 (**151**) | 259 / 398 / 417 / 444 / 452 / 461 / 524 (**444**) |

- A miss after the change: lookup 109 ms (first hash) + slice run 204 ms on wasmtime; output 1,083 B, 7 functions,
  4 imports, heap 4,194,304 B, byte-identical to the entry made by the pre-memo tool.
- Staleness: a byte-for-byte copy of the slice at another path hits (same sha, new stat, rehashed once). The
  same copy with a 4-byte custom section appended misses and gets a new key; its output is identical.
- The rest of the hit's wall time (about 0.3 s under this load) is the vs-aot launch of the 4.4 MB tool, not the
  cache.

### 7.5 Gaps

- **The subset.** Endive's generated hot methods take `Memory`/`Instance` objects and read fields and arrays. The slice
  refuses them today. Next is a lowering of the instance/memory model: fields as linear-memory offsets, arrays as
  bounds-checked loads and stores, with the calls those methods make on their own runtime. That decides whether the
  slice reaches endive's real code. fib's hot method and the §7.3 guest are what is proven.
- **Exception handling.** The slice module (like the whole one) needs wasm exception handling, which wasi-sdk uses for
  `setjmp`/`longjmp` (`-mllvm -wasm-enable-sjlj`). wasmtime (`-W exceptions=y`) and `vs-aot` both run it. A runner
  without EH needs another lowering of TeaVM's C exceptions. The emitted per-method modules are plain MVP wasm and do
  not need EH.
- **Reserve.** The 4..8 MiB build is about 20.4 MiB of linear memory (§7.6). Its fault at the heap cap was a TeaVM GC
  bug, found and fixed in §7.7; at the cap the slice now either finishes or aborts with TeaVM's out-of-memory message.
- **Measurement tooling.** `SliceCheck` and `MemPeak` take wasmtime as the measuring runner. The tool `ejt-slice`
  itself is runner-neutral.

### 7.6 Endive's object model through the slice (John, 3:02 PM round)

Endive 1.2.0 (`MachineFactoryCompiler`, one function per class) emits each wasm function as
`static <ret> func_N(<wasm params>, Memory, Instance)`, calling helpers in `CompiledMachineShaded` and
`run.endive.runtime.OpcodeImpl`. `EndiveModel.java` documents the whole ABI. The slice lowers it to a
**runner-neutral** module:

- **Memory.** An imported shared `env.memory`, limits [0, 65536 pages]. `Memory.read*`/`write*` become wasm loads and
  stores; `pages()` becomes `memory.grow 0`. TeaVM renders a shared import with max = min, so `MethodSlice`
  re-encodes the limits.
- **Atomics** go through `env.atomic.<method>` host imports, because TeaVM's wasm model has no atomic ops.
- **Instance.** `env.global_get(i32)->i64` and `env.global_set(i64, i32)` for globals, `env.interrupt()` for
  `checkInterruption`.
- **Calls.** Other generated functions are imports `f.func_M` (wasm params only). `OpcodeImpl` and the other helpers
  are compiled into the unit.
- **Erasure.** The `Memory`/`Instance` parameters are erased. The `memCopyWorkaround` flag folds to `false`
  (its lambdas end at `OpcodeImpl.I32_GE_U/LT_U`). Throwing a trap exception becomes `unreachable`.

**JVM equivalence.** `SliceEquiv` runs each method on two forked endive instances, the JVM's generated method against
the slice's module bound in endive. The forks get copied memory, globals and dropped segments, and WASI with a fixed
clock, `Random(0)` and captured output. Each hot function is checked at calls 1, 2, 4, … of a real run.

| Program | Hot functions compiled | Checks | Notes |
|---|---|---|---|
| fib (`fx/fib.wasm`) top 15 | 15 / 15 (247–2,720 B, 1–15 functions, 2–20 imports) | **90 / 90 equal** | |
| mini-core top 40 | 39 / 40 | **234 / 234 equal** | `func_664` refused (`Memory.copy`) |
| negative control (`-Dejt.control`) | | **4 / 4 DIFF** | the harness catches a wrong slice |

`SliceOps` still passes 117 / 117. Over every generated function, `SliceCoverage` compiles **97.2%** of fib's and
mini-core's. Most refusals are copy/fill, tables and exceptions; there is one TeaVM failure.

**In-wasm byte identity, under 128 MB.** The slice was built to wasm with the `.deps` change (3:30–3:50 PM ET, load
12–75 from other agents):
- **C generation.** TeaVM 0.14.1 C target, `ejt.Build ejt.slice.MethodSlice out c 2`: 1,111 classes, 9,407 methods,
  0 severe, 18–24 s.
- **Compile.** wasi-sdk 27 (clang 20.1.8) with the §5 flags plus `-Wl,-z,stack-size=8388608
  -Wl,--max-memory=134217728`: 85–149 s.
- **Run.** `wasmtime run -W exceptions=y -W max-memory-size=134217728 --dir /::/ slice.wasm <class> <func> <desc>
  <out> 1 <gen-classes> <endive-runtime-classes>`. Each output is compared byte for byte (`cmp`) with the JVM
  compile of the same method.

| Build | slice.wasm | fib (15) | mini-core (39) | Heap peak |
|---|---|---|---|---|
| heap 4..32 MiB | 4,387,143 B | **15 / 15 byte-identical** | **39 / 39 byte-identical** | 4,194,304 B for every fib unit; 12,156,416 B for the largest, mini-core `func_199` (5,232 B out) |
| heap 4..8 MiB | 4,387,141 B | **15 / 15 byte-identical** | 38 / 39, see below | 8,388,544 B on `func_199` (GC running at the cap) |

- **Speed in wasm (4..32).** Compile time 0–36 ms on fib units, by the module's own clock. A process takes 65–129 ms
  wall once wasmtime's own cache holds the module (the first run was 1,447 ms).
- **`func_199` speed.** 166–171 ms at 4..32; 191–199 ms at 4..8, where the GC is pinned at the cap.
- **Memory.** Every run used at most 128 MiB (`max-memory-size` cap). The 4..8 build's linear memory at the fault was
  0x1470000 = 21,430,272 B (20.4 MiB), as §7.5 predicted (about 21 MiB).

**The 4..8 MiB fault.** With the heap at its 8 MiB cap, `func_199` either finishes byte-identical or traps with
`out of bounds memory access` at wasm address 0x91b5ae80 (exit 134). Which one depends only on the output-path
string:
- `…/mc8b-func_199.wasm`: fails 3 / 3.
- `…/y199-8-1.wasm`: passes 5 / 5.
- 4..32: passes on both paths.

So a few bytes of allocation decided whether the GC, near its cap, handed out a wild pointer. Root cause and fix: §7.7.

### 7.7 The heap-cap fault: root cause and fix (TeaVM 0.14.1 GC)

**Root cause.** A bug in TeaVM's own `org.teavm.runtime.GC`, not in our WASI port. During defragmentation,
`calculateRelocationTargets` walks the heap and records where the heap's last chunk is (`lastChunk`). When the
relocation records run out (free space is scarce, which is exactly the regime near the cap), it finishes the walk in
a second loop that leaves the remaining live objects in place, but that loop never updates `lastChunk`. So
`lastChunk` still points at an earlier free chunk or object. The next heap growth (`resizeHeapConsistent`) then
extends that earlier free chunk by the growth size, or writes a new free-chunk header after that earlier object:
either way it declares **live objects free**. The allocator later hands them out again and the program reads a wild
pointer (the wasm trap at 0x91b5ae80). Whether it hits depends on the exact allocation pattern, hence the
output-path dependence.

**Fix.** `teavm-patches/core/org/teavm/runtime/GC.java`: upstream 0.14.1 plus one line, `lastChunk = object` for
each live object the second loop keeps in place (marked "Track B fix"). It is compiled into `tpatch-gc/` ahead of
`tpatch/` on the C generation class path.

**Evidence (first pass, 2026-11-30 ~6:00–6:20 PM ET, load 40–125 from other agents).**
- Native x86-64 diagnostic build (`gcc -O1 -DTEAVM_MEMORY_TRACE=1`, TeaVM's heap map that checks every allocation
  lands on memory the GC said was free), 4..8 MiB, `func_199`, five output paths: **before** the fix every run
  reports `[GC] memory supposed to be free at: …` and then crashes (SIGSEGV); **after** it, zero reports on all
  five, and the run ends in TeaVM's clean `Application crashed due to lack of free memory` (64-bit objects need
  more than 8 MiB for this unit).
- wasm32 (wasi-sdk 27, the §7.6 flags), 4..8 MiB, wasmtime 45.0.1: `func_199` byte-identical to the JVM compile
  on all five output paths, including the formerly failing `…/mc8b-func_199.wasm`; heap peak 8,211,196–8,388,356 B.

**Receipts after the fix (2026-11-30 6:15–6:30 PM ET, load 17–112 from other agents, wasmtime 45.0.1
`-W exceptions=y -W max-memory-size=134217728`, sources at 0dead483f0).** Builds: `out-slice8f` (4..8 MiB,
5,206,793 B) and `out-slice32f` (4..32 MiB, 5,206,796 B), C generated with `tpatch-gc` first on the class path.
- **4..8 MiB, all 54 units** (fib top 15 + mini-core top 40 minus `func_664`, re-profiled with `SliceEquiv profile`;
  the same lists as §7.6): **54 / 54 byte-identical** to the JVM compile. Largest heap peak 8,387,784 B
  (`func_199`).
- **Stress past the cap, 4..32 MiB:** mini-core `func_4382` (16,856 B out on the JVM) and `func_4997` (12,945 B)
  need more than 32 MiB of heap. Both, on two output paths each: exit 134 with
  `Application crashed due to lack of free memory` and a wasm backtrace ending in `abort` ←
  `GC.getNextChunk`; no `out of bounds` trap. `func_8127` runs right at the cap (heap peak 32,011,476 and
  33,554,184 B) and is byte-identical. `func_199`: byte-identical, heap peak 12,156,192–12,156,256 B (as in §7.6).
- Native x86-64 builds of the same C agree: the stress units abort with the same message (exit 134). (Only the
  `TEAVM_MEMORY_TRACE` diagnostic build then segfaults, inside TeaVM's own out-of-memory heap dump, which reads
  8 bytes per field past the heap's end; that dump is compiled only into the diagnostic build.)

**Second runner, `vs-aot` (7:22–7:25 PM ET, load ~130; `VS_AOT_CACHE` in the lane scratch; its native build of
the 4..8 slice took 58 min at this load, against 50 s quiet):**
- 4..8 MiB, all 54 units: **54 / 54 byte-identical**; `func_199` on three output paths (including
  `…/mc8b-func_199.wasm`): byte-identical, heap peak 8,388,180–8,388,356 B.
- Stress past the 8 MiB cap, on both runners: `func_4382`, `func_4997`, `func_8127` each exit 134 with
  `Application crashed due to lack of free memory` (`vs-load: trap: unreachable` / wasmtime's `abort` backtrace),
  no out-of-bounds trap.
- Not run: the >32 MiB stress on a `vs-aot` build of the 4..32 slice (another native build of the module; the
  wasmtime run above covers 4..32).

### 7.8 Bulk memory: `Memory.copy` and `Memory.fill` (d8bef05bcd)

`SliceLowering` now lowers `Memory.copy(dest, src, n)` to wasm `memory.copy` and `Memory.fill(value, from, to)`
(reached through `Shaded.memoryFill`, `to = from + n`) to `memory.fill from, value, to - from`, both on the
imported `env.memory`. Equal by construction at the edges, for memories under 2 GiB (endive's limit, as for plain
loads): endive's `checkBounds(off, n, size)` throws for `off < 0`, `n < 0`, `off > size` or `off + n > size`
(computed in long), before writing a byte, which is wasm's trap rule on the unsigned operands; `to - from == n` in
two's complement; overlap is memmove on both sides. `memory.init` stays refused: its segments belong to the
program's instance, and the one mini-core unit that uses it (`func_10017`) is refused anyway (virtual call on
`WasmException`), so no lowering of it could be proven yet.

Receipts (2026-11-30 6:50–7:13 PM ET, load 66–135 from other agents):
- **Coverage.** Of mini-core's 13 generated functions that use bulk memory ops, 12 now compile (8 with
  `memory.copy`, 4 with `memory.fill`, `func_677` both); all 12 pass `wasm-validate --enable-threads`.
  `func_664` (hot, top 40): 1,182 B, 6 functions, 6 imports.
- **JVM equivalence** (`SliceEquiv check`, mini-core, those 12 functions): only `func_664` (copy) and `func_665`
  (fill) run in the program; **16 / 16 equal** (8 each, calls 1–128). An earlier run over the top 40 with 6 checks
  each gave `func_664` 6 / 6 equal before the box's OOM killer ended it.
- Not yet measured: the in-wasm byte identity of `func_664` (needs a slice.wasm rebuilt from these sources).

### 7.9 4..8 MiB is the default build

`ejt.Build ejt.slice.MethodSlice …` now defaults the C heap to **4..8 MiB** (other mains keep 4..128;
`-Dejt.minHeapMiB`/`-Dejt.maxHeapMiB` still override). Rebuilt from these sources (7:25–7:36 PM ET, load 20–75):
C generation 74 s (1,113 classes, 0 severe), wasi-sdk 27 `-O2` 491 s, `slice.wasm` 5,226,738 B,
sha256 `827e90e8…7c000b`. On wasmtime 45.0.1, every unit's in-wasm output is **byte-identical** to the JVM compile:
**66 / 66**, i.e. the 54 hot units (whose JVM outputs did not change with the bulk-memory lowering) plus the 12
bulk-op units, `func_664` among them (1,182 B, compiled in 73 ms by the module's own clock, heap 4,194,304 B).
Largest heap peak 8,387,760 B (`func_199`).

### 7.10 End to end: slice-compiled hot functions in a plain wasm host (John, 7:24 PM round)

**The flow that is real today: ahead of time, at bundle time.** It runs on any runner, the Cloudflare model included,
because nothing is instantiated at run time.

1. Endive (on the JVM, at bundle time) generates the program's per-function classes.
2. `ejt-slice.vs` (§7.4, the runner-neutral cache) compiles each hot `func_N` with the slice (the default 4..8 build,
   `slice.wasm` sha `827e90e8b291…`, 5,226,738 B) on wasmtime. The output is one `.wasm` per method.
3. `link/ejt-link.c` (a static linker, C) links those units into the VS program's own module.
   - It resolves each unit's imports into that module: `env.memory` becomes its memory, and
     `i32.const k; call env.global_get/global_set` becomes `global.get/set k` plus a widen or narrow.
     `env.atomic.*` becomes helpers with `0xFE` ops, `f.func_M` a direct call, and the `env.interrupt` poll is dropped.
   - The program's `func_N` body then forwards to the unit.
   - A unit is refused, and the original body kept, when it has globals, tables or data of its own, an unknown
     import or opcode, or a non-constant global index. TeaVM also gives a unit that never touches memory an empty
     memory of its own (0 pages). That memory is allowed when the unit's code has no memory op.
4. The result is one standalone module. The run uses no JVM and no instantiate.

**Measured 2026-11-30, 7:30–7:50 PM ET** (load 14 for the wasmtime runs, 23–60 for vs-aot):

| | fib (`fx/prog.wasm`) | mini-core (`fx/mini.wasm`) |
|---|---|---|
| units linked | 15 / 15 hot | 51 / 51 (39 hot + 12 bulk-op) |
| functions appended, size | 84, 1,840,099 → 1,842,391 B | 261, 1,842,479 → 1,849,058 B |
| `wasm-validate --enable-threads --enable-exceptions` | valid | valid |
| output | `196418` | `:mini.core/ok`, the same bytes as the original |
| wasmtime warm wall, median n=6, original → linked | 107 → 223 ms | 74 → 109 ms |
| vs-aot warm wall, median n=5, original → linked | 75 → 316 ms | 76 → 154 ms |
| peak RSS (wait4 rusage), wasmtime / vs-aot | 36.0 / 12.6 MB, both builds | 36.1 / 12.8 MB, both builds |
| guest memory | passes with `-W max-memory-size` = 128 MiB **and** = 17,235,968 B (its initial 263 pages): no growth | same |
| bundle: slice misses (sum of slice runs) | 1,481 ms | 5,541 ms |
| bundle: all hits | 2.5 s for 15 (vs-aot launch of the tool) | 9.1 s for 51 |
| bundle: `ejt-link` | 18 ms | 19 ms |

- The cache-fed bundle is byte-identical to the one linked from §7.9's in-wasm outputs.
- vs-aot's first run of each module includes its native build: about 100 s for each of the four, built two at a time
  at load 60.
- **Negative control:** the linked code is what runs. Linking `func_48`'s unit in place of `func_654` (same type)
  makes fib hang; it was killed at 60 s.

**It is slower, and why.** The slice re-lowers endive's JVM form of code that was already wasm.

- Every `OpcodeImpl` helper stays a call: `I32_EQZ`, `I32_GE_S`, and the bounds-checked read wrapper.
- The slice's TeaVM pass list (§7.2) has no `Inlining`, and neither Cranelift nor vs-aot inlines across functions.
- The lever is TeaVM's `Inlining` pass in the slice, or an inliner in `ejt-link`. It is not done yet.

**Gaps (not faked):**

- **Runtime instantiate.** Compiling in the same process and then instantiating the result needs an embedder with an
  instantiate call, such as the C host on the wasmtime C API (`term/hosts/c/vs-embed.c`). A wasm module cannot
  instantiate a module, and `vs-load` does not link several modules. No such host exists yet, so the runtime flow is
  not demonstrated.
- **Endive at run time.** Endive's compiler (JVM classes, about 200 reflection sites) is not in wasm, so class
  generation is still JVM at bundle time. In a plain wasm host the program is already native wasm. The slice tier
  pays off only once endive itself (interpreter + compiler) runs in wasm, which needs a patched endive compiler build
  under TeaVM.

### 7.11 Matching the program's speed: what `ejt-link` does to the units' helpers (John, 7:51 PM round)

The slice is unchanged (4..8, `827e90e8b291…`). All 66 test-method units are still byte-identical to the JVM
compile (rechecked 8:04 PM ET). Everything below is in the linker, applied to a unit's own code. `--no-inline` and
`--no-intrinsics` turn the steps off for A/B runs.

1. **OpcodeImpl as opcodes.** A unit function named `run.endive.runtime.OpcodeImpl.X<desc>` (the unit's name section,
   exact descriptor) is called as wasm op X. Endive defines OpcodeImpl.X as wasm's X. The slice's bodies, read off
   the units, are:
   - EQZ/EQ/NE/LT_S/GT_S/LE_S/GE_S/I64_EQ: `if (cmp) 0 else 1` on the opposite comparison.
   - LT_U/GT_U/LE_U/GE_U: `Integer.compareUnsigned` (`gt_u - lt_u` compared with 0). The Shaded
     `i32_ge_u`/`i32_lt_u` forward to them.
   - DIV_U/REM_U: `if (b) a op b else unreachable`, which is wasm's own trap on zero.
   - ROTR: `(v >>> c) | (v << (32 - c))`, with the JVM's 5-bit shift masks.
   - I64_EXTEND_I32_U: the op itself.
2. **`pages()` as `memory.size`.** The slice lowers `pages()` as `i32.const 0; memory.grow` because TeaVM's wasm model
   has no memory.size. On a shared memory a grow takes the runner's grow lock; it was the largest single cost
   (`func_767`: 119 → 75 ms cpu alone).
3. **The atomic alignment check dropped.** `memoryAtomic*` compiles as `ptr = getAddr(…); if (ptr % W != 0)
   unreachable; env.atomic.op(ptr, …)`. A wasm atomic of width W traps on that same condition. The check is dropped
   only on the exact token shape (documented in `ejt-link.c`), with W equal to the width of the atomic import it guards.
   That covered 5/5 in fib and 18/18 in mini-core.
4. **Inlining.** After linking, an appended function with code of at most 96 B, at most one result and numeric locals
   is inlined at every call:
   - The arguments and the callee's own locals go to fresh caller locals; the callee's locals are zeroed, as a call
     would start them.
   - The callee's body runs in `block <result>`, and each `return` becomes `br` to that block.
   - There are 3 rounds, and a function is never inlined into itself.
   - The program's `func_N` then takes the unit's `func_N` body itself instead of a forwarding call.

**Measured** with `wait4` rusage (cpu = user + sys) and wall, wasmtime `-W max-memory-size=134217728`, all files
interleaved, n = 15 each, 2026-11-30:

| wasmtime, 8:07 PM ET, load 53–65 | cpu median ms | wall median ms | peak RSS |
|---|---|---|---|
| fib: original / linked before (§7.10) / linked now | 72 / 186 / **75** | 170 / 481 / 183 | 36.0 / 35.9 / 36.0 MB |
| mini-core: original / before / now | 51 / 96 / **52** | 127 / 285 / 121 | 35.8 / 36.3 / 36.2 MB |
| (the same at 8:03 PM ET, load 17) fib / mini-core, original vs now | 70 vs 71 · 48 vs 48 | 73 vs 75 · 51 vs 51 | |

| vs-aot, warm, 8:07 PM ET, load 72–83 | cpu median ms | wall median ms | peak RSS |
|---|---|---|---|
| fib: original / before / now | 34 / 114 / **34** | 130 / 388 / 135 | 12.6 / 12.6 / 12.6 MB |
| mini-core: original / before / now | 19 / 52 / **19** | 73 / 190 / 62 | 12.7 / 12.6 / 12.8 MB |

- **Step by step on wasmtime fib cpu:** helpers inlined, 202 → 125; plus `memory.size`, 92; plus OpcodeImpl as
  opcodes, 79; plus the alignment check dropped, 71 (original 70; the other runs at load 10–54).
- **Correctness:** `196418` and `:mini.core/ok` in every run on both runners (all 30 vs-aot runs checked). Both
  modules pass `wasm-validate --enable-threads --enable-exceptions`. Both pass with guest memory capped at the
  initial 263 pages: no growth.
- **vs-aot native build** of each linked module: about 150 s at load 40–70.

**Not done:** TeaVM's own `Inlining` pass in the slice. It needs TeaVM's dependency info, a rebuilt slice (about
10 minutes) and new JVM references. The linker reached the target without it.

### 7.12 Named tests, and pages() moved to the producer (John, 8:10 PM round)

**The tests.** `spike/endive-jit-teavm/test/track_b_test.vs` (`ns ejt.track-b-test`) holds six named checks. Each
prints `PASS|FAIL <name> (ms)` and its receipts. The program exits 0 when every selected check passes, 1 when one
fails and 2 when an input is missing. Name checks on the command line to run only those:

- `slice-byte-identity`: the 66 units in `test/units.txt` come out of slice.wasm byte for byte as they do from the
  JVM MethodSlice.
- `jvm-value-equality`: SliceEquiv compares the units' results with endive's interpreted results on the fib hot
  methods (654, 2204, 48, 767, 768) and the mini-core ones (664, 665, 191, 48, 27, 779). A negative control (func_654
  checked against func_48's slice, 8 checks) must fail.
- `heap-cap-clean-oom`: mini 4382, 4997 and 8127 at the 4..8 MiB cap end in TeaVM's out-of-memory abort (rc 134),
  never an out-of-bounds trap.
- `link-fib` and `link-mini`: ejt-link links the units the in-wasm slice produced. The linked module's import set
  must be unchanged (`--imports`). The linked module must print `196418` / `:mini.core/ok` on wasmtime and vs-aot,
  and so must the `--no-inline --no-intrinsics` variant on wasmtime.
- `cache-key-memo`: on a fresh cache, a first lookup misses, a second hits the same entry, and a byte copy hits. A
  slice with a 5-byte custom section appended misses under a new key and gives the same bytes. The stat memo holds
  the slice's sha.

**Run it.** From the repository root, in any clone (vs-aot built by `spike/chicory-selfhost/aot/build.c`):

    bin/vs compile spike/endive-jit-teavm/test/track_b_test.vs -o T.wasm
    VS_ENGINE=wasmtime VS_TEST_TIMEOUT=900 spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ T.wasm [check …]

**Fixtures (portable).** The test reads nothing outside the tree and its own cache. It first compiles and runs
`test/fixtures.vs`. That step builds or fetches every input into a content-addressed cache
(`$EJT_FIXTURE_CACHE`, default `~/.cache/ejt-track-b`; each entry is `<name>-<sha256 of its inputs>`, built in a
tmp directory and renamed into place). Every input is pinned by sha256 in `test/fixtures/pins.txt`:

- The two programs are checked in as `test/fixtures/{prog,mini}.wasm.gz` (312 KB each, `gzip -9 -n`). Their unit
  numbers are these bytes' function indexes, so they cannot be recompiled from today's compiler.
- The jars are TeaVM 0.14.1, endive 1.2.0 with ASM 9.11.1, and jzlib 1.1.3. They come from `$EJT_M2` when the sha
  matches, else from Maven Central, checked.
- wasi-sdk 27 comes from the release tarball, checked.
- The classes are javac'd from this tree's sources: slice/, endive/, driver/, teavm-patches/, and the chicory
  spike's sister C-backend classes with wasi-port/*.c|h. The endive runtime is unpacked from its jar.
- The endive dumps come from `ejt.endive.Dump <program> <dir> 1`.
- slice.wasm is built by the C generation, then clang, as in §7.9.

The test then re-checks the slice and program pins before any check runs. slice.wasm is reproducible: two
independent builds from this tree's sources, 2026-11-30, gave the same sha256 `de3914e22b15…` (5,233,276 B). It
differs from the earlier `a2378f3f937b` build only in TeaVM's call-site line numbers, because the sources were
rewrapped. A source change that changes the slice fails the pin, by name; rebuild it, rerun, then update the pin.

The first run in a fresh cache builds everything: about 4–6 minutes at load 15–20, most of it clang. Later runs
find every fixture in the cache.

**Why it is not a `vs test` deftest.** MEASURED: `vs test` runs each program with only its own directory preopened,
and `(vs.host/serves? :proc)` is false there. The checks need processes: java, wasmtime, cc and vs-aot. So the tests
run as a program under `vs-aot --host`, the way ejt-slice.vs runs. They are spike files, not `:paths ["src"]`
namespaces, so build/targets.edn does not change. Checked on the merged tree with `bin/vs toolchain/<tool>.vs .`:

- build-gen gave 553 targets with no diff;
- build-starlark gave 55 files with no diff;
- check-build-gen-fresh gave PASS on both halves.

(With an absolute root these tools cannot see the path in the guest and report a false FAIL.)

**pages() at the producer.** TeaVM 0.14.1's wasm model has `WasmMemoryGrow` but no memory-size expression, so the
lowering itself cannot emit `memory.size`. MethodSlice therefore rewrites after rendering, as it already does in
widenSharedMemoryImport. `pagesAsMemorySize` walks each body instruction by instruction. It turns each
`i32.const 0; memory.grow 0` into `memory.size 0; nop; nop`, which has the same length, so no offsets move. A body
with an opcode it does not know is left as it is.

Effect on the JVM outputs: 63 of the 66 units are unchanged. The 3 with pages() (fib 767, mini 767, mini 358) now
carry memory.size and validate. In slice.wasm a2378f3f937b, rebuilt from this source, all 6 checks pass. ejt-link's
rewrite stays as a fallback for units from older slices, and it rewrites nothing in current units.

**The atomic alignment check stays in the linker.** Dropping it is sound only where `env.atomic.*` is bound to wasm
atomics, which trap on a misaligned address themselves. ejt-link binds them that way. SliceEquiv binds the same
imports to endive's `Memory.atomic*` (a JVM VarHandle), so the unit has to keep endive's check. This is a property of
the binder, not of the lowering (§7.11; noted in ejt-link.c).
