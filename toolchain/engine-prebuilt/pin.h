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
/* darwin-aarch64: the pack of 155f137c31c (landing #23, see linux-x86_64's block; source key 31b477beaecd33f8, engine key
 * 0d69fcf76ba1f467, the engine and front unchanged), cross-built on Linux 2026-12-25 (clang.wasm AArch64; 39 of 39
 * modules, 2827 of 2827 packed objects, modc and modi, all Mach-O arm64). The 2827 objects are byte-equal to the pack of
 * 971455795a's, and the 26 modules both packs hold differ only in the linker's temporary name, its UUID and signature,
 * and libSystem's recorded version (1336, was 1351; the compatibility version is 1 in both). Published to
 * r8-artifacts/engine-native f872ccb3321; gz and zst re-read from GitHub after the push. Its gate is the first `vs upgrade` on a
 * Mac: not run yet. */
#define ENGINE_PREBUILT_PIN_COMMIT "f872ccb3321dd7e4dc05b4f97c435a1487a0f177"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/f872ccb3321dd7e4dc05b4f97c435a1487a0f177"
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "205556ffcd479e7da12d8fddb1c10f1805817558f52e035fae36dcab81861a47"
#define ENGINE_PREBUILT_ZST_PARTS "2"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "a1281a4db661fcd3b9b6e831e729c591ec4f758207ea7f883feddb716e54f66a"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "5b0aee61235832735785058e22877c888ad658522d9a3fae0d3b07175862290d" /* raw tar 1,241,559,040 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "31b477beaecd33f8"
#define ENGINE_PREBUILT_ENGINE_KEY "0d69fcf76ba1f467"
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
/* linux-x86_64: the pack of 155f137c31c (landing #23: function-value tables past one block, base64 that skips what is no
 * base64 character, eve.bin in place of the byte-string layer, and one read per parent for a tree's missing children;
 * source key 31b477beaecd33f8, engine key 0d69fcf76ba1f467, the engine and front unchanged), built 2026-12-24
 * (build-and-pack 5219 s). KNOWN FAILURE (PIN.md, "Known gate failures"): gate-fresh-clone pass=31 fail=1 skip=1,
 * detranspile's exit 69; dist-tool passes; define-e 5 of 5; the first `vs -e` of a fresh clone 20 ms. Published to
 * r8-artifacts/engine-native df49fb394ca; gz and zst re-read from GitHub after the push. */
#define ENGINE_PREBUILT_PIN_COMMIT "df49fb394cafbe89d9dff64ce26a0508e5aca82b"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/df49fb394cafbe89d9dff64ce26a0508e5aca82b"
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "b4df74313df14629b5fadd145848c063017d8a4a8fb7888ac25b28d0ec60a1c6"
#define ENGINE_PREBUILT_ZST_PARTS "3"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "793b418b964077ff97d35998292dd6780b009667674ad0f3ed98b0627ba5c071"
#define ENGINE_PREBUILT_GZ_PARTS "4"
#define ENGINE_PREBUILT_SHA256 "b7dd1c344e22356e60f350a531e71585e70b0ae6c93a955ac4fce9fa6c342232" /* raw tar 1,305,712,640 B; fetched as .zst or .gz */
#define ENGINE_PREBUILT_SOURCE_KEY "31b477beaecd33f8"
#define ENGINE_PREBUILT_ENGINE_KEY "0d69fcf76ba1f467"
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
