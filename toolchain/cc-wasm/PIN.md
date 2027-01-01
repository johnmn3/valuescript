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

## Built modules — the pinned artifacts (pin.h picks one by the launcher's CPU)

Slim builds (2026-12-01, box, JOBS=3, LTO off, MinSizeRel, -Wl,--strip-all, the nine unused LLVM tools OFF; clang + lld
only), incremental from the three-backend tree, one at a time under /workspace/bigjob.lock:

| Host CPU | File | Bytes | sha256 | Wall | Peak RSS |
|---|---|---|---|---|---|
| x86_64 | `llvm-x86_64.wasm` (X86;WebAssembly) | 85,981,730 | `7050f451a3b634a85cecea22d2e37de7b45d998d1805b65886206d9a20089791` | 9:55.6 | 1,173,096 KB |
| x86_64 | `llvm-x86_64.wasm.zst` (zstd -19) | 17,452,792 | `15403f99903ff71e6732e047649f283921377f418ebf309cd6fd7c2845e9081d` | | |
| arm64 | `llvm-aarch64.wasm` (AArch64;WebAssembly) | 87,087,847 | `3d268142eb913b937a0cd378106ff62991433ac70f8dc7051f1352ebf7377b7f` | 1:03:41 | 1,177,656 KB |
| arm64 | `llvm-aarch64.wasm.zst` (zstd -19) | 17,178,670 | `07fa084f687be10adc6cd3bbd0b5643452e2f3a211bd02132b4a39a5753e6eaa` | | |
| any | `resource.tar.zst` (clang resource headers, resource/include; identical for all three builds) | 745,203 | `f4951350d994a3b49cc250a9a391cb17ae14945d2be5e4aabe89207b7482fc9a` | | |
| x86_64 | `llvm-x86_64.wasm.gz` (gzip -9 -n; for hosts with no zstd) | 25,164,044 | `2b7e8c83f04b7f5fa7a0598dac5843f636e87403ad9c6d1b54f95fb5af1009cf` | | |
| arm64 | `llvm-aarch64.wasm.gz` (gzip -9 -n; a stock Mac has no zstd) | 24,896,454 | `c870958388068c49d5f80b92e1c46a608a054a40b0bcece39c62bad75078dbe9` | | |
| any | `resource.tar.gz` (gzip -9 -n of the same tar) | 1,066,904 | `bd4264642c7ed6da60bbfe04614b0717d8d7eeb86e054678e2df6a2f603d9473` | | |

Wall and peak RSS are /usr/bin/time -v of the whole cmake -P run (peak RSS: the largest single process). gzip -9 (not
shipped): x86_64 25,164,061 B `e37b2155…`; aarch64 24,896,472 B `8ecfb0a2…`. The AArch64 build changed the target set
of an X86 tree, so it rebuilt 2,557 steps (the x86 build: 316).

Speed-optimized x86_64 module (2026-12-01, box, JOBS=5, LTO off, Release/-O2, -Wl,--strip-all, the nine unused
LLVM tools OFF; clang + lld only). The raw module is 106,356,436 B, over GitHub's 100 MiB file limit, so only the
.zst and .gz are on r8-artifacts/llvm-wasm (artifact commit f2af127bde8ae74ad384fcd6d459256c3c7488a2); the launcher
fetches one of those, decompresses, and checks the raw sha256. resource.tar.zst / .gz are unchanged (same headers).

| Host CPU | File | Bytes | sha256 | Wall | Peak RSS |
|---|---|---|---|---|---|
| x86_64 | `llvm-x86_64-o2.wasm` (not stored; X86;WebAssembly, Release/-O2) | 106,356,436 | `85825d8d2e61ee0a2bee882e9ae2a3f3a763e7323b267095d23130c100fb4aee` | 53:00 | 1,095,784 KB |
| x86_64 | `llvm-x86_64-o2.wasm.zst` (zstd -19) | 20,318,403 | `08cbbf6d381e9298c5bbc12abffcf8d3655e4a9ea12fca0789a1e45bea15c09c` | | |
| x86_64 | `llvm-x86_64-o2.wasm.gz` (gzip -9) | 29,992,348 | `7c725bb90d940208a8a7650ffe66d46d8c6e98041620f94f5b0dd29547079f5e` | | |

A fresh-clone first `-e` with this module was 445 s (slim -Os: 588 s): front 49 s vs 90 s, kernel 110 s vs 153 s,
e.threads 101 s vs 122 s.

Speed-optimized aarch64 module (2026-12-01, box, JOBS=5, LTO off, Release/-O2, -Wl,--strip-all, the nine unused
LLVM tools OFF; clang + lld only; cold tree under /tmp/r8-llvm). The raw module is 107,402,140 B, over GitHub's
100 MiB file limit, so only the .zst and .gz are on r8-artifacts/llvm-wasm (artifact commit
270cf572da9e20bf8ac7fb6ee84bfdc1ea5556af); the launcher fetches one of those, decompresses, and checks the raw
sha256. resource.tar.zst / .gz are unchanged.

| Host CPU | File | Bytes | sha256 | Wall | Peak RSS |
|---|---|---|---|---|---|
| arm64 | `llvm-aarch64-o2.wasm` (not stored; AArch64;WebAssembly, Release/-O2) | 107,402,140 | `2a371f5c298ff75595a36290c43a8bd72142666a35d851a30c9c55511e1d8f8e` | 42:31 | 1,093,632 KB |
| arm64 | `llvm-aarch64-o2.wasm.zst` (zstd -19) | 20,021,235 | `e304e86d0e3465e43d35a40becb59ade758c08be61c0708776988f263f1e37e6` | | |
| arm64 | `llvm-aarch64-o2.wasm.gz` (gzip -9) | 29,689,801 | `f1ed1701bde34c4f9c1bd73b69bb0778ee877d6a469e3914e47c58c1ebd7b174` | | |

Fallback for any other CPU, and the module main pinned before the slim builds (52ce5b40be, artifact commit 476d4a0444):
`llvm.wasm` X86;AArch64;WebAssembly, 103,521,931 B `fafec52e88e2ba663b389966b9d3d11605abbb7e62783d67ea25c284d12e6db0`;
`llvm.wasm.zst` 19,813,545 B `46196935c4526e44d4b27b2bfce259703fd6858fa80bb91d016e5dd988133e63`.

The cc-wasm launcher fetches its CPU's module and resource.tar.zst on first run into $XDG_CACHE_HOME/vs/cc-wasm
(pin.h carries the same commit and digests; keep them in step); the driver (cc-wasm.vs) prefers llvm-<arch>.wasm there,
else llvm.wasm. Fetch by digest: branch `r8-artifacts/llvm-wasm` @ 270cf572da9e20bf8ac7fb6ee84bfdc1ea5556af of johnmn3/valuescript (private: GitHub's
contents API with a token, or `gh api`); check the zst's sha256, then the decompressed module's. An earlier
three-backend build (lost with a box reset, never pushed) was e72f0082…65a4d7, 103,507,125 B: not byte-identical to
fafec52e (+14,806 B; same source, recipe and targets; build dir /var/r8 vs /workspace/r8 — cause not investigated).

## The kit: the compiler as an install fetches it (2026-12-25)

A module runs only once it is compiled for the machine, and that compile is the same on every one: 39 s of a fresh install's
first new function, on 4 cores. So it is done once, here, and an install fetches the result: one archive per host, by digest
(pin.h `CC_WASM_KIT_*`), to `<cache>/vs/cc-wasm/<kit>-<first 16 digits of the zst's sha256>/`. cc-wasm-boot.c, THE KIT, has
what a machine does with it, and with one it cannot run.

| In it | What |
|---|---|
| `clang.cwasm` | the host's module above, compiled by wasmtime 45.0.1 for the CPU's baseline: `--target x86_64-unknown-linux-gnu` / `aarch64-apple-darwin`, no address map, no unwind tables, threads and concurrency off |
| `wasmtime` | that release's `wasmtime-min` for the host, unchanged: it runs a precompiled module of its own version and compiles nothing |
| `resource/`, `bin/` | clang's headers (resource.tar above); the linkers' names, empty files `clang -###` looks for |
| `licenses/` | the notices (toolchain/cc-wasm/licenses) |

The two hosts' archives (made 2026-12-26 on a Linux x86_64 machine; the Mac's was not run here). A host with zstd fetches the
zst, one without the xz (a stock Mac's tar reads it):

| Archive | Bytes | Unpacked | sha256 |
|---|---|---|---|
| `clang-kit-linux-x86_64.tar.zst` | 54,984,038 | 246 MB | `f4ede08f5791c8cbe38a941821a415f9e47d555424dd4c50f08e7420dbd0d49a` |
| `clang-kit-linux-x86_64.tar.xz` | 48,780,040 | 246 MB | `6a7d1283f943f02f4f8129389d1d74638835cc02c090ce37f1423a8f45744753` |
| `clang-kit-darwin-aarch64.tar.zst` | 51,794,178 | 238 MB | `cd413c705e641d8df6d0ecc711f1c8b82a65be4f65c60d8d8a363530a46bc8ee` |
| `clang-kit-darwin-aarch64.tar.xz` | 42,601,068 | 238 MB | `c76f8669e781b2ddedcf0d6d0051686eecb2aa0ef80aa756ae3735d9dd55336c` |

Making one (any machine makes both; wasmtime 45.0.1, zstd and xz on PATH), from the repository's root:

    bin/vs compile toolchain/cc-wasm/kit.vs -o kit.wasm
    kit() { src/engine/aot/out/vs-aot --host --inherit-env --dir "$PWD::/" kit.wasm "$@"; }
    kit linux-x86_64 llvm-x86_64-o2.wasm resource wasmtime-v45.0.1-x86_64-linux/wasmtime-min out
    kit darwin-aarch64 llvm-aarch64-o2.wasm resource wasmtime-v45.0.1-aarch64-macos/wasmtime-min out

(`vs run` serves a program no processes, and this one starts wasmtime, tar, zstd and xz.)

It prints pin.h's lines. The runners are out of the release's archives, https://github.com/bytecodealliance/wasmtime/releases/tag/v45.0.1:
`wasmtime-v45.0.1-x86_64-linux.tar.xz` sha256 `98c697660f052bffe5e56a8f60d1bfc6b113e25c47b58722e65dee6987e68f37`, `wasmtime-v45.0.1-aarch64-macos.tar.xz` sha256 `77eca420f70b5de25e8542bddc5b9328fd35f5f0e868939e1543ea1848f28b4a`.

Publishing: the four archives go to the branch `r8-artifacts/llvm-wasm`, beside the modules; that commit's id goes into pin.h
`CC_WASM_KIT_COMMIT`. This comes before the engine packs are built: pin.h is inside their source key, and cc-wasm-boot in a
pack is compiled with it. `check-pin.sh` fetches the four files from that commit (once per clone) and refuses a push when
one is missing or has another digest, or when the kit is of another module than the one pinned.
The kit is keyed by its own digest and not by the release's: an upgrade with the same clang fetches nothing.

A release without published kits says so: `CC_WASM_KIT_COMMIT "none"`, never an empty field. Then every machine fetches the
module and compiles it once, with the wasmtime on its PATH: `vs upgrade` does it as a step of its own, and on a fresh clone the
first new function does, with one line on stderr before it starts (a 20 MB download and 39 s of compiling, on 4 cores with
nothing else running). A machine with no wasmtime cannot, and its new functions run interpreted; a kit brings its own.

A new clang, or a new wasmtime (toolchain/pins.tsv), is a new kit.

## License

LLVM, clang, lld: Apache-2.0 WITH LLVM-exception (llvm-project LICENSE.TXT). YoWASP recipe: ISC.
wasi-sdk / wasi-libc: Apache-2.0 WITH LLVM-exception (wasi-libc also MIT/CC0 parts). The produced module is redistributable
in the VS install under Apache-2.0 WITH LLVM-exception; the notices ship in every kit (licenses/).

## Interim (until the job lands)

`@yowasp/clang`'s llvm.core.wasm (pinned above) drives toolchain/cc-wasm.vs development and the wasm32 smoke path;
it is NOT used for any gate artifact (it cannot produce x86_64/aarch64 code).
