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
/* darwin-aarch64: the pack of e24ca5616aa (pair 95a011effe3a3f6b; key cd5567bd8fd5ccf7), the same sources as
 * linux-x86_64's, CROSS-BUILT ON LINUX — no Mac and no CI (John 2026-12-08: build the Mac engine from the wasm
 * toolchain). The programs by build.c's cross mode, the 37 modules and 2496 tier-up objects by `vs-aot --cross-pack`
 * over the Linux pack's module C (3886 s), compiled by clang.wasm AArch64 (r8-artifacts/llvm-wasm) through
 * cc-wasm-boot and linked by ld64.lld (ad-hoc signed) against the macOS headers and libSystem stubs zig ships, used as
 * files only. Every program, module and object is Mach-O arm64; the module keys equal linux-x86_64's. GAPS: not yet
 * run on a Mac (no fresh-clone gate on this host); inspect not packed. johnmn3/valuescript
 * r8-artifacts/engine-native c401a8616e0. No .zst: the .gz is three parts, its joined digest re-read from GitHub after
 * the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "c401a8616e0a3bd37c4dacc448e1a934a65c1881"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/c401a8616e0a3bd37c4dacc448e1a934a65c1881"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "53cee8b5dcda97d29fdf83f065fdb513a0e163d86d31930e8de1e8bd004a01cf"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "ee08f0bb45aed68632d8ac78c9817a818dd9d0e4733429769af0cc63872f8813" /* raw tar 981,012,480 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "cd5567bd8fd5ccf7"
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
/* linux-x86_64: the pack of e24ca5616aa (THE DEFN'S VAR's in-place span insert and vs-emit-meta-val's set arm landed:
 * pair 95a011effe3a3f6b, core cf866ccfc73f4e3a, kernel 9a8f580b; key cd5567bd8fd5ccf7), built by build-and-pack.sh on
 * the lane box 2026-12-11 (2873 s). Fresh-clone gate: the same rows as the previous pack — detranspile exit 69 (not
 * ported to the native front), inspect skipped (atom.broker not checked out); first -e (+ 1 2) => 3 with no compile,
 * snapshot -e 16-18 ms; REPL first start 0.615 s, no compile. GAPS: inspect not packed; a first new definition by -e
 * compiles its C. johnmn3/valuescript r8-artifacts/engine-native 2c3e2a3653c. No .zst: the .gz is three parts, its
 * joined digest re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "2c3e2a3653c048bbe74b997f8abc3d5ca2f9527c"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/2c3e2a3653c048bbe74b997f8abc3d5ca2f9527c"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "7f9c089b3f08b304abde64cbcad9ca3dba1b7c0439583173357e63a23896c797"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "8582108c748c5b9cc4cdad36a4ebb89fd1047e361c36a36af31d484fbb23797e" /* raw tar 1,044,848,640 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "cd5567bd8fd5ccf7"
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
