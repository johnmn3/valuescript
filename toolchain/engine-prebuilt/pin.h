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
/* darwin-aarch64: the pack of e8153743cd (landing #22: E1 window gate, A data stack, C, the counter fix, B assoc chains; pair
 * 779e4339841e6054; source key 6cfd1700626250c4, engine key f4e752b2bd2e7b56), cross-built on Linux 2026-12-23
 * (clang.wasm AArch64; VS_AOT_STALL_S=3600; the modules' cross-pack 7360 s in two runs, the object store mostly cold;
 * 39 of 39 modules, 2827 of 2827 packed objects, all Mach-O arm64), published to
 * r8-artifacts/engine-native a6dbd3d3532; gz and zst re-read from GitHub after the push. Its gate is the first `vs upgrade` on
 * a Mac: not run yet. */
#define ENGINE_PREBUILT_PIN_COMMIT "a6dbd3d353246ce98477c9eeca88da857176543c"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/a6dbd3d353246ce98477c9eeca88da857176543c"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "cc4cf4ef4aaf1fc0313f51e1457dd75e6afd12a7f596a0054103478b3cfe0ec2"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "bdca5a99a1809e0df2af559a14a6b5c07ba1917ddc3beeb6ecf06f735af3b859"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "16e298994b54fa981788bd4d681b45b42932903c2017ddee99b94b0f3e231aae" /* raw tar 1,260,482,560 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "6cfd1700626250c4"
#define ENGINE_PREBUILT_ENGINE_KEY "f4e752b2bd2e7b56"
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
/* linux-x86_64: the pack of e8153743cd (landing #22: E1 window gate, A data stack, C, the counter fix, B assoc chains; pair
 * 779e4339841e6054; source key 6cfd1700626250c4, engine key f4e752b2bd2e7b56), built 2026-12-23 (build-and-pack 6815 s,
 * the pack compiler's object store cold). KNOWN FAILURES (PIN.md, "Known gate failures"): gate-fresh-clone pass=30 fail=2
 * skip=1, detranspile's exit 69 as on the pack of 0a30d4ff7b, and dist-tool over the 45 s limit it then had; 31/1/1 with
 * the limit raised. Published to r8-artifacts/engine-native 68f687d94dc; gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "68f687d94dc86f2a9ccf47e52c4486789daff710"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/68f687d94dc86f2a9ccf47e52c4486789daff710"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "cd3c6d77390bfba3f302f77e55042c8ba32ac5ad6b67186e924f5d49b9c8cd67"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "7fe09f8c14349a30b2fec2165206e49d9885498b3b892ca3d0f34cdd2d14f885"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "9c9adeeed37976cfb6ca6e5430136601fcef0c5cb023ba9633bd0633663e80a3" /* raw tar 1,320,693,760 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "6cfd1700626250c4"
#define ENGINE_PREBUILT_ENGINE_KEY "f4e752b2bd2e7b56"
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
