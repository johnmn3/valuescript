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
/* darwin-aarch64: the pack of claude/serene-meitner-cufenk 5105149843f's sources (key c5c062b58504468f: the 2026-12-04
 * top-level cleanup), built on macos-15 by SeniorCareMarket/valuescript's engine-prebuilt workflow, the enterprise-paid CI
 * mirror of this repository (johnmn3's Actions are refused for billing; John 2026-12-03: "have the build system do the
 * builds"): run 47454003634, darwin-aarch64 1h24m44s, its first-run gate pass=31 fail=0 skip=2 (detranspile: no wabt
 * on the image; inspect: no atom.broker); published 2026-12-04 to its r8-artifacts/engine-native 3b0ad25c58b. So this
 * host's block names its own PIN_REPO (fetch.sh reads a host block's defines after the common ones); bin/vs fetches it
 * with the gh login or GH_TOKEN of an account that can read the mirror. The .zst is one part, the .gz two. */
#define ENGINE_PREBUILT_PIN_REPO "SeniorCareMarket/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "3b0ad25c58be0032c89b87e6db5377c973972135"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/SeniorCareMarket/valuescript/3b0ad25c58be0032c89b87e6db5377c973972135"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "3a9ebe2959a9f96015f34d74a5c3da3a109e8fe709e9e10220258dbd2fd9df49"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "88080c1972428761309caed7a2db060ab5187c2b041d65b812c936e442a28498"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "c8ffb77b9fb333ca9369009f386f2f3b7060a0b1fd81f8dde864fef895c3a841" /* raw tar 630,451,200 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "c5c062b58504468f"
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
/* linux-x86_64: the pack of claude/serene-meitner-cufenk 5105149843f's sources (key c5c062b58504468f: the 2026-12-04
 * top-level cleanup), built by build-and-pack.sh on a lane box 2026-12-04 7:05-7:21 PM ET (949 s); gate-fresh-clone at
 * 873275a90 PASS (31 pass, 0 fail, 2 skip; no wasm2wat on PATH, as on the coordinator box). johnmn3/valuescript
 * coord/engine-native-linux 9005c387903, on top of the coordinator's 545432d7070 (main 4d23df1c071's pack, key
 * f6cceee182981518, which the cleanup's sources outdate). No zstd on that box: .gz only, three parts. The .zst is the
 * same raw tar recompressed by pack.sh's zstd -19 --long=27 (no rebuild) on a lane box 2026-12-05, published as
 * r8-artifacts/engine-native 65abe9748e5 on top of 9005c387903: two parts; the .gz parts are unchanged there. */
#define ENGINE_PREBUILT_PIN_COMMIT "65abe9748e5cba2ab8c2e7e67fede6cd710971c0"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/65abe9748e5cba2ab8c2e7e67fede6cd710971c0"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "aa2f1d72e7b9b5658cb10d3edb292f6d4bcd074739ed47eb86360270c5c288b6"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "0f7c65094cbb08383cb396242d04b2f20606803a46c0ed6ca6fbef252428785e"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "61fb128e1ce2b5cd063b3f7af8724f47f6740c428bc0807954208b10914d3a9f" /* raw tar 697,886,720 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "c5c062b58504468f"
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
