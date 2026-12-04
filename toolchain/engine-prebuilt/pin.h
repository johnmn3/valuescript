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
/* darwin-aarch64: the pack of the explicit-upgrade tree's sources (key db5a2af2527fedad; tree of e27715a7e0b, the
 * vs.c front-fallback + bin/vs upgrade commit), built on macos-15 by SeniorCareMarket/valuescript's engine-prebuilt
 * workflow, the enterprise-paid CI mirror of this repository (johnmn3's Actions are refused for billing; John
 * 2026-12-03: "have the build system do the builds"); published 2026-12-04 to its r8-artifacts/engine-native
 * 8b8a74204c2. So this host's block names its own PIN_REPO (fetch.sh reads a host block's defines after the common
 * ones); bin/vs fetches it with the gh login or GH_TOKEN of an account that can read the mirror. The .zst is one
 * part, the .gz two. */
#define ENGINE_PREBUILT_PIN_REPO "SeniorCareMarket/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "8b8a74204c2f4d9d2e4e03c9934259fea72c1a84"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/SeniorCareMarket/valuescript/8b8a74204c2f4d9d2e4e03c9934259fea72c1a84"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "0f2a6017364f2643752f0984e90c31a9381724d3d8f193feac393d3490d67dc1"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "eb15d05c00c12e121e8800a22d57be4f3dfe7c7ec9db8d36eb5418aac761bf69"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "58bbdab20e3fa9d278cb7a5e30c18b7c74fdb7d0080a4bbbd119796d21e7385f" /* raw tar 630,449,152 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "db5a2af2527fedad"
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
/* linux-x86_64: the pack of main 4d23df1c071's sources (key f6cceee182981518: the explicit-upgrade vs.c), built by
 * build-and-pack.sh on the coordinator box 2026-12-04 12:25-1:29 PM ET (3825 s), gate.sh PASS; johnmn3/valuescript
 * coord/engine-native-linux 545432d7070. No zstd on that box: .gz only, three parts. The previous pack (02cc310c9ea,
 * r8-artifacts/engine-native 691c01f9f4d) was stale for this vs.c: every fresh Linux clone of 4d23df1c071 exited 69. */
#define ENGINE_PREBUILT_PIN_COMMIT "545432d70708300076081ecb023bdd783abd45a9"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/545432d70708300076081ecb023bdd783abd45a9"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST ""
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "bc3435577c16d26dd7ee9d04551bd23d62d4af1d6f761264d11faf1cab39d71d"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "474022490e86ca60ef9838cc7290c6ff19e844fe6b6124026a88ebd7a9558d05" /* raw tar 685,649,920 B; fetched as .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "f6cceee182981518"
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
