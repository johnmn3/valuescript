# r8-artifacts/llvm-wasm — clang+lld as one wasm32-wasip1 multicall module (R8)

- `llvm.wasm.zst` — zstd -19 of llvm.wasm (X86;AArch64;WebAssembly, MinSizeRel, --strip-all, LTO off), built by
  toolchain/cc-wasm/build-llvm-wasm.cmake on release/r8-clang-wasm; raw sha256
  fafec52e88e2ba663b389966b9d3d11605abbb7e62783d67ea25c284d12e6db0, 103,521,931 B. RECEIPT.txt is the build's receipt.
- `resource.tar.zst` — the clang resource headers (resource/include) from the same build.

    zstd -d llvm.wasm.zst -o llvm.wasm && sha256sum llvm.wasm
    zstd -dc resource.tar.zst | tar -x
- `llvm-x86_64.wasm.zst` — zstd -19 of the slim x86_64-host module (X86;WebAssembly, MinSizeRel, --strip-all, LTO off,
  the nine unused LLVM tools off), raw sha256 7050f451a3b634a85cecea22d2e37de7b45d998d1805b65886206d9a20089791,
  85,981,730 B. RECEIPT-x86_64.txt is its receipt. resource.tar.zst serves every module (same headers).
- `llvm-aarch64.wasm.zst` — zstd -19 of the slim arm64-host module (AArch64;WebAssembly, same recipe), raw sha256
  3d268142eb913b937a0cd378106ff62991433ac70f8dc7051f1352ebf7377b7f, 87,087,847 B. RECEIPT-aarch64.txt is its receipt.
- `llvm-x86_64.wasm.gz`, `llvm-aarch64.wasm.gz`, `resource.tar.gz` — gzip -9 -n of the same files, for a machine with no
  zstd (a stock Mac): bin/vs's first run and the cc-wasm launcher fall back to them.
