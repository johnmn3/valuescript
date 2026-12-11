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
/* darwin-aarch64: the pack of disp-1207/c-collate 01c11e11b7b (key 6148a451a5376ef7), the same sources as linux-x86_64's,
 * CROSS-BUILT ON LINUX — no Mac and no CI (John 2026-12-08: build the Mac engine from the wasm toolchain). The programs by
 * build.c's cross mode, the 36 modules and 2498 tier-up objects by `vs-aot --cross-pack` over the Linux pack's module C,
 * compiled by clang.wasm AArch64 (r8-artifacts/llvm-wasm) through cc-wasm-boot and linked by ld64.lld (ad-hoc signed)
 * against the macOS headers and libSystem stubs zig ships, used as files only (John 2026-12-08: "Yes"). Every module.so
 * and .o is Mach-O arm64; every module and object key equals the Linux pack's. GAPS: not yet run on a Mac; inspect not
 * packed. johnmn3/valuescript r8-artifacts/engine-native 85400cda180. No .zst: the .gz is three parts, its joined digest
 * re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "85400cda1808318e54176233a770f438aeb6418e"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/85400cda1808318e54176233a770f438aeb6418e"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "6c7233ad5a42315dae1e22fb87496bb7f58a29b4140de72ed18f754462da1c30"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "ff79690304eba069ea29ae3c9d4a83737baa1f6a660f418dc8ed81a6f56c2052" /* raw tar 960,460,800 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "6148a451a5376ef7"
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
/* linux-x86_64: the pack of disp-1207/c-collate 8763bdc575e (the arity row's allocation fix landed over the collation:
 * pair 53e611a8919c290b, core cf866ccfc73f4e3a, kernel 9a8f580b; key a062e266160ea234), built by build-and-pack.sh on
 * the lane box 2026-12-11 (1459 s over the last pack's store). Fresh-clone gate: the same rows as 01c11e11b7b's pack —
 * every path but detranspile (69, not ported to the native front) and inspect (skipped: atom.broker not checked out);
 * snapshot -e 13-14 ms, nothing compiled. GAPS: inspect not packed; a first new definition by -e compiles its C.
 * johnmn3/valuescript r8-artifacts/engine-native ed734ea89eb. No .zst: the .gz is three parts, its joined digest re-read
 * from GitHub. */
#define ENGINE_PREBUILT_PIN_COMMIT "ed734ea89eb277a575ea5b9ad283dd23cd729cc2"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/ed734ea89eb277a575ea5b9ad283dd23cd729cc2"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "80036072af88e213e451e06e1b9bcac1b8e97a352c02a08370708629936b19f8"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "f838ddb5d68b2e8ec6bd7ab72300667c9a8f0abda9b402dd83e55c0a9b9782ad" /* raw tar 1,044,848,640 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "a062e266160ea234"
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
