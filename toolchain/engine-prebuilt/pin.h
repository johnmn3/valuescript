/* toolchain/engine-prebuilt/pin.h — the per-host native engine (vs, vs-aot, vs-load and the AOT objects of the front,
 * kernel and core+lib) bin/vs fetches on first run, by digest. Branch r8-artifacts/engine-native of johnmn3/valuescript.
 * Each host has its own PIN_COMMIT (the artifacts commit that actually contains that host's tarball) and the
 * file's sha256. A shared COMMIT with another host's leftover tarball is how linux-x86_64 broke on main d5f8e41de51
 * (COMMIT 4cab56a, linux zst digest 954b5ff4, file at that commit ce9fb7d1). Keep PIN.md in step. A host with no
 * pin exits 69 with a message; VS_PREBUILT=0 is the developer self-build with clang.wasm (bin/vs vs_boot).
 * fetch.sh reads this file itself, line by line: one `#define NAME "value"` per line, the common defines before the
 * first #if, and each host's block carrying its own ENGINE_PREBUILT_HOST. */
#define ENGINE_PREBUILT_PIN_REPO "johnmn3/valuescript"
#if defined(__APPLE__) && (defined(__aarch64__) || defined(_M_ARM64))
/* darwin-aarch64: the pack of disp-1207/c-first-run 37c72618be6 (key 8e958f2e8ecf252f), CROSS-BUILT ON LINUX — no Mac
 * and no CI (John 2026-12-08: build the Mac engine from the wasm toolchain). The programs by build.c's cross mode, the 36
 * modules and 1786 tier-up objects by `vs-aot --cross-pack` over the Linux pack's module C, compiled by clang.wasm
 * AArch64 (r8-artifacts/llvm-wasm) through cc-wasm-boot and linked by ld64.lld (ad-hoc signed) against the macOS headers
 * and libSystem stubs zig ships, used as files only (John 2026-12-08: "Yes"). 2026-12-08 12:57-2:28 AM ET; every
 * module.so and .o is Mach-O arm64. GAPS: not yet run on a Mac; inspect not packed. johnmn3/valuescript
 * r8-artifacts/engine-native 2a0b67d80f5, on top of the linux-x86_64 pack 446b5557335. No .zst: the .gz is two parts,
 * its joined digest re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "2a0b67d80f50653199c1801cf0f90411cdc16a06"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/2a0b67d80f50653199c1801cf0f90411cdc16a06"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "c5b0c20588ae810d7d760f0efcf2ef02138e6a8f38fea7019fac5d06fe87f8d7"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "96b8fbb6e63447526a7641e597b6aabf98805903074e7f31a38f024ddc0908a3" /* raw tar 723,005,440 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "8e958f2e8ecf252f"
#elif defined(__APPLE__) && (defined(__x86_64__) || defined(_M_X64))
#define ENGINE_PREBUILT_PIN_COMMIT ""
#define ENGINE_PREBUILT_PIN_BASE ""
#define ENGINE_PREBUILT_HOST "darwin-x86_64"
#define ENGINE_PREBUILT_ZST "engine-darwin-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(_WIN32) && (defined(__x86_64__) || defined(_M_X64))
/* No pack of this engine (fb6a6d6b368's) for windows-x86_64: unpinned, not pinned stale (John 2026-12-02: no builds for a host
 * with no tester; a workflow_dispatch with hosts=windows-x86_64 builds one). bec3ed349a's pack was r8-artifacts/engine-native
 * bf834305df. */
#define ENGINE_PREBUILT_PIN_COMMIT ""
#define ENGINE_PREBUILT_PIN_BASE ""
#define ENGINE_PREBUILT_HOST "windows-x86_64"
#define ENGINE_PREBUILT_ZST "engine-windows-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-windows-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(__linux__) && (defined(__aarch64__) || defined(_M_ARM64))
/* No pack of this engine (fb6a6d6b368's) for linux-aarch64: unpinned, not pinned stale (John 2026-12-02: no builds for a host
 * with no tester; a workflow_dispatch with hosts=linux-aarch64 builds one). bec3ed349a's pack was r8-artifacts/engine-native
 * af66f52260. */
#define ENGINE_PREBUILT_PIN_COMMIT ""
#define ENGINE_PREBUILT_PIN_BASE ""
#define ENGINE_PREBUILT_HOST "linux-aarch64"
#define ENGINE_PREBUILT_ZST "engine-linux-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(__linux__) && (defined(__x86_64__) || defined(_M_X64))
/* linux-x86_64: the pack of disp-1207/c-first-run dc6f8875f5c (main 59e81063f86 + Agent A's a-unbash-rb 1c323c4a03f + the
 * front seed re-minted from its sources; key 24745a72ae10e099), built by build-and-pack.sh on the lane box 2026-12-08
 * 3:10-3:34 AM ET (1456 s). Fresh-install check: THE PREPARE once on the first -e (68.7 s, no module compiled), then -e
 * 12-14 ms; fib 25 by -e tiers up from the pack's objects in 19.7 s and runs native at 19 ms. GAPS: the REPL fast-start
 * snapshot (host.instr.wasm) and inspect are not packed. johnmn3/valuescript r8-artifacts/engine-native 2dd3967929c.
 * No .zst: the .gz is three parts, its joined digest re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "2dd3967929c68e198ee75bee89ad99af5bb29ee8"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/2dd3967929c68e198ee75bee89ad99af5bb29ee8"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "02978e534d06dfcb0954c4dde11def6e7c770246d29071a02bcb04b7549dbad8"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "8edaaacf72d5a1ad8aa75d1888affa4668c62d1696216b604cb799cd5085fdfa" /* raw tar 747,171,840 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "24745a72ae10e099"
#else
#define ENGINE_PREBUILT_PIN_COMMIT ""
#define ENGINE_PREBUILT_PIN_BASE ""
#define ENGINE_PREBUILT_HOST ""
#define ENGINE_PREBUILT_ZST ""
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ ""
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#endif
