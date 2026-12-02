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
/* The full first-run pack of bec3ed349a's sources, built by engine-prebuilt run 46815645812 on macos-15 (minos 15.0:
 * NEEDS macOS 15 OR LATER), published from that run's artifact on 2026-12-02 by the R8 lane: the run's publish job was
 * not started (GitHub: recent account payments have failed or the spending limit needs to be increased). Its gate on a
 * fresh tree, compiles forbidden: 26 paths pass, 5 fail (compile and compile --aot of a user's file, detranspile without
 * wabt, dist, build --plan), none a first-run path; snap-verify fail=0; repl-verify fail=0 (first start 2.957 s, the kept
 * entry 0.265-0.275 s). The .gz is two parts (GitHub's 100 MiB limit); the .zst is one. */
#define ENGINE_PREBUILT_PIN_COMMIT "6d7144ab528fffe634fe9b3224e947f7d0d6c8cc"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/6d7144ab528fffe634fe9b3224e947f7d0d6c8cc"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "a9b6909f12bef413b2f8d3cdd253f2f6a8254cb012f0b38fc3e7c1772c302115"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "cf02980c0f5e9d0265469f5e6ea861dd50910607980d4ba9518bb602d672b95f"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "322a495c5efb53fb398bdffe72c36727fe7481210c9167e2c9314071c53c271f" /* raw tar 509,408,768 B; fetched as .zst/.gz */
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
/* The pack of bec3ed349a's sources, engine-prebuilt run 46815645812 (windows runner, MINGW64_NT-10.0-26100), published
 * from the run's artifact by the R8 lane (publish job not started: Actions billing). The Windows job runs no fresh-clone
 * gate: this pack is unverified on a clone. */
#define ENGINE_PREBUILT_PIN_COMMIT "bf834305df619fbb63ec72493c6be127d50d057a"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/bf834305df619fbb63ec72493c6be127d50d057a"
#define ENGINE_PREBUILT_HOST "windows-x86_64"
#define ENGINE_PREBUILT_ZST "engine-windows-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "192e736daaddaeaf8e807f6536d76e512881307372b52ac542c51eef6111f144"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-windows-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "eaa1b324579b83869fc4790f6b01f1cb31bad57ad69926addbcb2f6d350e099c"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "77ff0e7dfdda013ab6d9679b1faf891e4097a4b7959a71a9b3d40e2b9f370f11" /* raw tar 493,352,960 B; fetched as .zst/.gz */
#elif defined(__linux__) && (defined(__aarch64__) || defined(_M_ARM64))
/* The full first-run pack of bec3ed349a's sources, engine-prebuilt run 46815645812, published from the run's artifact
 * by the R8 lane (publish job not started: Actions billing). snap-verify fail=0; repl-verify fail=0 (the kept entry
 * 0.37-0.59 s). */
#define ENGINE_PREBUILT_PIN_COMMIT "af66f522606fa931f28a488e5d7c590e5dc0935c"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/af66f522606fa931f28a488e5d7c590e5dc0935c"
#define ENGINE_PREBUILT_HOST "linux-aarch64"
#define ENGINE_PREBUILT_ZST "engine-linux-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "bdfe548fdd469a824a34ed76239d9ad7381cb035a321e695db480e4ccc1ad8af"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-linux-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "6d204a2d0f930b861d9e363c34adcf7d60eee4a05d02dea531ae06f84b3a3f0d"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "eea7630d1575bde85edbac7c687dc8b0719789021b3c36f6718fa68d054ac993" /* raw tar 620,308,480 B; fetched as .zst/.gz */
#elif defined(__linux__) && (defined(__x86_64__) || defined(_M_X64))
/* The full first-run pack of bec3ed349a's sources, engine-prebuilt run 46815645812 (ubuntu runner), published from the
 * run's artifact by the R8 lane (its publish job was not started: Actions billing). Gate: 26 pass, 5 fail (the five
 * non-first-run paths above); snap-verify fail=0; repl-verify fail=0 (the kept entry 0.60-0.83 s). */
#define ENGINE_PREBUILT_PIN_COMMIT "f60d8e489b5b37483566370457aecd7f7e4b6d88"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/f60d8e489b5b37483566370457aecd7f7e4b6d88"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "05d758b0ddc262c4960e0da7b65c1d4f0a26abf1f28b453be81959bd9c3eb56c"
#define ENGINE_PREBUILT_ZST_PARTS "1"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "35f97d9c232e2e9ee3b40a3cfc3ae7d570d79b4216c3e2396d836fc1d49a9848"
#define ENGINE_PREBUILT_GZ_PARTS "2"
#define ENGINE_PREBUILT_SHA256 "129d671317a4a4e246e999329d8a3fda1f23fc49556c822a29d26bb989ec1613" /* raw tar 587,069,440 B; fetched as .zst/.gz */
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
