# WINDOWS-GATE — `vs` on Windows x86-64: the build, the check, and what the gate run needs

Unit R4-Windows (John via the coordinator, 2026-11-30 7:21 PM ET). Inventory: WINDOWS-INVENTORY.md. Branch
`release/r4-windows` from main/integration 4287de4ebc.

## What the port is

* **One platform layer, Windows only**: `spike/chicory-selfhost/aot/win32/` — `vs_platform.h` (force-included with
  `-include vs_platform.h`, its directory first on the include path, so `<dlfcn.h>`, `<sys/mman.h>`, `<spawn.h>`,
  `<sys/wait.h>`, `<poll.h>`, `<termios.h>`, `<sqlite3.h>`… resolve to one-line shims) and `vs_platform_win32.c`
  (CreateProcess for posix_spawn/waitpid/kill, spawn-wait-exit for execv, LoadLibrary for dlopen, VirtualAlloc
  reserve/commit for the 8 GiB guard window, a vectored exception handler for SIGSEGV traps, MoveFileEx
  REPLACE_EXISTING|COPY_ALLOWED for rename, a directory-fd table for the WASI *at calls, GetFileAttributesEx stat with
  100 ns mtimes, BCryptGenRandom, sqlite3.dll at first use). `vsmod_win32_shim.c` is linked into every module DLL: a
  PE DLL cannot leave vs_* undefined, so it forwards them to the loader executable's exports.
* **POSIX unchanged**: vs-load.c, vsmod.h and the emitter are untouched; vs-aot.c and vs.c gain only `#if
  defined(_WIN32)` branches and two macros whose POSIX expansion is the old literal. Receipt: vs.o, vs-aot.o (gcc
  -O2, Linux) are **byte-identical** to 4287de4ebc's.
* **The cache law is shared**: `vs-aot --toolchain-id` is the same on Linux and Windows (83cce688…, measured), so a
  module's universal C (`<key>/c`) is one artifact; the native object is `<key>/windows-x86_64.<recipe8>/module.so`
  (a PE DLL; LoadLibrary takes the name as given).
* **Launcher**: `vs.exe` is aot/vs.c built for Windows; `bin/vs.cmd` runs it and nothing else — absent, it prints
  `vs: the native engine is not built: "<path>" is absent …; no other engine is tried.` and exits 69. Never a fallback.

## Toolchain: mingw-w64 (and R8's clang.wasm later)

Chosen: mingw-w64 gcc 14 (posix threads), cross from Linux (`apt-get install gcc-mingw-w64-x86-64-posix`) — the same
`-O2 -fPIC -fvisibility=hidden -DVS_GUARD -w -c` / `-shared` recipe vs-aot composes on POSIX, winpthreads for pthreads
and clock_gettime, the mingw CRT for dirent/unistd. No MSVC. R8 (release/r8-clang-wasm) builds the same sources with
clang targeting `x86_64-w64-windows-gnu` and mingw-w64 headers; the flags below are the whole contract.

### Exact flags (A = spike/chicory-selfhost/aot; CC = x86_64-w64-mingw32-gcc, or `clang --target=x86_64-w64-windows-gnu`
with mingw-w64 headers and lld)

    common : -O2 -I$A -I$A/win32 -include vs_platform.h
    link   : $A/win32/vs_platform_win32.c -Wl,--export-all-symbols -static -lws2_32 -lbcrypt -lm
    vs-load.exe : $CC common -o $A/out/vs-load.exe $A/vs-load.c link
    vs-aot.exe  : $CC common -DVS_AOT_DIR="\"<A, as C:/…>\"" -o $A/out/vs-aot.exe $A/vs-aot.c link
    vs.exe      : $CC common -I$A/out -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/win32" -DVS_AOT_DIR="\"<A>\"" -DVSEN_AOT_DIR="\"<A>\""
                  -DVS_ROOT="\"<tree>\"" -Wno-unused-function -o $A/out/vs.exe $A/vs.c $A/win32/vs_inproc_mesh.c link -lwinmm
                  (after the adapters: vs.exe runs a warm -e's mesh in-process, win32/vs_inproc_mesh.c)
    vs-embed.exe (term/hosts/c, wasmtime 45.0.1 x86_64-mingw C API, released zip sha256 5d4a18aa9fc216f1…ff547):
                  $CC -O2 -I$A/win32 -include vs_platform.h -I<c-api>/include -DWASM_API_EXTERN= -DWASI_API_EXTERN=
                  -o vs-embed.exe vs-embed.c bench.c mesh.c $A/win32/vs_platform_win32.c <c-api>/lib/libwasmtime.a
                  -static -lws2_32 -lbcrypt -luserenv -lntdll -lole32 -lshell32 -ladvapi32 -lm
    a module DLL (vs-aot does this at run time, CC default gcc):
                  each .c: $CC -O2 -fPIC -fvisibility=hidden -DVS_GUARD -w -c -I<key>/c
                  link:    $CC -shared -Wl,--exclude-all-symbols $A/win32/vsmod_win32_shim.c $A/win32/vsmod.def -o module.so @objects.rsp -lm

What the C needs from the compiler: `__thread`, `__attribute__((constructor))`, a `.CRT$XLB` TLS callback,
`__builtin_unreachable`, `__typeof__`, `-include`. `--export-all-symbols` on the executables is the -rdynamic
equivalent (the shim's lookup is GetProcAddress on the executable).

## Receipts (box, wine64 10.0 — evidence, not the gate)

`docs/release/receipts/windows-wine-smoke.txt`: modules emitted on Linux (universal C), compiled by the Windows recipe
into DLLs, run by `vs-aot.exe` → `vs-load.exe` under wine against Linux's run of the same module:
args-exit (argv + exit 3), atomics (two threads, wait/notify; stdout byte-identical), exn (exceptions across
try_table; identical), traps a–t: **19 of 20 identical** (guard-page OOB g–k through the vectored handler, div0,
conversions, call_indirect, unaligned atomic, uncaught exception 1, proc_exit 3). `vs-embed.exe bench` (wasmtime's
Windows C API) runs: call 4.2 ns, MOD200 compile 47 ms, futex wait/notify across threads.

**Open, measured**: traps `p` (recursion without end): Linux traps "call stack exhausted" 134; under wine the guest
thread ends and vs-load exits **0** (wine: "virtual_setup_exception stack overflow 3776 bytes" — no room to deliver
the exception; a 64 KiB SetThreadStackGuarantee per thread and running the handler on its own thread did not change
it under wine). Command: `wine64 vs-aot.exe traps.wasm p`. Needs a real Windows run; if it reproduces there, the fix
is in vs-load.c's guest thread (a stack-depth guard), outside this platform layer.

`vs.cmd -e "(+ 1 2 3)"` under wine on a fresh cache: `vs: the front's sources: exit 72 … vs: the front was not
rebuilt`, exit 75 — the first-run self-build needs java (the Endive emitter) and a cc, which eve-release owns; the
launcher says so and stops.

## The gate check (Windows x86-64, PowerShell; where it runs is John's decision)

Precondition: the engine's executables are fetched or built into `spike\chicory-selfhost\aot\out` (eve-release's
first-run self-build / R8's binaries; the gate machine has no user cc). `core.autocrlf` must be false: the toolchain
id hashes the emitter's sources byte for byte.

    git config --global core.autocrlf false
    git clone --depth 1 --branch release/r4-windows https://github.com/johnmn3/valuescript.git vs-gate
    cd vs-gate
    # build or fetch spike\chicory-selfhost\aot\out\{vs,vs-aot,vs-load}.exe here (flags above)
    $o1 = & .\bin\vs.cmd -e "(+ 1 2 3)"; $c1 = $LASTEXITCODE
    $t  = Measure-Command { $o2 = & .\spike\chicory-selfhost\aot\out\vs.exe -e "(+ 1 2 3)" }; $c2 = $LASTEXITCODE
    "first: [$o1] exit $c1"; "second: [$o2] exit $c2 in $([int]$t.TotalMilliseconds) ms"
    if ($c1 -ne 0 -or $c2 -ne 0 -or "$o1".Trim() -ne "6" -or "$o2".Trim() -ne "6") { exit 1 }
    if ($t.TotalMilliseconds -gt 50) { exit 2 }

The second run is timed on vs.exe itself (cmd.exe adds its own start). 50 ms on Windows is two CreateProcess hops
(vs.exe → vs-aot.exe → vs-load.exe; Linux has execv) plus loading the front's DLL; if it misses, the next step is
vs.exe loading vs-aot's tier-1 object itself (one process).

The draft GitHub Actions workflow is `docs/release/windows-gate.yml.draft` — **not** in .github/workflows, not enabled.
