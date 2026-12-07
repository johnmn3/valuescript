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
/* darwin-aarch64: the pack of grok/q7-native-first-1207b 9a7dda99730's sources (key 39c3d5e6daec1dcd: Q7 native-first over the
 * maintenance landing 1207c, which carries main 6d9f0895543's -e tier-up), built by SeniorCareMarket/valuescript's
 * engine-prebuilt workflow, the enterprise-paid CI mirror of this repository: run 47877801444 (both hosts, first-run gate
 * with compiles forbidden passed); published 2026-12-07 to its r8-artifacts/engine-native 2a938619478. Digests re-read
 * from GitHub on the box. The .zst is one part, the .gz two. */
#define ENGINE_PREBUILT_PIN_REPO "SeniorCareMarket/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "2a938619478ad5141dc8ac86837c50191c77b4cf"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/SeniorCareMarket/valuescript/2a938619478ad5141dc8ac86837c50191c77b4cf"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "0140fd9c630c5b29f14e4b4aa35054f8746cf2f4bb41c7e3721f007c014744e7"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "30e8c2c78b2ea0b7faf28c37f38a422333d622599a71a1f33802f80452d8e242"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "90617c8c310fd9298c4e02de0eeb34edc0cb28c77d444b042c67e2e4aaa4f6e4" /* raw tar 711,687,168 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "39c3d5e6daec1dcd"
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
/* linux-x86_64: the pack of grok/q7-native-first-1207b 9a7dda99730's sources (key 39c3d5e6daec1dcd: Q7 native-first over the
 * maintenance landing 1207c, which carries main 6d9f0895543's -e tier-up), built by SeniorCareMarket/valuescript's
 * engine-prebuilt workflow, the enterprise-paid CI mirror of this repository: run 47877801444 (both hosts, first-run gate
 * with compiles forbidden passed); published 2026-12-07 to its r8-artifacts/engine-native 2a938619478. Digests re-read
 * from GitHub on the box. The .zst is two parts, the .gz three. */
#define ENGINE_PREBUILT_PIN_REPO "SeniorCareMarket/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "2a938619478ad5141dc8ac86837c50191c77b4cf"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/SeniorCareMarket/valuescript/2a938619478ad5141dc8ac86837c50191c77b4cf"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "81be2b6aac8c6aa3e99dcba0df918f7e0e070ec1078a870f9dd614528d5068d4"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "fd66061afee5916fa38fe39edc48afc15b97c15b7ae2101343a0887974ff0a65"
#define ENGINE_PREBUILT_GZ_PARTS "3"
#define ENGINE_PREBUILT_SHA256 "58118fc947e87b03e682022593210294da0805b9d90cdf37b82b9d1aa09915c8" /* raw tar 817,131,520 B; fetched as .zst/.gz */
#define ENGINE_PREBUILT_SOURCE_KEY "39c3d5e6daec1dcd"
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
