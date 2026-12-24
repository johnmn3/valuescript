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
/* darwin-aarch64: the pack of 971455795a (the native module compiler: a new function compiles with no Java; source key c4eb951e331c748e,
 * engine key 0d69fcf76ba1f467; the compiler pair and front unchanged), cross-built on Linux
 * 2026-12-24 with warm stores (clang.wasm AArch64; the modules' cross-pack 43 s; 38 of 38 modules, 2827 of 2827 packed
 * objects, modc and modi, all Mach-O arm64), published to r8-artifacts/engine-native aadb393c07d; gz and zst re-read from
 * GitHub after the push. Its gate is the first `vs upgrade` on a Mac: not run yet. */
#define ENGINE_PREBUILT_PIN_COMMIT "aadb393c07d121fa002d866da86f15d67d588518"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/aadb393c07d121fa002d866da86f15d67d588518"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "e23e11cac34b8db5230de55b9187497ef80228c91810d54b25d95c277e92f857"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "956b203524260b99a88563aa8ce9e93fd594ec4d775cdacebfc1311f7578a4f3"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "73097d79f78693f4e089cea2568f547e0f9a5497a09ec7204dd197f9c8f9b7ab" /* raw tar 1,253,191,680 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "c4eb951e331c748e"
#define ENGINE_PREBUILT_ENGINE_KEY "0d69fcf76ba1f467"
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
/* linux-x86_64: the pack of 971455795a (the native module compiler: a new function compiles with no Java; source key c4eb951e331c748e,
 * engine key 0d69fcf76ba1f467; the compiler pair and front unchanged), built 2026-12-24 with warm
 * stores (build-and-pack 1459 s: three tools compiled again, their key is the source key). KNOWN FAILURES (PIN.md, "Known
 * gate failures"): gate-fresh-clone pass=30 fail=2 skip=1, detranspile's exit 69 and dist-tool over 60 s; define-e 5 of 5.
 * Published to r8-artifacts/engine-native bbe2f816a95; gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "bbe2f816a95d06badbef9224ef1b3bf1187cd6c1"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/bbe2f816a95d06badbef9224ef1b3bf1187cd6c1"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "eff2c9ca62e92dc346619801ba351803d0401e7da023f13a70758cf9156b899d"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "9b576f55ec33c656d3f327ee389c03f48bcab3abd693c9fdb583666e9d043e5e"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "3228684a211eb7ced51afd2a5b49777df2388e6c5e87ea4ff49761b2a668ad34" /* raw tar 1,316,710,400 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "c4eb951e331c748e"
#define ENGINE_PREBUILT_ENGINE_KEY "0d69fcf76ba1f467"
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
