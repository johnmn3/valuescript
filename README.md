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
- `llvm-x86_64-o2.wasm.zst` — zstd -19 of the speed-optimized x86_64-host module (X86;WebAssembly,
  Release/-O2, --strip-all, LTO off, the nine unused LLVM tools off), raw sha256
  85825d8d2e61ee0a2bee882e9ae2a3f3a763e7323b267095d23130c100fb4aee, 106,356,436 B (over GitHub's 100 MiB
  file limit, so the raw module is not stored here). RECEIPT-x86_64-o2.txt is its receipt. The existing
  resource.tar.zst / resource.tar.gz serve it (same clang resource headers).
- `llvm-x86_64-o2.wasm.gz` — gzip -9 of the same module, for a machine with no zstd.
- `llvm-aarch64-o2.wasm.zst` — zstd -19 of the speed-optimized arm64-host module (AArch64;WebAssembly,
  Release/-O2, --strip-all, LTO off, the nine unused LLVM tools off), raw sha256
  2a371f5c298ff75595a36290c43a8bd72142666a35d851a30c9c55511e1d8f8e, 107,402,140 B (over GitHub's 100 MiB
  file limit, so the raw module is not stored here). RECEIPT-aarch64-o2.txt is its receipt. The existing
  resource.tar.zst / resource.tar.gz serve it.
- `llvm-aarch64-o2.wasm.gz` — gzip -9 of the same module, for a machine with no zstd (a stock Mac).
