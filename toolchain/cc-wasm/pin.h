/* toolchain/cc-wasm/pin.h — the clang+lld module the cc-wasm launcher fetches on first run, by digest (PIN.md "Built
 * modules"; keep the two in step). Branch r8-artifacts/llvm-wasm of johnmn3/valuescript, at a commit id, so the URL is
 * content-addressed twice: the commit, then each file's sha256. One native backend per module, picked by the CPU this
 * launcher was compiled for: X86;WebAssembly (x86_64 hosts) or AArch64;WebAssembly (arm64 hosts). */
#define CC_WASM_PIN_REPO "johnmn3/valuescript"
#define CC_WASM_PIN_COMMIT "9fbd8942ff592089d4ea6fdda765cedca96e76b6"
#define CC_WASM_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/9fbd8942ff592089d4ea6fdda765cedca96e76b6"
#if defined(__aarch64__) || defined(_M_ARM64)
#define CC_WASM_PIN_MOD "llvm-aarch64.wasm"
#define CC_WASM_PIN_ZST "llvm-aarch64.wasm.zst"
#define CC_WASM_PIN_ZST_SHA256 "07fa084f687be10adc6cd3bbd0b5643452e2f3a211bd02132b4a39a5753e6eaa"
#define CC_WASM_PIN_SHA256 "3d268142eb913b937a0cd378106ff62991433ac70f8dc7051f1352ebf7377b7f" /* 87,087,847 B */
#define CC_WASM_PIN_GZ "llvm-aarch64.wasm.gz"
#define CC_WASM_PIN_GZ_SHA256 "c870958388068c49d5f80b92e1c46a608a054a40b0bcece39c62bad75078dbe9"
#elif defined(__x86_64__) || defined(_M_X64)
#define CC_WASM_PIN_MOD "llvm-x86_64.wasm"
#define CC_WASM_PIN_ZST "llvm-x86_64.wasm.zst"
#define CC_WASM_PIN_ZST_SHA256 "15403f99903ff71e6732e047649f283921377f418ebf309cd6fd7c2845e9081d"
#define CC_WASM_PIN_SHA256 "7050f451a3b634a85cecea22d2e37de7b45d998d1805b65886206d9a20089791" /* 85,981,730 B */
#define CC_WASM_PIN_GZ "llvm-x86_64.wasm.gz"
#define CC_WASM_PIN_GZ_SHA256 "2b7e8c83f04b7f5fa7a0598dac5843f636e87403ad9c6d1b54f95fb5af1009cf"
#else /* any other CPU: the three-backend module (X86;AArch64;WebAssembly) */
#define CC_WASM_PIN_MOD "llvm.wasm"
#define CC_WASM_PIN_ZST "llvm.wasm.zst"
#define CC_WASM_PIN_ZST_SHA256 "46196935c4526e44d4b27b2bfce259703fd6858fa80bb91d016e5dd988133e63"
#define CC_WASM_PIN_SHA256 "fafec52e88e2ba663b389966b9d3d11605abbb7e62783d67ea25c284d12e6db0" /* 103,521,931 B */
#define CC_WASM_PIN_GZ "" /* no gzip copy: zstd is needed on these hosts */
#define CC_WASM_PIN_GZ_SHA256 ""
#endif
#define CC_WASM_PIN_RES "resource.tar.zst"
#define CC_WASM_PIN_RES_SHA256 "f4951350d994a3b49cc250a9a391cb17ae14945d2be5e4aabe89207b7482fc9a"
#define CC_WASM_PIN_RES_GZ "resource.tar.gz" /* the gzip copies: a host with no zstd (a stock Mac) */
#define CC_WASM_PIN_RES_GZ_SHA256 "bd4264642c7ed6da60bbfe04614b0717d8d7eeb86e054678e2df6a2f603d9473"
