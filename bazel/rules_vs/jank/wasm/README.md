# jank → wasm32-wasip1: the jank wasm runtime recipe (W4-C, 2026-11-29 ET)

jank (upstream) ships no wasm target. That is a build gap, not a blocker: this directory builds jank's AOT
runtime from source for `wasm32-wasip1` with the pinned wasi-sdk 24, and `jank_library`'s jank-source route links
jank namespaces against it. Everything here is CMake / patches / Starlark — no shell scripts; the commands below are
cmake/make/ninja invocations run directly (the `sister_jank_wasm_runtime` sister_runtime packages their output by
digest, so a target build never re-runs them).

## Why the deb's runtime cannot link (provenance)

    jank 0.1-alpha deb, binary version x86_64-unknown-linux-gnu-cf627abb22b776c8…, tree = jank-lang/jank f3d82d65
    wasi-sdk-24/bin/clang++ --target=wasm32-wasip1 -std=gnu++20 -fwasm-exceptions -I<deb>/include … -c hello.cpp
      c++/v1/thread:92: error: "<thread> is not supported since libc++ has been configured without support for threads."
    wasm-ld … -ljank-static-runtime
      wasm-ld: error: … archive member 'nanobench.cpp.o' is neither Wasm object file nor LLVM bitcode

The deb's `libjank-static-runtime.a` is x86-64 ELF (216 members: jank common+static, bdwgc w/ pthreads, folly,
CppInterOp, cpptrace, libdwarf, zstd, isocline, nREPL). The AOT C++ of a namespace references: `jank_init_static`,
`jank_load_clojure_core` (core libs AOT'd into the runtime), `jank_module_register/set_loaded`, `jank_var_intern_c`,
`jank_deref`, `jank_call2`, `jank_parse_command_line_args`, the `jank::runtime` object model + `_jank_*` boxing
helpers (prelude.hpp), bdwgc (`GC_add_roots`, `GC_malloc*`), immer/folly headers. Built from source the runtime
then hits 64-bit assumptions (`primitive.hpp:42 static_assert(sizeof(unsigned long long)==sizeof(void*))`,
NaN-boxed `oref`), a missing platform (`#error Unsupported environment`), and wasi-sdk 24's sysroot having neither
threads nor exceptions in libc++. Each is fixed below.

## Pins

| piece | pin |
|---|---|
| jank | jank-lang/jank `f3d82d65` (2026-11-01; = the deb's tree: its 238 headers + 31 .jank match) + `patches/jank-f3d82d65-wasm32-wasip1.patch` |
| folly | jank's submodule `e54ca53` + `patches/folly-e54ca53-wasi.patch` |
| prior wasm work reused | h0rv/jank-wasm `d6daae39` (raw-reference oref port, WASI platform gates, folly-wasi) — merged as patches, provenance in each patch header |
| bdwgc | jank's submodule `327ef1f` (has the WASI port: gcconfig.h `__wasi__`), enable_threads OFF, static only |
| clang | wasi-sdk 24 (clang/LLD 18.1.2), sha256 c6c38aab… (= `@sister_wasi_sdk`) |
| wasi-libc | WebAssembly/wasi-libc `a05277a` (#518: stub pthreads for THREAD_MODEL=single) |
| libc++/libc++abi/libunwind | llvm-project `llvmorg-18.1.2` (26a1d6601d72) + `patches/llvm-18.1.2-wasm-eh-init-primary-exception.patch` (LLVM 19 backport) |
| binaryen | wasm-opt version 120 (`--spill-pointers --translate-to-exnref`) |
| engine | wasmtime 45.0.1 (`-W exceptions=y`) |

## Build (one time; the sister_runtime caches the result by digest)

`S` = wasi-sdk 24 prefix, `O` = output dir, `R` = this directory.

1. wasi-libc with stub pthreads (`-D_WASI_EMULATED_PTHREAD -lwasi-emulated-pthread`), no threads proposal:

        make -C wasi-libc -j6 CC=$S/bin/clang AR=$S/bin/llvm-ar NM=$S/bin/llvm-nm THREAD_MODEL=single SYSROOT=$O/wasi-libc-sysroot

   Overlay sysroot `$O/sysroot` = wasi-sdk 24's `share/wasi-sysroot` with `include/wasm32-wasip1` and
   `lib/wasm32-wasip1` replaced by `$O/wasi-libc-sysroot/{include,lib}/wasm32-wasi`.

2. libc++ + libc++abi with threads (pthread API over the stubs) and Wasm exceptions:

        cmake -S llvm-18/runtimes -B $O/build-runtimes -G Ninja -DCMAKE_TOOLCHAIN_FILE=$R/wasi-sdk-24-p1-eh.cmake \
          -DWASI_SDK_PREFIX=$S -DWASI_SYSROOT=$O/sysroot -DCMAKE_INSTALL_PREFIX=$O/sysroot -DCMAKE_BUILD_TYPE=Release \
          -DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi" -DUNIX=ON -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON \
          -DLIBCXX_ENABLE_THREADS=ON -DLIBCXX_HAS_PTHREAD_API=ON -DLIBCXX_ENABLE_EXCEPTIONS=ON -DLIBCXX_ENABLE_SHARED=OFF \
          -DLIBCXX_ABI_VERSION=2 -DLIBCXX_HAS_MUSL_LIBC=ON -DLIBCXX_CXX_ABI=libcxxabi -DLIBCXX_USE_COMPILER_RT=ON \
          -DLIBCXX_LIBDIR_SUFFIX=/wasm32-wasip1 -DLIBCXX_INSTALL_INCLUDE_DIR=include/wasm32-wasip1/c++/v1 \
          -DLIBCXX_INSTALL_INCLUDE_TARGET_DIR=include/wasm32-wasip1/c++/v1 \
          -DLIBCXXABI_ENABLE_EXCEPTIONS=ON -DLIBCXXABI_ENABLE_THREADS=ON -DLIBCXXABI_HAS_PTHREAD_API=ON \
          -DLIBCXXABI_ENABLE_SHARED=OFF -DLIBCXXABI_USE_LLVM_UNWINDER=OFF -DLIBCXXABI_USE_COMPILER_RT=ON \
          -DLIBCXXABI_LIBDIR_SUFFIX=/wasm32-wasip1 -DLIBCXXABI_LIBUNWIND_INCLUDES=llvm-18/libunwind/include
        ninja -C $O/build-runtimes install

3. libunwind's Wasm half (libunwind 18's own build says "Unsupported architecture" for wasm32; `unwind/` builds
   the single source `Unwind-wasm.c`):

        cmake -S $R/unwind -B $O/build-unwind -G Ninja -DCMAKE_TOOLCHAIN_FILE=$R/wasi-sdk-24-p1-eh.cmake \
          -DWASI_SDK_PREFIX=$S -DWASI_SYSROOT=$O/sysroot -DCMAKE_INSTALL_PREFIX=$O/sysroot -DLLVM_SOURCE_DIR=llvm-18
        ninja -C $O/build-unwind install

   clang 18 does not predefine `__USING_WASM_EXCEPTIONS__` (Emscripten's driver does); libunwind / libc++abi /
   cxxabi.h key on it, so the toolchain file defines it — without it `Unwind-wasm.c` compiles to nothing.

4. Core libs as AOT C++ (host step, the deb's jank as code generator). `compile-module clojure.core` on the deb is
   a no-op (the loader prefers the managed load fn baked into the binary), so the three core files are compiled
   under renamed modules — `src/clojure/{core,string,walk}_aot.jank` = jank f3d82d65's `src/jank/clojure/*.jank`
   unchanged (core.jank has no ns form; its defs land in clojure.core):

        jank --module-path src --output-target cpp -O0 --no-debug --target-dir t compile-module clojure.core-aot
        (same for clojure.string-aot, clojure.walk-aot) → $O/core-cpp/{core,string,walk}_aot.cpp

   Do NOT prefix core with `(in-ns 'clojure.core)`: the AOT load fn then calls `clojure.core/in-ns` before core has
   bound it ("Invalid call to `var_unbound_root` with `1` args provided", 2026-11-29 15:30 ET).

5. The runtime (`CMakeLists.txt`: jank common + static (JIT-free) sources, folly subset, bdwgc objects, zip, core
   C++ → `libjank-wasm-runtime.a`):

        git -C jank apply $R/patches/jank-f3d82d65-wasm32-wasip1.patch
        git -C jank/compiler+runtime/third-party/folly apply $R/patches/folly-e54ca53-wasi.patch
        cmake -S $R -B $O/build-jank -G Ninja -DCMAKE_TOOLCHAIN_FILE=$R/wasi-sdk-24-p1-eh.cmake -DWASI_SDK_PREFIX=$S \
          -DWASI_SYSROOT=$O/sysroot -DCMAKE_BUILD_TYPE=Release -DJANK_SOURCE_DIR=jank/compiler+runtime \
          -DJANK_CORE_CPP_DIR=$O/core-cpp
        nice ninja -C $O/build-jank -j6 jank_wasm_runtime          # 1m52s on the box, 161 members

## Link a jank namespace (what jank_library's jank-source route runs)

    jank --module-path src --output-target cpp -O0 --no-debug --target-dir t compile-module w4c.hello
    entry.cpp  = entry/jank_wasm_main.cpp.in with @JANK_MODULE@=w4c.hello @JANK_LOAD_FN@=jank_load_w4c_hello
    clang++ --target=wasm32-wasip1 --sysroot=$O/sysroot <runtime cflags> -Wno-c++11-narrowing -c {entry,hello}.cpp
    clang++ --target=wasm32-wasip1 --sysroot=$O/sysroot -fwasm-exceptions -Wl,-z,stack-size=8388608 entry.o hello.o \
      libjank-wasm-runtime.a -lwasi-emulated-pthread -lwasi-emulated-mman -lwasi-emulated-signal \
      -lwasi-emulated-process-clocks -lunwind -o hello.legacy.wasm
    wasm-opt hello.legacy.wasm --enable-exception-handling --enable-bulk-memory --enable-mutable-globals \
      --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue \
      --spill-pointers --translate-to-exnref -o hello.wasm
    wasmtime run -W exceptions=y hello.wasm                    # → jank on wasm: 42

* `--translate-to-exnref`: clang 18 emits legacy Wasm EH (`try`); wasmtime 45 rejects it ("legacy_exceptions
  feature required") and runs the exnref form.
* `--spill-pointers`: bdwgc scans linear memory (shadow stack + data + heap), not Wasm locals. Without the pass a
  collection frees live objects: `wasm trap: uninitialized element` in `jank::runtime::reduce` under `refer` during
  `jank_load_w4c_hello_0` (15:31 ET; `GC_DONT_GC=1` makes the same module print correctly). With it the GC is on and
  correct: `GC_PRINT_STATS=1` shows 12 collections during the hello run, output unchanged.
* bdwgc `ALWAYS_SMALL_CLEAR_STACK`: `GC_clear_stack_inner` recurses until the shadow-stack address reaches its limit;
  the engine call stack runs out first (`wasm trap: call stack exhausted` in `GC_clear_stack_inner`, 15:30 ET).
* host-generated C++ spells `usize` as `unsigned long long` in brace-inits (x86_64); on wasm32 `usize` is
  `unsigned long` — `-Wno-c++11-narrowing` (value-preserving), as jank's own CMake does for core.

## Caps (Layer-2, declared — jank has no tagger)

The runtime alone proves 12 capabilities (the jank-source baseline): wasi:cli/{environment,exit,stdin,stdout,stderr},
wasi:clocks/{wall-clock,monotonic-clock}, wasi:filesystem/{types,preopens}, wasi:io/{streams,poll},
wasi:random/random. A jank-source target declares at least these; anything its namespace adds (C++ interop) must be
declared or the _LegProof action fails naming it (fixture `w4c.over-import`: `accept(2)` → `sock_accept` →
wasi:sockets/tcp + udp).

## Caveats (measured, open)

* The core C++ embeds the generation dir in `:jank/source` metadata strings, so `libjank-wasm-runtime.a` is
  reproducible only for the same generation path; the sister_runtime pins the produced archive by digest.
* Threads are stubs (`std::thread` throws "Resource temporarily unavailable"); jank `future`/agents are unavailable.
* JIT/eval are the static runtime's stubs (`runtime_static_feature_disabled`).
