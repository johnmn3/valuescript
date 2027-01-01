/* toolchain/cc-wasm/pin.h — the clang+lld module the cc-wasm launcher fetches on first run, by digest (PIN.md "Built
 * modules"; keep the two in step). Branch r8-artifacts/llvm-wasm of johnmn3/valuescript, at a commit id, so the URL is
 * content-addressed twice: the commit, then each file's sha256. One native backend per module, picked by the CPU this
 * launcher was compiled for: X86;WebAssembly (x86_64 hosts) or AArch64;WebAssembly (arm64 hosts). */
#define CC_WASM_PIN_REPO "johnmn3/valuescript"
#define CC_WASM_PIN_COMMIT "270cf572da9e20bf8ac7fb6ee84bfdc1ea5556af"
#if defined(__aarch64__) || defined(_M_ARM64)
#define CC_WASM_PIN_MOD "llvm-aarch64-o2.wasm"
#define CC_WASM_PIN_ZST "llvm-aarch64-o2.wasm.zst"
#define CC_WASM_PIN_ZST_SHA256 "e304e86d0e3465e43d35a40becb59ade758c08be61c0708776988f263f1e37e6"
#define CC_WASM_PIN_SHA256 "2a371f5c298ff75595a36290c43a8bd72142666a35d851a30c9c55511e1d8f8e" /* 107,402,140 B: over GitHub's 100 MiB, fetched as .zst/.gz only */
#define CC_WASM_PIN_GZ "llvm-aarch64-o2.wasm.gz"
#define CC_WASM_PIN_GZ_SHA256 "f1ed1701bde34c4f9c1bd73b69bb0778ee877d6a469e3914e47c58c1ebd7b174"
#elif defined(__x86_64__) || defined(_M_X64)
#define CC_WASM_PIN_MOD "llvm-x86_64-o2.wasm"
#define CC_WASM_PIN_ZST "llvm-x86_64-o2.wasm.zst"
#define CC_WASM_PIN_ZST_SHA256 "08cbbf6d381e9298c5bbc12abffcf8d3655e4a9ea12fca0789a1e45bea15c09c"
#define CC_WASM_PIN_SHA256 "85825d8d2e61ee0a2bee882e9ae2a3f3a763e7323b267095d23130c100fb4aee" /* 106,356,436 B: over GitHub's 100 MiB, fetched as .zst/.gz only */
#define CC_WASM_PIN_GZ "llvm-x86_64-o2.wasm.gz"
#define CC_WASM_PIN_GZ_SHA256 "7c725bb90d940208a8a7650ffe66d46d8c6e98041620f94f5b0dd29547079f5e"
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
/* THE KIT (cc-wasm-boot.c): the module above precompiled for the host's baseline CPU, with a wasmtime 45.0.1 that runs it,
 * clang's headers and the linkers' names, in one archive: what an install fetches so that no machine compiles clang. Made by
 * kit.vs (PIN.md "The kit"). CC_WASM_KIT_COMMIT is the commit of CC_WASM_PIN_REPO that holds the four archives, or "none":
 * nothing is fetched (VS_CC_WASM_URL still names a folder that holds them) and each machine compiles the module once, about a
 * minute, at its `vs upgrade` or its first new function. check-pin.sh takes "none" or a commit where it finds the four files
 * with the digests below, and nothing else. A host with no kit has no CC_WASM_KIT and compiles the module itself. */
#define CC_WASM_KIT_COMMIT "none"
#if defined(__linux__) && defined(__x86_64__)
#define CC_WASM_KIT "clang-kit-linux-x86_64"
#define CC_WASM_KIT_OF "85825d8d2e61ee0a2bee882e9ae2a3f3a763e7323b267095d23130c100fb4aee"
#define CC_WASM_KIT_ZST_SHA256 "f4ede08f5791c8cbe38a941821a415f9e47d555424dd4c50f08e7420dbd0d49a"
#define CC_WASM_KIT_ZST_PARTS 1
#define CC_WASM_KIT_ZST_SIZE "55 MB"
#define CC_WASM_KIT_XZ_SHA256 "6a7d1283f943f02f4f8129389d1d74638835cc02c090ce37f1423a8f45744753"
#define CC_WASM_KIT_XZ_PARTS 1
#define CC_WASM_KIT_XZ_SIZE "49 MB"
#elif defined(__APPLE__) && defined(__aarch64__)
#define CC_WASM_KIT "clang-kit-darwin-aarch64"
#define CC_WASM_KIT_OF "2a371f5c298ff75595a36290c43a8bd72142666a35d851a30c9c55511e1d8f8e"
#define CC_WASM_KIT_ZST_SHA256 "cd413c705e641d8df6d0ecc711f1c8b82a65be4f65c60d8d8a363530a46bc8ee"
#define CC_WASM_KIT_ZST_PARTS 1
#define CC_WASM_KIT_ZST_SIZE "52 MB"
#define CC_WASM_KIT_XZ_SHA256 "c76f8669e781b2ddedcf0d6d0051686eecb2aa0ef80aa756ae3735d9dd55336c"
#define CC_WASM_KIT_XZ_PARTS 1
#define CC_WASM_KIT_XZ_SIZE "43 MB"
#endif
