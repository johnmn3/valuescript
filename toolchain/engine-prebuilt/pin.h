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
/* darwin-aarch64: the pack of 05fa59f5c0e (landing #19: units 3, 4, 7 and u1-fast's inference, pair a0388bd686e1352b,
 * the bundle-limit fix 218faa6c26d; source key 37d18a9da6249170, engine key f4e752b2bd2e7b56), cross-built on Linux by
 * Agent C 2026-12-16 (clang.wasm AArch64; the cross vs-aot built from 05fa59f5c0e), published to
 * r8-artifacts/engine-native ca9bb1ea260; gz and zst re-read from GitHub after the push. Its gate is the first `vs upgrade` on a Mac. */
#define ENGINE_PREBUILT_PIN_COMMIT "ca9bb1ea2608e240a544fb7b46fe0ccc3c39fe77"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/ca9bb1ea2608e240a544fb7b46fe0ccc3c39fe77"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "0877c67390ae0ba302e57e8495abc5bf7dcce12f9a933c4b423bd3a851ac1250"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "2737591b7d563811bf538588488b5bb8c7bc9fc5144ea13cabe8693a4c72382b"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "2d9db3f96317aa96822f4d120a46291440399becf2cd0913fad261d489f322ac" /* raw tar 1,083,422,720 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "37d18a9da6249170"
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
/* linux-x86_64: the pack of 05fa59f5c0e (landing #19: units 3, 4, 7 and u1-fast's inference, pair a0388bd686e1352b,
 * the bundle-limit fix 218faa6c26d; source key 37d18a9da6249170, engine key f4e752b2bd2e7b56), built by Agent C
 * 2026-12-16 on a warm vs-aot cache, published to r8-artifacts/engine-native a3af3b4dc37; gz and zst re-read from
 * GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "a3af3b4dc37ee6fe75395856a168edfff75bc9ae"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/a3af3b4dc37ee6fe75395856a168edfff75bc9ae"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "eab00980563e28244c32de45d71d2d4d25576415d49ba50218b62bc5b5a39b38"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "a0b19618cb789561d895b5911a342fe041b18d87e332c11dad3d616ce914344b"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "c7a9a3672c7864d74e8ffd8bdc94ceed6c69392915f8b3fda591880d0a9e3ec3" /* raw tar 1,148,385,280 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "37d18a9da6249170"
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
