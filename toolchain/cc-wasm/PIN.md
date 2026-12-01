# R8 — clang and lld as wasm32-wasi modules: obtain-or-build decision (2026-11-30 7:58 PM ET)

## Decision: BUILD from LLVM source (YoWASP recipe, our target set), wasi-sdk sha256-pinned

Public builds checked (2026-11-30, 7:50–7:57 PM ET, box):

| Candidate | What it is | Verdict |
|---|---|---|
| PyPI `yowasp-clang` | does not exist (PyPI 404; YoWASP's PyPI ships yosys/nextpnr only) | n/a |
| npm `@yowasp/clang` 22.0.0-git20695-13 (tgz sha256 `1fb5582be2ef27b0d2452ea5972b59bbc64b6cbbf99c33c4ac3510c60f3f56d6`, 26,954,747 B) | `gen/llvm.core.wasm` 74,467,624 B: plain wasm32-wasip1 core module (29 `wasi_snapshot_preview1` imports only), multicall clang/clang++/lld/ld.lld/ld64.lld/lld-link/wasm-ld; runs under wasmtime 45.0.1 (`--argv0 clang ... --version` → clang 22.1.6, YoWASP/llvm-project a8982d303c) | REJECTED as-is: `-print-targets` = wasm32, wasm64 only (built `LLVM_TARGETS_TO_BUILD=WebAssembly`). Cannot emit x86_64 / aarch64. |
| wasmer `clang` (webassembly.sh) | old LLVM, wasm target only, unpinned registry | rejected |
| binji wasm-clang | LLVM 8 era, wasm target only, unmaintained | rejected |
| wasi-sdk releases | ship native-hosted clang (x86_64-linux etc.), not a wasm-hosted clang | used as the BUILD toolchain only |

No reputable public wasm-hosted clang+lld carries the X86 and AArch64 backends, so we build.

## Build recipe (heavy job — JOB-QUEUE.md, venue bilbo/frodo)

- Source: YoWASP/clang `build.sh` @ codeberg.org/YoWASP/clang 36ccffbca647c590fe607a5221cfd8a9b0127aa4 (ISC; the recipe)
  with llvm-src submodule codeberg.org/YoWASP/llvm-project @ a8982d303c49a9e9f0ec66fd2ab6de2180f58ccc (LLVM 22.1.6 + WASI patches).
- ONE change from upstream recipe: `-DLLVM_TARGETS_TO_BUILD="X86;AArch64;WebAssembly"` (upstream: WebAssembly), so the module
  emits x86_64-linux-gnu, x86_64-pc-windows-gnu (COFF), aarch64-apple-darwin (Mach-O) and wasm32.
- Host compiler: wasi-sdk 32 (the version that recipe requires: `wasi-sdk-p1.cmake`, `-mcpu=lime1`), pinned
  `wasi-sdk-32.0-x86_64-linux.tar.gz` sha256 `55fc523ebfbc98f69d1034fcfcb83d1ff5610cd9ab7eceef6cd097a30ba4ef93` (143,157,058 B),
  https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-32/wasi-sdk-32.0-x86_64-linux.tar.gz.
  (The repo's other wasi-sdk pin, 24 / clang 18.1.2 in bazel/rules_vs/MODULE.bazel, is too old for LLVM 22's wasm build; it stays for jank.)
- wasi-sdk 32 per build host — build-llvm-wasm.cmake picks the tarball by CMAKE_HOST_SYSTEM_NAME + CMAKE_HOST_SYSTEM_PROCESSOR
  (in `cmake -P` the processor is unset; it falls back to cmake_host_system_information OS_PLATFORM) and fails on any other host.
  sha256 = the digest GitHub publishes for the release asset (WebAssembly/wasi-sdk, tag wasi-sdk-32; read 2026-12-01 02:12 ET):

  | Host (NAME / PROCESSOR) | Tarball | Bytes | sha256 |
  |---|---|---|---|
  | x86_64-linux (Linux / x86_64) | `wasi-sdk-32.0-x86_64-linux.tar.gz` | 143,157,058 | `55fc523ebfbc98f69d1034fcfcb83d1ff5610cd9ab7eceef6cd097a30ba4ef93` |
  | arm64-macos (Darwin / arm64) | `wasi-sdk-32.0-arm64-macos.tar.gz` | 131,307,682 | `383be7fe00ae04691e1859164fd99970a528c55d624b886ed59f7933898b933d` |

  URL: https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-32/<tarball>.
- Output: one multicall module `llvm.wasm` (clang, clang++, ld.lld, lld-link, ld64.lld, wasm-ld) + clang resource headers.
  Size, sha256 and build receipt are recorded here when the job lands.

## Built module (2026-12-01 04:25 ET, box, JOBS=3, LTO off) — the pinned artifact

| File | Bytes | sha256 |
|---|---|---|
| `llvm.wasm` (X86;AArch64;WebAssembly, MinSizeRel, -Wl,--strip-all) | 103,521,931 | `fafec52e88e2ba663b389966b9d3d11605abbb7e62783d67ea25c284d12e6db0` |
| `llvm.wasm.zst` (zstd -19) | 19,813,545 | `46196935c4526e44d4b27b2bfce259703fd6858fa80bb91d016e5dd988133e63` |
| `llvm.wasm.gz` (gzip -9, not shipped) | 28,939,751 | `481c82c86257190dc4d746dc846cac1b5638cc5c8b12b15f59fa92a27caa33d2` |
| `resource.tar.zst` (clang resource headers, resource/include) | 745,203 | `f4951350d994a3b49cc250a9a391cb17ae14945d2be5e4aabe89207b7482fc9a` |

The cc-wasm launcher fetches these on first run (pin.h carries the same commit and digests; keep them in step).
Fetch by digest: branch `r8-artifacts/llvm-wasm` @ 476d4a04442602f230f3bd964b5e1af906d52944 of johnmn3/valuescript,
`https://raw.githubusercontent.com/johnmn3/valuescript/476d4a04442602f230f3bd964b5e1af906d52944/llvm.wasm.zst`
(and `/resource.tar.zst`); check the zst's sha256, then the decompressed module's. Previous build (lost with the box
reset, never pushed): e72f0082…65a4d7, 103,507,125 B — the rebuild is not byte-identical (+14,806 B; same source,
recipe and targets; its build dir was /var/r8, this one /workspace/r8 — cause not investigated).

## License

LLVM, clang, lld: Apache-2.0 WITH LLVM-exception (llvm-project LICENSE.TXT). YoWASP recipe: ISC.
wasi-sdk / wasi-libc: Apache-2.0 WITH LLVM-exception (wasi-libc also MIT/CC0 parts). The produced module is redistributable
in the VS install under Apache-2.0 WITH LLVM-exception; ship LICENSE.TXT beside it.

## Interim (until the job lands)

`@yowasp/clang`'s llvm.core.wasm (pinned above) drives toolchain/cc-wasm.vs development and the wasm32 smoke path;
it is NOT used for any gate artifact (it cannot produce x86_64/aarch64 code).
