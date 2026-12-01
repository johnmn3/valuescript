# Per-host prebuilt native engine

Digest-pinned artifacts on branch `r8-artifacts/engine-native` of `johnmn3/valuescript` (the same shape as
`r8-artifacts/llvm-wasm` and `toolchain/cc-wasm/pin.h`): a commit id, then each file's sha256. Not a tag or a
GitHub Release.

Each tarball holds, for one `HOST` (`linux-x86_64`, `linux-aarch64`, `darwin-aarch64`, `darwin-x86_64`,
`windows-x86_64`):

- `out/vs`, `out/vs-aot`, `out/vs-load` (and `out/vs-term`, `out/engine.sources`)
- `prebuilt/<key>/<HOST>/module.so` for the front, the kernel (`valuescript.wasm`) and `core+lib`

`bin/vs` on a clone with no `out/vs` fetches the host's tarball, checks the compressed digest, decompresses, checks
the raw tar digest, and unpacks into `spike/chicory-selfhost/aot/`. The first `-e` then runs the prebuilt engine
with no compile. `vs-aot` finds the objects at `<aot>/prebuilt/<key>/<HOST>/module.so` (host-only; no cc recipe).
A host with no pin, a digest mismatch, `VS_PREBUILT=0`, or `VS_ENGINE=wasmtime` falls back to the clang.wasm first-run
build (`vs_boot`).

Built by `.github/workflows/engine-prebuilt.yml` (`workflow_dispatch`, or a push that changes the engine or the
pinned front/kernel wasm). `darwin-aarch64` is built on `macos-14` when that runner image is still available, else
`macos-15` (both Apple silicon). `darwin-x86_64` is built on `macos-15-intel`. `linux-aarch64` is built on
`ubuntu-24.04-arm`. Windows is taken as far as the port goes; gaps are in the receipt and in the workflow summary.

The pins in `pin.h` are filled after a publish commit lands on `r8-artifacts/engine-native`. A pin-only commit does
not change `engine.sources`, so a binary built at the previous source commit stays current.
