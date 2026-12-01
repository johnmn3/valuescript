# Per-host prebuilt native engine

Digest-pinned artifacts on branch `r8-artifacts/engine-native` of `johnmn3/valuescript` (the same shape as
`r8-artifacts/llvm-wasm` and `toolchain/cc-wasm/pin.h`): a commit id, then each file's sha256. Not a tag or a
GitHub Release.

Each tarball holds, for one `HOST` (`linux-x86_64`, `linux-aarch64`, `darwin-aarch64`, `darwin-x86_64`,
`windows-x86_64`):

- `out/vs`, `out/vs-aot`, `out/vs-load` (and `out/vs-term`, `out/engine.sources`)
- `prebuilt/<key>/<HOST>/module.so` for the front, the kernel (`valuescript.wasm`), `core+lib`, `core+rx`,
  `core+rx+lib`, `eval-any`, `eval-snap` and `attach-sourcemap` (and their `.threads` modules when the compile emits them)
- `prebuilt/eval-any/eval-any.wasm` (and `.names`, and `eval-snap.wasm` when it compiled)
- `prebuilt/tools/attach-sourcemap*.wasm` (and the keyed `vs-tools` copies `fetch.sh` seeds into `$XDG_CACHE_HOME/vs-tools`)

`bin/vs` on a clone with no `out/vs` fetches the host's tarball, checks the compressed digest, decompresses, checks
the raw tar digest, and unpacks into `spike/chicory-selfhost/aot/`. The first `-e` runs the packed `eval-any` module
(no compile of the form, no `attach-sourcemap`, no clang.wasm). `vs-aot` finds the objects at
`<aot>/prebuilt/<key>/<HOST>/module.so` (host-only; no cc recipe).
A stale engine (`out/vs` exits 78 because a pull changed engine sources) is also replaced by fetching the pin — never
a clang.wasm self-build. A host with no pin, a digest mismatch, or a pin that is itself stale for this tree fails
immediately (exit 69) with a message; it does not compile. `VS_PREBUILT=0` is the explicit developer self-build
(`vs_boot`, clang.wasm). `VS_ENGINE=wasmtime` still uses the interpreter leg.

The first `darwin-aarch64` pin (artifact `e85802e2476`, macos-15, source 8de384858b5) ships the engine and the AOT
objects for the front, kernel, `core+lib` and `core+rx`. `eval-any`, `eval-snap` and `attach-sourcemap` did not compile
on that runner (`proc: "cwd" is not supported on this host`); a first `-e` on a Mac still uses the packed engine and
will not spend an hour rebuilding it, but it may still compile those tools / the form until a later pin includes them.

Built by `.github/workflows/engine-prebuilt.yml` (`workflow_dispatch`, or a push that changes the engine or the
pinned front/kernel wasm). `darwin-aarch64` is built on `macos-15` (Apple silicon). The `macos-14` image was retired on 2026-11-02, so a
macos-14 runner is no longer available; the architecture and first-run artifact are the same. `darwin-x86_64` is built on `macos-15-intel`. `linux-aarch64` is built on
`ubuntu-24.04-arm`. Windows is taken as far as the port goes; gaps are in the receipt and in the workflow summary.

The pins in `pin.h` are filled after a publish commit lands on `r8-artifacts/engine-native`. A pin-only commit does
not change `engine.sources`, so a binary built at the previous source commit stays current.
