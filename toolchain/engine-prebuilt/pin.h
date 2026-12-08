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
/* darwin-aarch64: the pack of disp-1207/c-first-run 8568cab1a4f (key 9508d0276d9def15), the same commit as linux-x86_64's,
 * CROSS-BUILT ON LINUX — no Mac and no CI (John 2026-12-08: build the Mac engine from the wasm toolchain). The programs by
 * build.c's cross mode, the 37 modules and 1786 tier-up objects by `vs-aot --cross-pack` over the Linux pack's module C,
 * compiled by clang.wasm AArch64 (r8-artifacts/llvm-wasm) through cc-wasm-boot and linked by ld64.lld (ad-hoc signed)
 * against the macOS headers and libSystem stubs zig ships, used as files only (John 2026-12-08: "Yes"). Every module.so
 * and .o is Mach-O arm64. GAPS: not yet run on a Mac; inspect not packed.
 * johnmn3/valuescript r8-artifacts/engine-native 86ae1d7acca. No .zst: the .gz is two parts, its joined digest re-read
 * from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "86ae1d7acca5438955003ea703a6043b4b6ca406"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/86ae1d7acca5438955003ea703a6043b4b6ca406"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "c235eeebd0f2c6fb71404d0af03c6e933fd329c5e58712acb0d6052e20fcbe3a"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "418f0f0a1e2cd17c3b353ba8099c71aa8fe523c9b1345338b70ded72a7483f12" /* raw tar 724,500,480 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "9508d0276d9def15"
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
/* linux-x86_64: the pack of disp-1207/c-first-run 8568cab1a4f (main b3b9679b731 + Agent A's a-env-release ed14aa5507a + the
 * front seed re-minted from its sources; key 9508d0276d9def15), built by build-and-pack.sh on the lane box 2026-12-08
 * 4:55-5:19 AM ET (1442 s); 37 modules, the REPL snapshot's now harvested. Fresh-install check: THE PREPARE once on the
 * first -e (25.4 s, no module compiled), then -e 17-22 ms and REPL 30-36 ms; fib 25 by -e tiers up from the pack's objects
 * and runs native at 26 ms. GAPS: inspect not packed. johnmn3/valuescript r8-artifacts/engine-native 92a293c67fd. No .zst:
 * the .gz is three parts, its joined digest re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "92a293c67fd28fb5c871ae0aeba7449c4b657408"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/92a293c67fd28fb5c871ae0aeba7449c4b657408"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "d8385495a746f4e0d2d792da6c5b2124afe5798cf82e35edd9aa105d07a657b9"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "f788377a77068fc7ddeec4f2aeaf14711ba7f7cd4bf94b1a66fcae049c407b5f" /* raw tar 843,315,200 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "9508d0276d9def15"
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
