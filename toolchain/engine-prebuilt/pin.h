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
/* darwin-aarch64: the pack of claude/amazing-dijkstra-uj6ahi a9688b43da's sources (key 0c04ddf21880304f: the records
 * release model, ER-17's -e tier-up in src/engine/aot/vs.c, the ESC harvest e965bd74fe), built on macos-15 by
 * SeniorCareMarket/valuescript's engine-prebuilt workflow, the enterprise-paid CI mirror of this repository (johnmn3's
 * Actions are refused for billing): run 47736073616 from grok/release-model-1206-fib2, its first-run gate pass=31
 * fail=0 skip=2; one GAP (inspect not packed); published 2026-12-06 11:05 PM ET to its r8-artifacts/engine-native
 * ee593b376a9 (on top of 3b0ad25c58b's line). Digests re-read from GitHub on the box. So this host's block names its own
 * PIN_REPO (fetch.sh reads a host block's defines after the common ones); bin/vs fetches it with the gh login or
 * GH_TOKEN of an account that can read the mirror. The .zst is one part, the .gz two. */
#define ENGINE_PREBUILT_PIN_REPO "SeniorCareMarket/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "ee593b376a99ba8d9db73675397e756d45ed4c6e"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/SeniorCareMarket/valuescript/ee593b376a99ba8d9db73675397e756d45ed4c6e"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "3f64f8f8ae6ce7d55838d5f908a41815f6d28a4ec268b06a0f961b0e6b9331e2"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "fb38bdd176ed21fd4ae9b7ac79d837d03d6cf13e83681e968a4585cf5e4b7b8b"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "84c8494bb42546f1e8eb8ad72dfdcf573ddb4c09bc137a3522a4c09a56ebfcbf" /* raw tar 647,662,080 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "2b14cab1868dca18" /* 0c04ddf21880304f before release/ left the key (2026-12-07); the pack is unchanged */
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
/* linux-x86_64: the pack of claude/amazing-dijkstra-uj6ahi a9688b43da's sources (key 0c04ddf21880304f: the records
 * release model, ER-17's -e tier-up in src/engine/aot/vs.c, the ESC harvest e965bd74fe), built by build-and-pack.sh on
 * the lane box 2026-12-06 9:37-9:52 PM ET (872 s, cache carried from the 468b570d5c pack); one GAP (inspect not packed).
 * johnmn3/valuescript coord/engine-native-linux 8ce00779c3d, on top of 9005c387903 (key c5c062b58504468f). The .zst
 * is two parts, the .gz three; both joined digests re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "8ce00779c3dc11cababac810436d7c9c1eb9c430"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/8ce00779c3dc11cababac810436d7c9c1eb9c430"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "bbcc81a53b9472d399933490fc3d1bca55a47c8c60ed3c7c63f0c19b49b8bdd2"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "46c44f69ab516e26614e0df7eef607038e730e86c33b9a6894e5fcbb9a9aab70"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "196a7fca999e9a0d92bf416148abebed220873dde36a9e364e56580c88ff0bc1" /* raw tar 699,340,800 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "2b14cab1868dca18" /* 0c04ddf21880304f before release/ left the key (2026-12-07); the pack is unchanged */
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
