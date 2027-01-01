# WINDOWS-INVENTORY — every POSIX dependency of the engine's C, and its Windows equivalent

Unit: R4-Windows (John, relayed by the coordinator 2026-11-30 7:21 PM ET: "We need a solution for windows too.").
Goal: `vs` runs natively on Windows x86-64 and self-nativizes (wasm → C → the host's cc → a native module) as it does on
Linux and macOS. Branch `release/r4-windows`, cut from integration 4287de4ebc. Bazel's `windows_x86_64` cc targets
are eve-release's; this unit is the C itself, the launcher, and the gate.

Scope scanned (24 files): `src/engine/aot/*.c *.h`, `aot/test/*.c`, `aot/test/*/*.c`, `src/term/hosts/c/*.c`,
`src/term/hosts/c/build`. Counts are source lines matching each category's pattern (a line can count in two categories);
the per-file line numbers are in the appendix. Measured at 4287de4ebc, 2026-11-30 ~7:50 PM ET.

## Toolchain decision: mingw-w64 (gcc 14, posix threads), not MSVC, not clang-cl

* **Self-nativizing needs a C compiler on the user's Windows machine.** gcc from mingw-w64 (MSYS2 / WinLibs /
  `choco install mingw`, preinstalled on GitHub's windows-latest) takes the exact `-O2 -fPIC -fvisibility=hidden
  -DVS_GUARD -w -c` / `-shared` recipe vs-aot already composes; MSVC's `cl` would need a second recipe and a second
  toolchain id. clang targeting `x86_64-w64-windows-gnu` is the drop-in alternative (`CC=clang`), same flags, same CRT.
* **winpthreads + the mingw CRT already cover a third of the inventory**: pthreads (309 lines), clock_gettime /
  nanosleep, opendir/readdir, getcwd, access, unistd basics, `__atomic_*`. Those stay on their POSIX code path, byte
  for byte.
* **wasmtime ships a mingw C API** (`wasmtime-v45.0.1-x86_64-mingw-c-api.zip`, sha256 5d4a18aa…ff547, 30 MB) for
  src/term/hosts/c's vs-embed — released, not patched. The MSVC one (`x86_64-windows`, 4ac6ee9e…cc12) is the fallback.
* Cross-compile on the box: Debian `gcc-mingw-w64-x86-64-posix` 14 (`x86_64-w64-mingw32-gcc`); smoke under wine64 10.0
  (evidence only, never the gate).

## The table

"mingw" = provided by the mingw-w64 CRT / winpthreads, no change. "port" = goes behind `vs_platform.h` (POSIX: the
existing code, unchanged; Windows: `vs_platform_win32.c`).

| # | Category | Lines | Files | POSIX use here | Windows equivalent | How |
|---|---|---:|---:|---|---|---|
| 1 | process spawn / wait / kill | 145 | 17 | posix_spawnp + file actions (dup2, open, addchdir_np), setpgroup, sigmask; waitpid + WIFEXITED/WEXITSTATUS; kill(pid,0) liveness; execv (vs.c, vs-aot → vs-load, vs-load --or-exec) | CreateProcessW + STARTUPINFO hStd* (inheritable handles), lpCurrentDirectory, CREATE_NEW_PROCESS_GROUP; WaitForSingleObject + GetExitCodeProcess; OpenProcess(SYNCHRONIZE) liveness; TerminateProcess / GenerateConsoleCtrlEvent. **execv has no Windows form**: spawn the child, wait, exit with its code (the console is inherited, so stdio is identical) | port |
| 2 | fd I/O (pipe, dup2, read/write, fcntl, O_CLOEXEC) | 144 | 16 | pipes to children, fd table, O_NONBLOCK, pread/pwrite | _pipe / CreatePipe, _dup2, _read/_write (mingw), _get_osfhandle; no O_CLOEXEC (handles default non-inheritable via _O_NOINHERIT); pread/pwrite → ReadFile/WriteFile with OVERLAPPED offset | mingw + port (pread/pwrite, O_NONBLOCK) |
| 3 | poll / select | 15 | 4 | poll_oneoff on fds, the bridge's pipe/socket readiness, terminal input | WSAPoll for sockets; PeekNamedPipe for pipes; WaitForMultipleObjects for console/process handles | port |
| 4 | dlopen / dlsym | 16 | 5 | module.so (vs-load, vs-interp, vs-embed-native), libjvm, libcurl, libsqlite | LoadLibraryW / GetProcAddress / FreeLibrary / FormatMessage | port |
| 5 | shared-object naming, link flags, back-binding | 65 | 11 | `module.so`, `-shared`, `-rdynamic` (modules bind vs_* from the loader executable), macOS `-undefined dynamic_lookup`, `-ldl` | `module.dll`; **a PE DLL cannot leave vs_* undefined for the host exe to fill**. Windows build links a small host-shim object into every module DLL: 9 vs_* forwarders through a table the DLL exports (`vsmod_win32_host`), filled by the loader before `vsmod_describe`. vsmod.h and the emitter (ModC) are unchanged, so POSIX keys are unchanged; the Windows recipe hash differs (it is another host anyway). `-fPIC` dropped on PE; no `-ldl` | port (vs-aot recipe + shim) |
| 6 | mmap / mprotect (the 8 GiB guard window) | 35 | 5 | reserve VSMOD_WINDOW PROT_NONE + MAP_NORESERVE, commit by mprotect on memory.grow; mesh's MAP_FIXED file maps; vs-interp's read-only IR map | VirtualAlloc(MEM_RESERVE, PAGE_NOACCESS) then VirtualAlloc(MEM_COMMIT, PAGE_READWRITE) on grow; VirtualFree(MEM_RELEASE). File maps: CreateFileMapping + MapViewOfFile(Ex); MAP_FIXED over a reservation needs MapViewOfFile3 + MEM_RESERVE_PLACEHOLDER (Win10 1803+) | port |
| 7 | futex / atomics wait | 49 | 7 | memory.atomic.wait/notify are pthread mutex + condvar buckets (no raw futex syscall); `__atomic_*` builtins | as is under winpthreads (WaitOnAddress / WakeByAddressSingle/All is the native upgrade, not needed for correctness) | mingw |
| 8 | signals (traps, guard faults, stack overflow, Ctrl-C, SIGTSTP) | 79 | 14 | sigaction SIGSEGV/SIGBUS on an alt stack → Wasm trap; SIGTERM/HUP/INT forwarding to children; SIGPIPE ignore; SIGTSTP/WINCH for the terminal | AddVectoredExceptionHandler for EXCEPTION_ACCESS_VIOLATION / EXCEPTION_STACK_OVERFLOW (with SetThreadStackGuarantee) → redirect the faulting context to the trap path; SetConsoleCtrlHandler for Ctrl-C/Break/Close; SIGPIPE does not exist (WriteFile returns ERROR_NO_DATA); no job control (SIGTSTP is a no-op) | port |
| 9 | setjmp / longjmp | 19 | 4 | try_table, proc_exit and trap unwinding (vs_handler jmp_buf) | mingw setjmp/longjmp; the trap path must longjmp from the redirected context, not from inside the VEH | mingw (+ trap redirect) |
| 10 | rename / unlink / EXDEV / remove | 80 | 10 | **publish by rename over an existing file** (the cache law: tmp → final, front.wasm, manifests), rmdir, EXDEV → WASI E_XDEV | MoveFileExW(MOVEFILE_REPLACE_EXISTING \| MOVEFILE_COPY_ALLOWED) — CRT rename() fails when the target exists; ERROR_NOT_SAME_DEVICE ↔ EXDEV; a file open in another process cannot be deleted (FILE_SHARE_DELETE on our opens; retry on ERROR_SHARING_VIOLATION) | port |
| 11 | readdir / nftw | 41 | 6 | listing the C dir, modc sources, the cache; vs.c rm-tree via nftw | opendir/readdir are mingw; nftw/ftw → FindFirstFileW/FindNextFileW recursion | mingw + port (nftw) |
| 12 | mkdir / mkdtemp / mkstemp | 38 | 13 | `mkdir(p, 0755)` (also the build lock), temp dirs | _mkdir(p) (one argument) / CreateDirectoryW; mkdtemp → GetTempPathW + unique name + CreateDirectory; mkstemp → _mktemp_s + _O_EXCL | port (macro) |
| 13 | stat / access / chmod / mtime | 84 | 17 | S_ISDIR/S_ISREG, X_OK, chmod 0755, st_mtim freshness | _stat64 (mingw), X_OK → existence (+ .exe), chmod is a no-op; st_mtim → st_mtime (seconds) or GetFileTime | mingw + port |
| 14 | symlinks / readlink / /proc/self/exe | 18 | 12 | finding the executable's own dir (/proc/self/exe, _NSGetExecutablePath), lstat | GetModuleFileNameW(NULL); lstat → stat; CreateSymbolicLinkW only if ever needed (not on the gate path) | port |
| 15 | sysconf / rlimit | 5 | 4 | _SC_NPROCESSORS_ONLN (VS_AOT_JOBS default), stack rlimit | GetSystemInfo().dwNumberOfProcessors (or GetActiveProcessorCount(ALL_PROCESSOR_GROUPS)); stack size is a link flag (`-Wl,--stack,`) or CreateThread size | port |
| 16 | realpath / getcwd / PATH_MAX | 89 | 13 | canonical tree and cache paths | GetFullPathNameW (+ GetFinalPathNameByHandleW for symlink resolution); getcwd is mingw; PATH_MAX 260 in mingw → use 4096 buffers and `\\?\` for long paths | port |
| 17 | unistd misc (getpid, usleep, _exit) | 59 | 15 | pids in tmp names, sleeps | mingw provides getpid/usleep/_exit | mingw |
| 18 | pthreads | 309 | 10 | the guest thread (big stack), the mesh workers, the embedder's job queue, mutex/cond | winpthreads (`-pthread`, ships libwinpthread-1.dll or link `-static`) | mingw |
| 19 | clock_gettime / nanosleep | 27 | 12 | CLOCK_MONOTONIC/REALTIME timings, WASI clock_time_get | winpthreads provides both (QueryPerformanceCounter underneath) | mingw |
| 20 | environ / setenv | 79 | 13 | passing env to children, --inherit-env | `_environ` (mingw `environ` macro works); setenv → _putenv_s / SetEnvironmentVariableW | mingw + port (setenv) |
| 21 | termios / ioctl | 9 | 1 | vs-term.h raw mode, window size | GetConsoleMode/SetConsoleMode (ENABLE_VIRTUAL_TERMINAL_INPUT/PROCESSING), GetConsoleScreenBufferInfo | port (terminal host only; not on the gate path) |
| 22 | sockets | 23 | 2 | the bridge's net family | Winsock2 (WSAStartup, closesocket, ioctlsocket), same getaddrinfo | port |
| 23 | random | 1 | 1 | getrandom for WASI random_get | BCryptGenRandom (or rand_s) | port |
| 24 | backtrace | 4 | 2 | execinfo backtrace on a crash | CaptureStackBackTrace (or nothing) | port |
| 25 | locks (O_EXCL, mkdir-lock, flock) | 12 | 4 | build lock = mkdir + pid file + kill(pid,0) takeover | same mkdir lock (atomic on NTFS); liveness via OpenProcess | port (liveness) |
| 26 | cc / java invocation | 23 | 5 | `CC` default `cc`, javac/java on PATH, JNI headers include/linux | default `CC` = `gcc` (mingw-w64) on Windows; `java.exe`/`javac.exe` via PATH (+ PATHEXT); JNI include/win32; jvm.dll under `bin\server` | port |
| 27 | path separators, PATH lists | 132 | 19 | `'/'` joins and `strrchr('/')`, PATH split on `':'`, classpath `a:b` | Win32 accepts `/` everywhere we pass paths, so joins stay `/`; *parsing* must accept `\` too (GetModuleFileName returns `\`), PATH and classpath split on `';'`, drive letters (`C:`) must not split | port |
| 28 | GNU/glibc extensions | 65 | 19 | `_GNU_SOURCE`, `__attribute__`, MAP_POPULATE, strndup, getline, memmem | gcc attributes fine on mingw; strndup/getline/memmem need tiny shims | mingw + port |
| — | sqlite3 | 1 | 1 | `-lsqlite3` for the sql bridge | the sqlite amalgamation compiled in, or LoadLibrary(sqlite3.dll) | port (build) |
| — | the bash builders | 1 | 1 | src/term/hosts/c/build is bash; bin/vs is bash | aot/build.c already builds with no shell; Windows gets `vs.exe` (aot/vs.c) and no bash anywhere | launcher |

Totals: 28 categories, ~1,690 matching lines (with overlap). **Free on mingw-w64 (no code change): 7 categories
(pthreads, atomics wait, clock, unistd misc, setjmp, most of readdir/stat/environ) — ~520 lines. Behind the platform
header: 21 categories — the hard ones are #5 (module back-binding), #6 (guard window), #8 (fault → trap), #1 (spawn and
no execv), #10 (rename over existing).**

## What runs on the gate's path (`vs -e "(+ 1 2 3)"`)

`vs.exe` (aot/vs.c: tree, front key, front cache, lock) → `vs-aot.exe --host … front.wasm` (cache law, tier 1/2/3) →
`vs-load.exe module.dll` (guard window, the bridge, the guest thread). First run: tier 3 needs no other program
(until 2026-12-25 it needed `java`: the Endive jar's emitter, ModC) and tier 2 needs `gcc`; or tier 1 is fetched from a `VS_AOT_STORE` with a `windows-x86_64.<recipe8>/module.dll`.
Second run: tier 1, one LoadLibrary — the 50 ms target is a process spawn (vs → vs-aot → vs-load: two CreateProcess
on Windows, where Linux has two execv) plus the front's own run.

## Appendix: file(count): line numbers, per category

### spawn — 145 lines in 17 files
- `vs-term.c(1): 120`
- `vs-boot.c(2): 388,410`
- `build.c(9): 29,34,54,55,56,65,69,70,73`
- `vs-embed-native.c(20): 51,54,204,205,206,207,208,218,219,282,283,284,285,286,288,289,357,363,366,2089`
- `front-key.c(2): 18,60`
- `aot-retry.c(4): 46,71,78,79`
- `vs-interp.c(9): 48,49,362,363,364,365,371,384,388`
- `ab.c(11): 25,31,142,143,144,145,147,148,152,156,159`
- `vs.c(19): 35,40,112,113,114,116,117,120,121,489,490,491,492,494,495,510,511,572,610`
- `run.c(12): 27,32,53,54,55,64,65,70,75,76,81,82`
- `vs-bridge.h(18): 31,32,249,250,256,257,377,378,381,407,411,431,432,433,466,478,497,498`
- `builder-ab.c(5): 29,119,129,255,256`
- `mesh.c(3): 693,821,940`
- `vs-load.c(2): 1127,1135`
- `vs-embed-native-mesh.c(8): 154,155,156,157,160,161,171,172`
- `vs-aot.c(19): 58,65,227,229,230,242,243,254,256,257,275,277,278,370,813,819,820,822,1106`
- `vs-term.h(1): 164`

### fd_io — 144 lines in 16 files
- `vs-boot.c(1): 355`
- `build.c(1): 27`
- `vs-bridge-net.h(16): 127,129,130,144,157,162,173,174,241,275,286,327,395,421,423,624`
- `vs-term.h(12): 53,212,217,227,243,245,247,248,249,385,387,395`
- `vs.c(5): 31,487,496,503,508`
- `vs-bridge.h(18): 25,266,273,274,289,290,291,296,303,307,319,413,414,417,440,541,577,587`
- `ab.c(1): 22`
- `builder-ab.c(12): 21,118,123,124,125,126,127,128,132,133,134,135`
- `vs-embed-native-mesh.c(25): 152,162,166,167,174,175,178,199,242,245,246,249,254,257,258,261,263,348,351,353,367,372,375,376,584`
- `vs-interp.c(7): 360,376,379,380,1072,1077,1343`
- `run.c(1): 23`
- `vs-embed-native.c(13): 202,209,210,213,214,280,290,291,292,293,422,833,2011`
- `mesh.c(13): 29,277,493,496,499,514,519,522,523,594,597,599,600`
- `vs-load.c(16): 36,383,384,386,391,471,482,551,557,559,560,566,603,606,1045,1110`
- `vs-aot.c(1): 66`
- `vs-embed.c(2): 49,1669`

### poll — 15 lines in 4 files
- `vs-bridge-net.h(3): 30,280,662`
- `vs-term.h(7): 41,202,203,205,206,210,226`
- `vs-embed-native.c(2): 50,539`
- `vs-load.c(3): 15,644,698`

### dlopen — 16 lines in 5 files
- `vs-bridge-net.h(3): 473,474,475`
- `vs-term.h(2): 323,328`
- `vs-interp.c(3): 293,294,295`
- `vs-embed-native.c(4): 475,476,477,848`
- `vs-load.c(4): 24,826,827,828`

### so_naming — 65 lines in 11 files
- `vs-boot.c(4): 8,38,39,324`
- `vs-bridge-net.h(2): 21,471`
- `build.c(5): 8,107,141,218,241`
- `aot-retry.c(1): 55`
- `ab.c(1): 281`
- `build(1): 34`
- `run.c(13): 126,132,219,367,383,384,387,388,389,390,391,394,396`
- `vs-embed-native.c(16): 5,29,234,237,243,269,278,298,322,336,356,376,387,421,912,1979`
- `vs-interp.c(10): 4,6,15,16,1224,1281,1350,1351,1371,1377`
- `vs-load.c(2): 5,1118`
- `vs-aot.c(10): 34,648,650,652,658,660,760,863,870,942`

### mmap — 35 lines in 5 files
- `vs-term.h(2): 394,396`
- `vs-embed-native-mesh.c(11): 181,260,273,293,294,301,352,354,563,564,567`
- `vs-interp.c(2): 1076,1078`
- `mesh.c(14): 36,259,260,289,308,309,316,445,446,498,500,984,985,988`
- `vs-load.c(6): 38,82,94,95,97,116`

### atomics_wait — 49 lines in 7 files
- `vs-embed-native-mesh.c(6): 57,311,316,361,512,614`
- `vsmod.h(3): 122,123,124`
- `bench.c(2): 4,166`
- `vs-interp.c(25): 253,254,536,537,539,597,612,626,641,703,704,705,706,707,708,709,710,711,712,713,714,716,717,718,719`
- `mesh.c(5): 327,332,508,568,1019`
- `vs-load.c(7): 119,189,198,202,206,210,214`
- `vs-embed-native.c(1): 2072`

### signals — 79 lines in 14 files
- `vs.c(1): 34`
- `aot-retry.c(3): 3,40,88`
- `vs-bridge.h(10): 20,25,242,244,388,392,393,395,475,535`
- `ab.c(2): 24,156`
- `vs-embed-native-mesh.c(2): 592,593`
- `builder-ab.c(1): 24`
- `vs-embed-native.c(3): 840,2041,2042`
- `vs-interp.c(4): 1235,1396,1401,1402`
- `run.c(4): 26,75,262,312`
- `vs-load.c(15): 29,1007,1050,1095,1141,1144,1149,1150,1151,1152,1157,1158,1159,1160,1173`
- `vs-aot.c(6): 62,247,248,268,473,707`
- `vs-boot.c(2): 395,396`
- `vs-term.c(1): 23`
- `vs-term.h(25): 13,16,17,22,155,163,164,165,166,167,168,169,175,182,183,184,185,189,190,261,262,263,267,268,279`

### setjmp — 19 lines in 4 files
- `vsmod.h(1): 53`
- `vs-embed-native.c(7): 792,799,803,830,1222,1227,1735`
- `vs-interp.c(7): 176,181,488,1084,1086,1240,1247`
- `vs-load.c(4): 53,61,162,1010`

### rename_exdev — 80 lines in 10 files
- `vs.c(16): 196,208,209,247,248,297,344,346,347,349,576,577,589,596,598,599`
- `vs-bridge.h(1): 267`
- `vs-embed-native-mesh.c(6): 143,150,246,249,372,377`
- `run.c(8): 140,150,249,274,298,362,384,396`
- `vs-interp.c(7): 358,360,373,385,386,387,393`
- `mesh.c(4): 236,250,519,524`
- `vs-embed-native.c(4): 352,369,376,972`
- `vs-load.c(5): 319,459,580,585,594`
- `vs-embed.c(1): 1748`
- `vs-aot.c(28): 125,132,213,332,333,346,347,399,401,402,453,499,593,621,631,633,634,824,848,849,852,853,854,855,880,882,891,893`

### readdir — 41 lines in 6 files
- `vs.c(6): 29,32,274,278,291,301`
- `run.c(6): 21,24,250,252,257,258`
- `vs-aot.c(13): 55,122,126,131,388,394,404,538,543,552,675,678,684`
- `vs-load.c(4): 35,605,610,638`
- `vs-boot.c(7): 45,79,84,88,91,131,133`
- `build.c(5): 25,173,186,188,196`

### mkdir_tmp — 38 lines in 13 files
- `vs-embed-native-mesh.c(4): 73,74,148,224`
- `builder-ab.c(3): 188,189,295`
- `front-key.c(7): 33,34,35,36,78,79,80`
- `vs-embed-native.c(5): 332,333,374,963,964`
- `vs-interp.c(1): 348`
- `mesh.c(2): 185,186`
- `build.c(1): 177`
- `vs-load.c(1): 575`
- `vs-aot.c(3): 108,109,358`
- `aot-retry.c(3): 57,58,92`
- `ab.c(2): 243,264`
- `run.c(3): 278,335,362`
- `vs.c(3): 74,75,562`

### stat_access — 84 lines in 17 files
- `vs-term.h(1): 387`
- `vs.c(6): 39,56,405,407,469,573`
- `ab.c(1): 30`
- `aot-retry.c(3): 38,75,88`
- `builder-ab.c(1): 28`
- `vs-embed-native-mesh.c(10): 126,129,172,212,213,216,221,257,287,351`
- `front-key.c(2): 17,75`
- `run.c(1): 31`
- `vs-embed-native.c(6): 229,237,245,323,377,1990`
- `vs-interp.c(3): 359,1075,1287`
- `mesh.c(21): 37,199,203,209,224,302,496,589,597,621,625,650,660,796,798,807,813,855,872,880,911`
- `vs-load.c(11): 37,364,375,377,491,523,536,564,565,625,626`
- `vs-embed.c(3): 56,1731,1842`
- `vs-boot.c(1): 336`
- `vs-aot.c(9): 64,102,188,194,203,204,397,879,890`
- `build.c(4): 33,120,228,233`
- `vs-term.c(1): 81`

### symlinks — 18 lines in 12 files
- `vs-embed-native-mesh.c(1): 542`
- `vs-interp.c(1): 1318`
- `run.c(2): 275,313`
- `mesh.c(1): 621`
- `vs-load.c(2): 364,626`
- `vs-aot.c(1): 154`
- `build.c(1): 130`
- `front-key.c(2): 70,82`
- `vs-term.c(1): 103`
- `aot-retry.c(3): 93,97,112`
- `ab.c(1): 248`
- `vs-embed-native.c(2): 249,288`

### sysconf — 5 lines in 4 files
- `vs.c(1): 429`
- `mesh.c(2): 850,946`
- `vs-aot.c(1): 669`
- `vs-embed-native.c(1): 53`

### realpath_cwd — 89 lines in 13 files
- `vs-term.h(1): 356`
- `aot-retry.c(5): 21,33,52,84,108`
- `ab.c(6): 242,244,247,262,279,301`
- `front-key.c(9): 23,30,32,40,47,51,69,96,98`
- `vs-term.c(3): 52,96,101`
- `run.c(15): 37,121,122,129,138,167,179,184,191,215,270,311,326,336,362`
- `mesh.c(7): 650,731,745,856,860,877,910`
- `build.c(14): 44,90,117,124,125,128,147,149,157,200,201,211,224,236`
- `vs-embed-native.c(1): 238`
- `vs-aot.c(2): 152,157`
- `builder-ab.c(4): 185,294,296,299`
- `vs-embed.c(1): 1034`
- `vs.c(21): 53,54,71,130,151,179,198,219,260,280,322,323,336,400,438,465,529,530,536,540,542`

### unistd_misc — 59 lines in 15 files
- `vs-term.h(2): 164,187`
- `vs.c(5): 42,199,224,324,564`
- `vs-embed-native-mesh.c(11): 54,93,104,141,241,354,366,396,400,461,623`
- `aot-retry.c(1): 75`
- `ab.c(1): 33`
- `builder-ab.c(2): 31,130`
- `mesh.c(12): 39,86,156,165,232,248,384,435,500,513,695,1028`
- `vs-embed-native.c(3): 330,834,966`
- `run.c(1): 34`
- `front-key.c(1): 19`
- `vs-load.c(4): 34,1042,1046,1051`
- `vs-aot.c(12): 68,208,327,360,423,446,602,624,737,760,801,871`
- `vs-term.c(1): 31`
- `vs-embed.c(2): 58,1744`
- `build.c(1): 35`

### pthreads — 309 lines in 10 files
- `vs-boot.c(5): 196,199,399,402,408`
- `bench.c(4): 7,169,170,175`
- `vs-embed-native.c(102): 99,102,108,194,329,331,343,346,400,409,632,633,634,635,636,637,862,901,902,918,919,920,926,929,965,967,1010,1011,1017,1043,1044,1047,1053,1054,1055,1075,1077,1097,1098,1099,1254,1266,1429,1430,1434,1435,1436,1440,1444,1445,1446,1461,1462,1473,1479,1654,1664,1667,1671,1675,1677,1682,1684,1685,1687,1700,1706,1711,1712,1752,1755,1756,1763,1764,1765,1766,1767,1768,1769,1775,1781,1784,1785,1790,1792,1795,1808,1813,1816,1823,1824,1825,1826,1827,2044,2047,2048,2061,2063,2071,2072,2073`
- `mesh.c(26): 31,62,63,404,406,407,425,426,530,552,572,573,574,575,576,577,578,989,1003,1004,1005,1007,1008,1010,1019,1021`
- `vs-bridge-net.h(13): 119,140,143,153,156,298,299,300,301,302,303,625,628`
- `vs-embed-native-mesh.c(16): 44,45,451,452,463,465,466,474,496,599,600,602,603,605,614,616`
- `vs-term.h(7): 167,168,175,263,280,281,282`
- `vs-load.c(26): 25,89,103,105,111,122,169,171,173,175,189,190,194,201,202,209,210,218,223,224,1164,1165,1166,1167,1170,1171`
- `vs-interp.c(21): 161,257,267,405,413,424,426,440,441,442,443,444,446,935,1405,1406,1407,1408,1409,1410,1411`
- `vs-embed.c(89): 50,81,87,100,108,191,210,211,212,224,227,237,238,239,263,264,267,506,521,591,606,789,790,794,795,796,799,800,804,805,806,807,825,826,836,845,862,865,881,884,1280,1290,1293,1297,1301,1303,1309,1311,1312,1314,1328,1335,1340,1341,1393,1396,1397,1400,1401,1402,1403,1404,1405,1406,1411,1469,1472,1473,1479,1481,1484,1498,1503,1507,1514,1515,1516,1517,1518,1681,1684,1688,1691,1845,1847,1848,1850,1855,1856`

### clock — 27 lines in 12 files
- `vs-bridge-net.h(1): 36`
- `builder-ab.c(1): 61`
- `run.c(3): 68,73,79`
- `vs-load.c(6): 182,298,300,665,673,999`
- `vs-aot.c(2): 113,373`
- `vs-embed.c(1): 112`
- `vs.c(1): 582`
- `ab.c(3): 150,155,157`
- `vs-embed-native-mesh.c(2): 322,610`
- `bench.c(2): 19,172`
- `vs-embed-native.c(2): 112,2068`
- `mesh.c(3): 68,338,1015`

### environ — 79 lines in 13 files
- `build.c(5): 43,53,59,62,72`
- `vs.c(12): 52,87,88,89,116,338,340,453,454,455,485,494`
- `vs-bridge.h(3): 34,341,345`
- `ab.c(5): 35,147,254,307,310`
- `vs-embed-native-mesh.c(6): 160,189,333,338,573,579`
- `builder-ab.c(3): 302,309,310`
- `run.c(11): 36,52,58,61,66,279,280,281,290,295,296`
- `vs-embed-native.c(9): 64,207,288,357,625,626,627,1520,1528`
- `vs-interp.c(2): 51,371`
- `vs-aot.c(7): 92,225,234,238,244,994,996`
- `aot-retry.c(3): 73,98,99`
- `mesh.c(10): 463,466,478,483,692,820,909,911,939,999`
- `vs-load.c(3): 13,259,1092`

### termios — 9 lines in 1 files
- `vs-term.h(9): 36,39,40,47,63,69,76,84,243`

### sockets — 23 lines in 2 files
- `vs-bridge-net.h(22): 29,31,32,33,230,231,234,235,236,238,239,252,267,269,273,276,283,288,381,395,421,423`
- `vs-load.c(1): 976`

### random — 1 lines in 1 files
- `vs-load.c(1): 40`

### backtrace — 4 lines in 2 files
- `vs-term.h(2): 42,442`
- `vs-load.c(2): 1041,1168`

### locks — 12 lines in 4 files
- `vs-embed-native.c(3): 1448,1670,1784`
- `vs-load.c(2): 553,560`
- `vs-embed.c(3): 809,1296,1472`
- `vs-aot.c(4): 354,421,532,591`

### cc_invocation — 23 lines in 5 files
- `build.c(4): 98,178,216,227`
- `aot-retry.c(2): 45,46`
- `vs-embed-native.c(7): 191,236,238,257,278,356,357`
- `run.c(1): 323`
- `vs-aot.c(9): 449,466,608,629,647,656,788,805,836`

### path_sep — 132 lines in 19 files
- `vs-term.c(2): 90,105`
- `vs-boot.c(3): 87,94,127`
- `build.c(9): 93,94,119,133,136,192,228,230,237`
- `vs-bridge-net.h(1): 70`
- `vs-term.h(5): 353,357,362,363,367`
- `aot-retry.c(7): 34,53,54,55,56,63,83`
- `vs.c(15): 74,139,140,160,161,187,232,233,234,283,284,285,468,544,546`
- `ab.c(5): 251,263,302,303,304`
- `vs-embed-native-mesh.c(4): 73,209,487,545`
- `builder-ab.c(3): 187,191,192`
- `bench.c(1): 101`
- `vs-embed-native.c(11): 226,239,241,252,321,330,373,945,962,1101,1563`
- `front-key.c(5): 31,33,34,35,73`
- `vs-interp.c(5): 285,338,349,351,1321`
- `run.c(4): 122,130,312,316`
- `mesh.c(18): 185,207,222,542,655,733,734,746,753,755,763,811,858,874,880,883,885,911`
- `vs-load.c(4): 341,345,349,356`
- `vs-aot.c(24): 108,128,157,189,396,398,549,564,587,767,771,786,803,869,875,886,907,938,982,987,1056,1057,1067,1069`
- `vs-embed.c(6): 241,936,1032,1036,1053,1089`

### gnu_ext — 65 lines in 19 files
- `vs-term.c(1): 26`
- `vs-boot.c(1): 127`
- `build.c(1): 24`
- `vs-bridge-net.h(4): 34,536,540,584`
- `sha256.h(1): 73`
- `vs.c(1): 28`
- `ab.c(1): 19`
- `vsmod.h(2): 114,119`
- `vs-embed-native-mesh.c(3): 293,389,567`
- `builder-ab.c(1): 18`
- `bench.c(1): 6`
- `vs-embed-native.c(18): 44,85,86,351,416,710,770,785,802,991,1124,1132,1141,1204,1497,1546,1629,1727`
- `front-key.c(1): 12`
- `vs-interp.c(3): 178,452,482`
- `run.c(1): 20`
- `mesh.c(4): 27,260,308,988`
- `vs-load.c(11): 22,57,72,109,126,130,146,154,198,206,214`
- `vs-aot.c(1): 54`
- `vs-embed.c(9): 47,126,346,879,914,1013,1121,1150,1789`

