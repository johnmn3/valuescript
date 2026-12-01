# vs first-run native engine — status and what remains for R8

Lane: eve-release, branch `claude/vs-first-run-native`. Coordinator plan of 2026-11-30 7:53 PM ET, step 5 (the bootstrap).

## Decision (John, 2026-11-30 8:09 PM ET)

Option (3): the first `vs` on a machine builds its own engine with lane R8's `clang.wasm` / `lld.wasm` (1brc,
`release/r8-clang-wasm`) once R8 is proven. No prebuilt bootstrap binary, no edit to the frozen leg
(`scripts/vs-wasm-leg`). Until then, the parts below that do not depend on R8 are done.

## Done (on the branch)

| piece | where |
|---|---|
| The engine as Bazel cc targets, one `cc_binary` per `aot/build.c` output plus `term/hosts/c` vs-embed | `bazel/rules_vs/engine/BUILD.bazel` |
| Platforms linux_x86_64, darwin_arm64, windows_x86_64 | `bazel/rules_vs/engine/platforms/BUILD.bazel` |
| One hermetic toolchain for all three: zig cc (hermetic_cc_toolchain 4.3.0), sqlite3 from source, wasmtime c-api pinned per platform | `bazel/rules_vs/MODULE.bazel` (the reason is written there) |
| No checkout path compiled in; each tool finds `<aot>` beside itself | `aot/vs.c` self_locate, `aot/vs-aot.c` aot_dir, `aot/vs-embed-native.c` toolchain_init |
| THE TOOLCHAIN SEAM: the engine's compiler as words in `VS_ENGINE_CC` (zig cc today, R8's clang.wasm runner later) | `aot/build.c` cc_prefix |
| Staleness: `<aot>/out/engine.sources` written by build.c; vs.c checks it every launch; stale → one message, the fix, exit 78 | `aot/engine-sources.h`, `aot/build.c`, `aot/vs.c`, `aot/test/engine-stale.c` |
| No silent fallback: with no engine, `bin/vs` prints one stderr line naming the fix (once per process tree; `VS_ENGINE=wasmtime` chooses the leg quietly) | `bin/vs` |
| Static checks | `test/vs/rules_vs_engine_static_test.vs` |

## What remains for R8's one native step

On a fresh clone with no `aot/out` and no user cc, only `bin/vs` (bash, one exec line, no new logic) and the frozen
leg (wasmtime; its WASI programs cannot spawn or fetch — the proc family is the native bridge's only) can run. So R8's
bootstrap still needs, and nothing on this branch yet provides:

1. **Fetch.** `clang.wasm`, `lld.wasm` and their sysroot (libc headers/libs per target; the macOS SDK from the Mac
   itself at run time, per the 7:53 PM plan) must reach the machine — committed under content addresses, or fetched by
   digest by something that can fetch. A WASI program under the stock wasmtime CLI cannot fetch.
2. **Run.** Something must run the compile: `wasmtime run clang.wasm …` per source, then `lld.wasm`. Today the only
   process that can start them is `bin/vs` (one exec line) or the leg (frozen).
3. **chmod.** lld.wasm writes the executables through WASI, which has no way to set the execute bit, so
   `aot/out/vs`, `vs-aot`, `vs-load`, … land non-executable. One native step must mark them executable (or the exec line
   must run them through the loader). This is the "one native step" to settle with R8.
4. **Seam.** The compile itself plugs in at `VS_ENGINE_CC` (build.c cc_prefix): a runner whose words are
   `wasmtime run --dir … clang.wasm --` with the target triple. The link step of build.c is one `cc` call per tool, so
   clang.wasm must also drive lld.wasm (or build.c gains a separate link seam).
5. **The manifest.** The bootstrap writes `engine.sources` last (`engine_manifest_write`), as build.c does, so vs.c's
   staleness check covers an R8-built engine unchanged. The toolchain identity is not yet in the manifest: swapping
   zig for clang.wasm does not by itself mark an engine stale.

## The JDK question

The native engine needs a JDK on the first run, independent of R8:

- `aot/build.c` compiles the module compiler (`emit-c/spike/modc/*.java`) with `javac` and generates
  `vs-interp-adapters.h` with `java spike.modc.Adapters emit`. In Bazel these are a `java_library` and a genrule, so a
  Bazel-built engine is fine; a first-run build on a user machine is not.
- `vs-aot` builds the front's native object at run time: Endive's `ModC` under `java` emits C, then cc compiles it.
  With no JDK, the front cannot go native unless its object (or its universal C) comes from a content store:
  `VS_AOT_STORE` / `<aot>/prebuilt` (vs-aot.c fetch_one_store) already read one.
- Ways through: ship the front's universal C per release in a content store, so the first run only compiles C (R8's
  clang.wasm); generate `vs-interp-adapters.h` at release time and commit it; or cohost's Track B (Endive's per-method
  compiler in a plain wasm host) removes java from the path. John's call.

## Gate (open)

Fresh clone, no `aot/out`, no user cc: `vs -e "(+ 1 2 3)"` twice → 6, the second ≤ 50 ms. Linux receipts by venue job
(ER-NE-1 covers the Bazel targets and the staleness check on the aot/build.c path); macOS by John; Windows after
teavm-driver's port.
