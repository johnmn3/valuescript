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
/* darwin-aarch64: the pack of 2027-01-01 (see linux-x86_64's block; source key 5c87f6dca50a9b14, engine key
 * a4215f6164dea6f6), cross-built on Linux (clang.wasm AArch64; 42 modules, 10,411 packed objects, modc and the
 * engine's programs, all Mach-O arm64). Published to r8-artifacts/engine-native 083eb15a1c6; gz and zst re-read from GitHub
 * after the push. Its gate is the first `vs upgrade` on a Mac: not run yet. */
#define ENGINE_PREBUILT_PIN_COMMIT "083eb15a1c67f567f3abf1b2c947a70076f63f6f"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/083eb15a1c67f567f3abf1b2c947a70076f63f6f"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "cbcffa5b1a5c9a2b60a79caaf63f4369cab0632758be9f894b9efcb340b879e9"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "0af029688d63a16910aeba1287aa8048c5ab50ac72bee7784c506d53d982d338"
#define ENGINE_PREBUILT_GZ_PARTS "6"
#define ENGINE_PREBUILT_SHA256 "24589efc49f9ba2e25d8c219e4cfbb0354db8e42e05bb885847d8378a4ae9c88" /* raw tar 1,947,156,480 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "5c87f6dca50a9b14"
#define ENGINE_PREBUILT_ENGINE_KEY "a4215f6164dea6f6"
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
/* linux-x86_64: the pack of 2027-01-01 (the pair is 4f507b7cbcde4f69, the front fc2d8ba25d72fa26; source key
 * 5c87f6dca50a9b14, engine key a4215f6164dea6f6): the module translator written in ValueScript and no Java; the
 * evaluator's machine code by unit, so a new function in `vs -e` is compiled alone; eve's stream and part of eve's
 * machine code. Built with the bundled clang. KNOWN FAILURES (PIN.md, "Known gate failures"): gate-fresh-clone at the
 * default 65,530 memory maps, pass=31 fail=1 skip=1, detranspile's exit 69; eve-first, stopped after its 900 s;
 * define-e 14 of 14; the first `vs -e` of a fresh clone 24 ms. Published to r8-artifacts/engine-native cc14c89d9f3;
 * gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "cc14c89d9f3cef2f276e5be21313d6055c88eaaf"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/cc14c89d9f3cef2f276e5be21313d6055c88eaaf"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "8707617bc3eb164ef7751a81f161e09f989c969e23b8dca0dda5d7dc7f865e74"
#define ENGINE_PREBUILT_ZST_PARTS "4"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "74930b89ba3e8b58b64da2fb2e1cb9b8b4f128a44649bc488fa1aedd98a8f41d"
#define ENGINE_PREBUILT_GZ_PARTS "6"
#define ENGINE_PREBUILT_SHA256 "3ea8c53cb9d3ea1f020a4d6533d0cc918554559536b20cdf64dc5af7d2a78eb8" /* raw tar 2,147,809,280 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "5c87f6dca50a9b14"
#define ENGINE_PREBUILT_ENGINE_KEY "a4215f6164dea6f6"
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
