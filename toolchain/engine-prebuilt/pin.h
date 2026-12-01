/* toolchain/engine-prebuilt/pin.h — the per-host native engine (vs, vs-aot, vs-load and the AOT objects of the front,
 * kernel and core+lib) bin/vs fetches on first run, by digest. Branch r8-artifacts/engine-native of johnmn3/valuescript,
 * at a commit id, so the URL is content-addressed twice: the commit, then each file's sha256. A host with no pin, or
 * VS_PREBUILT=0, falls back to building with clang.wasm (bin/vs vs_boot). Keep PIN.md in step. */
#define ENGINE_PREBUILT_PIN_REPO "johnmn3/valuescript"
#define ENGINE_PREBUILT_PIN_COMMIT "4cab56a9dd148f87f6e1c8cc53ada729379460d3"
#define ENGINE_PREBUILT_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/4cab56a9dd148f87f6e1c8cc53ada729379460d3"
#if defined(__APPLE__) && (defined(__aarch64__) || defined(_M_ARM64))
#define ENGINE_PREBUILT_HOST "darwin-aarch64"
#define ENGINE_PREBUILT_ZST "engine-darwin-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "c284dcc79c6701208923398f5bc3aa64bce21ca3a486e6b57bd8e993159dd31e"
#define ENGINE_PREBUILT_GZ "engine-darwin-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "9814dbdfca877fe57d926718770f76c59f0629479012aa20431f7043f7cddebd"
#define ENGINE_PREBUILT_SHA256 "b6731ab218a27f0b626a6c4e6a71f6b87cf8bc31e24c9306a0b2785caadc5bf8" /* raw tar 161,797,632 B; fetched as .zst/.gz */
#elif defined(__APPLE__) && (defined(__x86_64__) || defined(_M_X64))
#define ENGINE_PREBUILT_HOST "darwin-x86_64"
#define ENGINE_PREBUILT_ZST "engine-darwin-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-darwin-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(_WIN32) && (defined(__x86_64__) || defined(_M_X64))
#define ENGINE_PREBUILT_HOST "windows-x86_64"
#define ENGINE_PREBUILT_ZST "engine-windows-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-windows-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(__linux__) && (defined(__aarch64__) || defined(_M_ARM64))
#define ENGINE_PREBUILT_HOST "linux-aarch64"
#define ENGINE_PREBUILT_ZST "engine-linux-aarch64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ "engine-linux-aarch64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#elif defined(__linux__) && (defined(__x86_64__) || defined(_M_X64))
#define ENGINE_PREBUILT_HOST "linux-x86_64"
#define ENGINE_PREBUILT_ZST "engine-linux-x86_64.tar.zst"
#define ENGINE_PREBUILT_ZST_SHA256 "954b5ff4d94762bbbd0b5418bb53f98e68b0b5b4c2198f7aa68b680af2bb7601"
#define ENGINE_PREBUILT_GZ "engine-linux-x86_64.tar.gz"
#define ENGINE_PREBUILT_GZ_SHA256 "bc99326813bf2c03fd961e2022751a6342075e802e9c6329d53cb64c09c0b8aa"
#define ENGINE_PREBUILT_SHA256 "5f6ec2ee664a970b9346c39c95d2d73e6c9ff7839da35f4620afaee8b088ab1f" /* raw tar 157,112,320 B; fetched as .zst/.gz */
#else
#define ENGINE_PREBUILT_HOST ""
#define ENGINE_PREBUILT_ZST ""
#define ENGINE_PREBUILT_ZST_SHA256 ""
#define ENGINE_PREBUILT_GZ ""
#define ENGINE_PREBUILT_GZ_SHA256 ""
#define ENGINE_PREBUILT_SHA256 ""
#endif
