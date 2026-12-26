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
/* darwin-aarch64: the pack of c216dcb263 (see linux-x86_64's block; source key 4e42dfb503102274, engine key
 * 2fbd766865fac3b9), cross-built on Linux 2026-12-26 (clang.wasm AArch64; 39 of 39 modules, 2834 of 2834 packed
 * objects, modc and modi, all Mach-O arm64). The emitter's C texts are new, so the Mac object store missed on nearly
 * all of them: 7200 s, 471 s and 976 s of compiling over three resumed runs. Published to r8-artifacts/engine-native
 * 039bb5497b5; gz and zst re-read from GitHub after the push. Its gate is the first `vs upgrade` on a Mac: not run
 * yet. */
#define ENGINE_PREBUILT_PIN_COMMIT "039bb5497b52d906590900d24bd4d7c2291e5a7a"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/039bb5497b52d906590900d24bd4d7c2291e5a7a"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "09d75ca3d73997ec41212f913069e5a90c45ea3ed57f70fe7db4674f204da92a"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "37cfb6a6d05cfd05f3dabc1fa2d0d6f755ccb8811b6b6a63e46840bc623bb2bd"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "9caa21e984b885663cc8c527551b4ae240993ce42f0fb73128c7c525683ed9e9" /* raw tar 1,366,128,640 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "4e42dfb503102274"
#define ENGINE_PREBUILT_ENGINE_KEY "2fbd766865fac3b9"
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
/* linux-x86_64: the pack of c216dcb263 (the read paths: per-thread memories of the last record field, method and leaf
 * found, nth and long keys answered in the kernel, and small kernel helpers copied into their callers; the pair is
 * 7b174cfe60108016; source key 4e42dfb503102274, engine key 2fbd766865fac3b9), built 2026-12-26 with the bundled clang
 * (build-and-pack 4424 s, the core's and the front's C files all from the object cache; gcc does not finish three of the
 * kernel's, docs/maintenance.md). KNOWN FAILURE (PIN.md, "Known gate failures"): gate-fresh-clone pass=31 fail=1
 * skip=1, detranspile's exit 69; dist-tool passes; define-e 5 of 5; the first `vs -e` of a fresh clone 20 ms. Published
 * to r8-artifacts/engine-native 469e68a3244; gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "469e68a3244ab5cbe1fd86b6e0af70a9d2ceb4dd"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/469e68a3244ab5cbe1fd86b6e0af70a9d2ceb4dd"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "569c958945de94eb4be46c2b91f054b77ef85109f958e428f0eed30e3a522bab"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "31071aa53367de66ceb1958ad694f0ebb89167fe1fd50aa21588a2eff855df8b"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "b1097d4dda70e7a7838fbb17810d4a9cd1de8b6e319723f4ec05ba28782b6be5" /* raw tar 1,471,119,360 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "4e42dfb503102274"
#define ENGINE_PREBUILT_ENGINE_KEY "2fbd766865fac3b9"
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
