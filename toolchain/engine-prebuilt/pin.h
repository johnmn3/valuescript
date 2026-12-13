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
/* darwin-aarch64: the pack of 553096dc791 (the re-stamp landing: pair 3d8cfced6b2864da; key cfadd924e871e41d), the
 * same sources as linux-x86_64's, CROSS-BUILT ON LINUX — no Mac and no CI (John 2026-12-08: build the Mac engine from
 * the wasm toolchain). The programs by build.c's cross mode, the modules and tier-up objects by `vs-aot --cross-pack`
 * over the Linux pack's module C, compiled by clang.wasm AArch64 (r8-artifacts/llvm-wasm) through cc-wasm-boot and
 * linked by ld64.lld (ad-hoc signed) against the macOS headers and libSystem stubs zig ships, used as files only.
 * GAPS: not yet run on a Mac (no fresh-clone gate on this host); inspect not packed. johnmn3/valuescript
 * r8-artifacts/engine-native 03588a32842. No .zst: the .gz is in parts, its joined digest re-read from GitHub after the
 * push. */
#define ENGINE_PREBUILT_PIN_COMMIT "03588a32842e0f00e457410b78bfeec81214738d"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/03588a32842e0f00e457410b78bfeec81214738d"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "5b363f1213ad6c9c38975f1b9b045a8de870039f8c8cbb1966485762560a3827"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "7883352d82bf8403a89389f513ea237afe79d36ebaf1835dfe9c4fe795ef2d20" /* raw tar 965,908,480 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "cfadd924e871e41d"
#define ENGINE_PREBUILT_ENGINE_KEY "98a2ef06420972aa"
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
/* linux-x86_64: the pack of 553096dc791 (the re-stamp landing: pair 3d8cfced6b2864da with THE LITERAL WITHOUT A
 * LEAF, core 1788badfbb34934e, kernel 9a8f580b; key cfadd924e871e41d), built by build-and-pack.sh on the lane box
 * 2026-12-12 (4436 s, empty object cache). johnmn3/valuescript r8-artifacts/engine-native fbb3b3a21a9; the .gz is
 * three parts, its joined digest re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "fbb3b3a21a9c780dc7a669097a2729d3eaa206ae"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/fbb3b3a21a9c780dc7a669097a2729d3eaa206ae"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "6aec5d9b09ad2768b0a440cc0e7ff862ed9422e64853236104f5b0a96b96fc31"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "970fef294d6622b6d04909eb6fcc721553ae00c37c07e360ced369e4859e7114" /* raw tar 1,029,283,840 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "cfadd924e871e41d"
#define ENGINE_PREBUILT_ENGINE_KEY "98a2ef06420972aa"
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
