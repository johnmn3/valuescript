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
/* The full first-run pack of 79a2cceeca's sources, built by engine-prebuilt run 46799489589 on macos-15: the engine,
 * the front seed, the kernel, the core variants, eval-any and the -e snapshot's objects, and the REPL, REPL host,
 * editor, src and tool programs. Its gate on a fresh tree, compiles forbidden: snap-verify PASS (snapshot published
 * after 26 s, -e 16-21 ms, 16.7 MB); 25 paths pass, 6 fail (-e with an option, compile and compile --aot of a user's
 * file, detranspile without wabt, dist, build --plan: nproc), none of them a first-run path. IT NEEDS macOS 15 OR LATER
 * (LC_BUILD_VERSION minos 15.0.0): the macOS-11 pack is engine-prebuilt run 46803357166's and replaces this pin.
 * The .gz is two parts (GitHub's 100 MiB limit); the .zst is one. */
#define ENGINE_PREBUILT_PIN_COMMIT "6712e670a8a71f07773033861bcaedb0d2492ac4"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/6712e670a8a71f07773033861bcaedb0d2492ac4"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "397a87765a563401aae185cb90eae6acca27806185ca7670d8e94e0e83bd5888"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "fdc72de73d223d68e8e172325ab88c6a887417bbc28f7148333926405e74c18f"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "1f41acaa30204d90c941611d61c94238a7de89d82b5ef7b0a2c4fcd34b01d69d" /* raw tar 477,989,376 B; fetched as .zst/.gz */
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
#define ENGINE_PREBUILT_PIN_COMMIT ""
#define ENGINE_PREBUILT_PIN_BASE ""
#define ENGINE_PREBUILT_HOST "windows-x86_64"
#define ENGINE_PREBUILT_ZST "engine-windows-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-windows-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(__linux__) && (defined(__aarch64__) || defined(_M_ARM64))
#define ENGINE_PREBUILT_PIN_COMMIT ""
#define ENGINE_PREBUILT_PIN_BASE ""
#define ENGINE_PREBUILT_HOST "linux-aarch64"
#define ENGINE_PREBUILT_ZST "engine-linux-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(__linux__) && (defined(__x86_64__) || defined(_M_X64))
/* A BASE pack built from 79a2cceeca's engine sources on the lane's box (gcc 13.3, glibc 2.39): the engine, the front
 * seed, the kernel, the core variants, eval-any, eval-snap, attach-sourcemap and the -e snapshot's objects — not the
 * REPL, editor or tool programs (GAPS-linux-x86_64.txt at that commit). It keeps linux current for these engine
 * sources until engine-prebuilt run 46799489589's full linux pack passes its gate and replaces it. */
#define ENGINE_PREBUILT_PIN_COMMIT "cdf4dab36277e85d37ab9689dbb2dca528471951"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/cdf4dab36277e85d37ab9689dbb2dca528471951"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "c05fbdd4253bc359c0f65ac2d4a54f6b1d7d19830d174a67968ebe55111ac949"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "2f52de8ac7f4984dd6f592afc5a41ff13ea48f4c5235e4274fa55ff140ce57f9"
#define ENGINE_PREBUILT_GZ_PARTS "1"
#define ENGINE_PREBUILT_SHA256 "ba529682d1a09444cad71b7aacafffba641aeb430c6eaac0521c9bb4a54e055d" /* raw tar 271,841,280 B; fetched as .zst/.gz */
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
