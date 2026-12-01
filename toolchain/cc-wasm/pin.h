/* toolchain/cc-wasm/pin.h — the clang+lld module the cc-wasm launcher fetches on first run, by digest (PIN.md "Built
 * module"; keep the two in step). Branch r8-artifacts/llvm-wasm of johnmn3/valuescript, at a commit id, so the URL is
 * content-addressed twice: the commit, then each file's sha256. */
#define CC_WASM_PIN_REPO "johnmn3/valuescript"
#define CC_WASM_PIN_COMMIT "476d4a04442602f230f3bd964b5e1af906d52944"
#define CC_WASM_PIN_BASE "https://raw.githubusercontent.com/johnmn3/valuescript/476d4a04442602f230f3bd964b5e1af906d52944"
#define CC_WASM_PIN_ZST "llvm.wasm.zst"
#define CC_WASM_PIN_ZST_SHA256 "46196935c4526e44d4b27b2bfce259703fd6858fa80bb91d016e5dd988133e63"
#define CC_WASM_PIN_SHA256 "fafec52e88e2ba663b389966b9d3d11605abbb7e62783d67ea25c284d12e6db0" /* llvm.wasm, 103,521,931 B */
#define CC_WASM_PIN_RES "resource.tar.zst"
#define CC_WASM_PIN_RES_SHA256 "f4951350d994a3b49cc250a9a391cb17ae14945d2be5e4aabe89207b7482fc9a"
