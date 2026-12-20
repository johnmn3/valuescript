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
/* darwin-aarch64: the pack of 41f42cafa21 (landing #20: units 3, 4 and 7 over main 775cfae3270, pair 84d843e7bb4b9a9b;
 * source key 7e6cd14eb228ed6f, engine key f4e752b2bd2e7b56), cross-built on Linux by Agent C 2026-12-17 (clang.wasm
 * AArch64; the cross vs-aot built from 41f42cafa21; VS_AOT_STALL_S=2400, as two module.c files took 900 and 937 s),
 * published to r8-artifacts/engine-native 43f0777d882; gz and zst re-read from GitHub after the push. Its gate is the
 * first `vs upgrade` on a Mac. */
#define ENGINE_PREBUILT_PIN_COMMIT "43f0777d882fb2c16256346d82c679bb1f1239da"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/43f0777d882fb2c16256346d82c679bb1f1239da"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "57c6625a749dd9cd6d935bb3a50df577a8d5e007cc0fcd1fb5b827363844f3a5"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "7b55a2b67c876becfe454b7e8b807f7ffba73f038050e651f8d1ccd82bf3d02b"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "add7d0bc8b86f1d24c0d1d25b86f23a015ff1c3d6f527ee239560329a81c9524" /* raw tar 1,188,147,200 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "7e6cd14eb228ed6f"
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
/* linux-x86_64: the pack of 0a30d4ff7b (landing #21: the perf builds 11 and 12 over main f7957e9f39, pair
 * 3c962a81719309be; source key 99986a4002a53418, engine key f4e752b2bd2e7b56), built 2026-12-20 (build-and-pack 5148 s;
 * gate-fresh-clone pass=31 fail=1 skip=1, the fail detranspile's exit 69 as on the pack of 41f42cafa21), published to
 * r8-artifacts/engine-native 842bf623a25; gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "842bf623a2522b1dd4c06e7fb5dfdb0b2b59abec"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/842bf623a2522b1dd4c06e7fb5dfdb0b2b59abec"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "751237528162f9268809b08afecd541a13bc7e34d38ee175f6d3369bec079120"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "be64c05325b42bcbe6a925d5998da26974c80c3acd1d41cfd97bc44bf940e0f9"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "a05e28842e1193c58a5e08b79c40fcbf9be764c805efe7679d48a30b03c0c3cc" /* raw tar 1,275,136,000 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "99986a4002a53418"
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
