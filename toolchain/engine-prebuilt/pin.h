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
/* The full first-run pack of 2de18ee7c99 (release/r8-clang-wasm: main's compiler 87094f05d35 and the REPL snapshot's
 * objects), SeniorCareMarket/valuescript engine-prebuilt run 46942541001 (macos-15; NEEDS macOS 15 OR LATER), published as
 * r8-artifacts/engine-native 920d63296f. Gate on a fresh tree, compiles forbidden: 26 pass, 5 fail (compile and compile
 * --aot of a user's file, detranspile without wabt, dist, build --plan: none a first-run path); snap-verify fail=0;
 * repl-verify fail=0. */
#define ENGINE_PREBUILT_PIN_COMMIT "920d63296ff67cd8175b5990dd517224053e9804"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/920d63296ff67cd8175b5990dd517224053e9804"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "11445126944da791d2a2c412aef676373051dde8cf2d005c387b3f65b7aea179"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "fc2e54ca4243dc2d31bcb77096077878d880ffb7c9124e19d67cb5ecdbc01a26"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "9c51dd61badff7befc4b0bc31d11e13ee18f8fa37ac1c34478a9181eb61d9de8" /* raw tar 592,310,784 B; fetched as .zst/.gz */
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
/* A BASE pack of 2de18ee7c99 built on the lane's box from a clean out/ (gcc 13.3, glibc 2.39, 869 s), published as
 * r8-artifacts/engine-native 29a7b69633: the engine, the front seed, the kernel, the core variants, eval-any, eval-snap
 * and the -e snapshot's objects — not the REPL, editor or tool programs. SeniorCareMarket run 46942541001's full linux
 * pack replaces it when it passes. */
#define ENGINE_PREBUILT_PIN_COMMIT "29a7b69633df295ded9b7c33d705c6f1eeefaa2d"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/29a7b69633df295ded9b7c33d705c6f1eeefaa2d"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "ac5c5ad6bf47a3fd821ab13726f82bfa757148402439f69aec78ec5c1986374f"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "a5630507d1f8209f1f1b0c4584e80d7b5d4407ed2888d1343ef7605e02f52c20"
#define ENGINE_PREBUILT_GZ_PARTS "1"
#define ENGINE_PREBUILT_SHA256 "71f93b07645abe749b92c8d9c32851166b843323368077bf6869d3b4b4b34b7b" /* raw tar 282,296,320 B; fetched as .zst/.gz */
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
