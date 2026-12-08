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
/* darwin-aarch64: the pack of disp-1207/c-first-run 91864228676 (key bf6cdbaedc46f784), the same sources as linux-x86_64's,
 * CROSS-BUILT ON LINUX — no Mac and no CI (John 2026-12-08: build the Mac engine from the wasm toolchain). The programs by
 * build.c's cross mode (rebuilt: unit 10 changes the engine), the 39 modules and 1786 tier-up objects by `vs-aot --cross-pack` over the Linux pack's module C,
 * compiled by clang.wasm AArch64 (r8-artifacts/llvm-wasm) through cc-wasm-boot and linked by ld64.lld (ad-hoc signed)
 * against the macOS headers and libSystem stubs zig ships, used as files only (John 2026-12-08: "Yes"). Every module.so
 * and .o is Mach-O arm64. GAPS: not yet run on a Mac; inspect not packed.
 * johnmn3/valuescript r8-artifacts/engine-native 9cda0e87d34. No .zst: the .gz is three parts, its joined digest re-read
 * from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "9cda0e87d34e92af97b593e73adc3757691ab8c2"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/9cda0e87d34e92af97b593e73adc3757691ab8c2"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "4a3c6ac2f22f6abe3274bdd7de0f49bcc17c71d86e66ee0bd8461820e2b12bc9"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "75a16e422f57c85af7f92f3c00f84fab24651645b735ad72fe98dbfbf03ac296" /* raw tar 770,365,440 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "bf6cdbaedc46f784"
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
/* linux-x86_64: the pack of disp-1207/c-first-run 91864228676 (B's units 10 and 11, b-u1011 67248cebc8a, merged over
 * main 79d285b4195; unit 10 changes the engine: vs-load.c, vs-bridge.h, vs-term.h; key bf6cdbaedc46f784), built by
 * build-and-pack.sh on the lane box 2026-12-08 5:22-5:36 PM ET (857 s; 39 modules; the engine programs rebuilt from
 * these sources). Fresh-install check: THE PREPARE once on the first -e (33.4 s, no module compiled), then -e 17-19 ms
 * and REPL 35 ms; fib 25 by -e tiers up from the pack's objects and runs native at 25 ms. GAPS: inspect not packed.
 * johnmn3/valuescript r8-artifacts/engine-native e0cc8547972. No .zst: the .gz is three parts, its joined digest re-read
 * from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "e0cc8547972d332e842debec6afd46e5be7e68bc"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/e0cc8547972d332e842debec6afd46e5be7e68bc"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "f55ed35f926ae3a6b1ba4563e15ea388154f8bed1e8bd97ad1c22a0fc0d46029"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "9002282b388aadcce38617b3fc3d6d9d671adeaa76149ca73fcdc35817ae0a98" /* raw tar 892,436,480 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "bf6cdbaedc46f784"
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
