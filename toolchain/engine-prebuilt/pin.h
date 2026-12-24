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
/* darwin-aarch64: the pack of b3c93f15bb (the launcher: unrelated edits ignored, the reason a line runs interpreted, a retry once its
 * cause is fixed; source key 6cfd1700626250c4, engine key 2473959cbdf96987; the compiler pair and front unchanged), cross-built
 * on Linux 2026-12-24 with warm stores (clang.wasm AArch64; VS_AOT_STALL_S=3600; the modules' cross-pack 406 s; 38 of 38
 * modules, 2827 of 2827 packed objects, all Mach-O arm64), published to r8-artifacts/engine-native cd2be10c99a; gz and zst
 * re-read from GitHub after the push. Its gate is the first `vs upgrade` on a Mac: not run yet. */
#define ENGINE_PREBUILT_PIN_COMMIT "cd2be10c99ad5247900303aaf47118bef71c32f4"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/cd2be10c99ad5247900303aaf47118bef71c32f4"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "a5da63fd8446d8f336be98a96c69178d4e552ddbaab49a1c5d5f26dbe242887a"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "cdb4cc017727a42af21030c3202149cd46ad7e82e3de1cb78a7c81debe8833b9"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "71fa2c23b747312d1c0eb3706cbc0e4b830cea06232b480c8da77729ccb6cbbc" /* raw tar 1,244,672,000 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "6cfd1700626250c4"
#define ENGINE_PREBUILT_ENGINE_KEY "2473959cbdf96987"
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
/* linux-x86_64: the pack of b3c93f15bb (the launcher: unrelated edits ignored, the reason a line runs interpreted, a retry once its
 * cause is fixed; source key 6cfd1700626250c4, engine key 2473959cbdf96987; the compiler pair and front unchanged), built
 * 2026-12-24 with warm stores (build-and-pack 724 s). KNOWN FAILURES (PIN.md, "Known gate failures"): gate-fresh-clone
 * pass=30 fail=2 skip=1, detranspile's exit 69 and dist-tool over 60 s, and define-e 7 of 8, its row 3 (no Java on PATH).
 * Published to r8-artifacts/engine-native ade4aab41bc; gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "ade4aab41bc9e38c4d1800b619232a42f133280b"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/ade4aab41bc9e38c4d1800b619232a42f133280b"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "e7d8a2ef541a07c756c92ffe0d163501ca45dde58ea41b826bc4aa8f07a94d11"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "e63ffa008ac4019dbd8d13e3c8c2e7791ce19f4037cb16c40401656fce053a48"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "3c6a1527ac0fddbe38fe95f0f4d0c82a3a96a9456dc8484237f547efc23bd5f3" /* raw tar 1,304,637,440 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "6cfd1700626250c4"
#define ENGINE_PREBUILT_ENGINE_KEY "2473959cbdf96987"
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
