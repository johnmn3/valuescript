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
/* darwin-aarch64: the pack of cd53d1a95e5 (ts/release-collate with its re-made front seed; source key 3ca7d5aa73871d98,
 * engine key fecc100fefc40112), built and published by teavm-driver 2026-12-14 (r8-artifacts/engine-native
 * cd2ee2fc27c; digests re-read from GitHub after the push). Pinned by Agent C from the published PIN file. */
#define ENGINE_PREBUILT_PIN_COMMIT "cd2ee2fc27cb31e780dbd7274e7807fd4f3c2362"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/cd2ee2fc27cb31e780dbd7274e7807fd4f3c2362"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "e83d8a66c90eb4453d6f6e367964d8e7e3e1c18ad1c9ac9b7dbee3f05d9e0836"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "0c54058a8596de7b32ea97a37b044cf8e6bb6cbc535eda66eca8ff13ee596da2"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "98cf81af60eb185e67f65e95c54109501b616bebccf94bee1cfcf2f370963bf3" /* raw tar 964,177,920 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "3ca7d5aa73871d98"
#define ENGINE_PREBUILT_ENGINE_KEY "fecc100fefc40112"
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
/* linux-x86_64: the pack of cd53d1a95e5 (ts/release-collate with its re-made front seed; source key 3ca7d5aa73871d98,
 * engine key fecc100fefc40112), built and published by teavm-driver 2026-12-14 (r8-artifacts/engine-native
 * cd2ee2fc27c; digests re-read from GitHub after the push). Pinned by Agent C from the published PIN file. */
#define ENGINE_PREBUILT_PIN_COMMIT "cd2ee2fc27cb31e780dbd7274e7807fd4f3c2362"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/cd2ee2fc27cb31e780dbd7274e7807fd4f3c2362"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "8747c0e20537aef4cfb94f52296cf3e4e6944ceee30f1d076ee9fc8247273c97"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "c456b209219c5c0a27c54ab3778a954b88d0193b00144e4c027851ca0c3f8403"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "cea45c8e2a359fa262625b71ab309251e596be25a6abd72180885f82c9b96aac" /* raw tar 1,015,592,960 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "3ca7d5aa73871d98"
#define ENGINE_PREBUILT_ENGINE_KEY "fecc100fefc40112"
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
