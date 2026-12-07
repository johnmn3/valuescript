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
/* darwin-aarch64: the pack of land-main 5afd0d71ca's sources (key c12b97c75903830e: origin/main merged into
 * claude/amazing-dijkstra-uj6ahi 17a4014604, the phased refreeze a0f5a53f4b), built on macos-15 by
 * SeniorCareMarket/valuescript's engine-prebuilt workflow, the enterprise-paid CI mirror of this repository (johnmn3's
 * Actions are refused for billing): run 47769715432 from grok/land-main-1207b, its first-run gate pass=31 fail=0 skip=2;
 * one GAP (inspect not packed); published 2026-12-07 3:43 AM ET to its r8-artifacts/engine-native 3d6cd763fed.
 * Digests re-read from GitHub on the box. So this host's block names its own PIN_REPO (fetch.sh reads a host block's
 * defines after the common ones); bin/vs fetches it with the gh login or GH_TOKEN of an account that can read the
 * mirror. The .zst is one part, the .gz two. */
#define ENGINE_PREBUILT_PIN_REPO "SeniorCareMarket/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "8b7eb50746c7d8fed6b147a9dfe97974fc20a69e"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/SeniorCareMarket/valuescript/8b7eb50746c7d8fed6b147a9dfe97974fc20a69e"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "183016e505e30feb5c0b6c19826de4bd684553259545474256b16266deb4e472"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "cfb5ea758edc02f1900caababbbf00b4f40ac4f31492ccdccd94599a1843a003"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "0ef7c366d12e16c6e717425d30c6fc4bbf7f367aeaaadd1280247258b14e9d8b" /* raw tar 710,757,888 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "2a754c2cd6c0cdaa"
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
/* linux-x86_64: the pack of land-main 5afd0d71ca's sources (key c12b97c75903830e: origin/main merged into
 * claude/amazing-dijkstra-uj6ahi 17a4014604, the phased refreeze a0f5a53f4b), built by build-and-pack.sh on the lane box
 * 2026-12-07 2:11-3:11 AM ET (3590 s, cache carried from the 972a549652 attempt); one GAP (inspect not packed).
 * johnmn3/valuescript coord/engine-native-linux 7f758b0a97e, on top of 8ce00779c3d (key 0c04ddf21880304f). The .zst
 * is two parts, the .gz three; both joined digests re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "ce644e883d1b55f9d259f568cc1a04723ff67e51"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/ce644e883d1b55f9d259f568cc1a04723ff67e51"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "70af0897c4df8368b4ab2536f2565e87d358b843a9e15533878642f8284a1bd5"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "8bca8aa9e29e5d6cbb17da43e6597391de0560f3c66dc4b746df31a686801b2e"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "86ac647f4598fed3b267e30c35b807d3ea2b5a6c8d6937d53dad4cd1ac4323db" /* raw tar 799,979,520 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "2a754c2cd6c0cdaa"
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
