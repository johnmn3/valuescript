# r8-artifacts/llvm-wasm — clang+lld as one wasm32-wasip1 multicall module (R8)

- `llvm.wasm.zst` — zstd -19 of llvm.wasm (X86;AArch64;WebAssembly, MinSizeRel, --strip-all, LTO off), built by
  toolchain/cc-wasm/build-llvm-wasm.cmake on release/r8-clang-wasm; raw sha256
  fafec52e88e2ba663b389966b9d3d11605abbb7e62783d67ea25c284d12e6db0, 103,521,931 B. RECEIPT.txt is the build's receipt.
- `resource.tar.zst` — the clang resource headers (resource/include) from the same build.

    zstd -d llvm.wasm.zst -o llvm.wasm && sha256sum llvm.wasm
    zstd -dc resource.tar.zst | tar -x
