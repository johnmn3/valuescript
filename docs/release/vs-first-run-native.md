# vs first-run native engine — status and what remains for R8

Lane: eve-release, branch `claude/vs-first-run-native`. Coordinator plan of 2026-11-30 7:53 PM ET, step 5 (the bootstrap).

## Decision (John, 2026-11-30 8:09 PM ET)

Option (3): the first `vs` on a machine builds its own engine with lane R8's `clang.wasm` / `lld.wasm` (1brc,
`release/r8-clang-wasm`) once R8 is proven. No prebuilt bootstrap binary, no edit to the frozen leg
(`scripts/vs-wasm-leg`). Until then, the parts below that do not depend on R8 are done.

## Toolchain (John, 2026-11-30 9:51 PM ET): LLVM, clang + lld

"A more universal C … whatever most effectively exploits the latest instruction sets on all the latest processors and
GPUs." The engine's C toolchain is LLVM — clang + lld — the same compiler R8 ships as `clang.wasm` / `lld.wasm`, so the
venue build, `vs-up` and R8's bootstrap are one compiler lane. All pins are sha256 digests:

| target | toolchain | pin |
|---|---|---|
| linux_x86_64 | toolchains_llvm 1.13.0 (BCR), LLVM 23.1.5 official release | `LLVM-23.1.5-Linux-X64.tar.xz` f72edb0b… |
| darwin_arm64 | toolchains_llvm 1.13.0, LLVM 23.1.5; the macOS SDK from the Mac (not redistributable) | `LLVM-23.1.5-macOS-ARM64.tar.xz` aba592b4… |
| windows_x86_64 | llvm-mingw 20261117 (clang + lld + mingw-w64 UCRT), target x86_64-w64-mingw32, no MSVC | `llvm-mingw-20261117-ucrt-ubuntu-22.04-x86_64.tar.xz` e7a15a49… (exec linux_x86_64) |

Why toolchains_llvm: it is the established Bazel rule for a pinned LLVM toolchain (bazel-contrib, in BCR): it downloads
the official LLVM release for the exec host, verifies it against its own digest table, and registers clang + lld as the
cc toolchain. It does not target Windows, so Windows is llvm-mingw — also clang + lld — behind a small `cc_toolchain`
(`bazel/rules_vs/engine/llvm_mingw/config.bzl`, the repo in `engine/extensions.bzl`). Not yet hermetic: Linux compiles
against the exec host's libc headers until a sysroot is pinned (toolchains_llvm's `sysroot`), and darwin needs the Mac's
SDK. Neither is resolved on a venue yet (JOB ER-NE-1/2 amendments).

`vs-up` (`//engine:vs-up`, build.c with `-DVS_UP`) fetches the same pins for its own host — LLVM 23.1.5 on Linux x64 and
macOS ARM64, llvm-mingw's Windows-hosted `llvm-mingw-20261117-ucrt-x86_64.zip` (4d002e33…) on Windows — by sha256 into
`/vs/toolchains`, and builds with `VS_ENGINE_CC="<llvm>/bin/clang -fuse-ld=lld"`, unless
`VS_ENGINE_CC` is already set.

## Done (on the branch)

| piece | where |
|---|---|
| The engine as Bazel cc targets, one `cc_binary` per `aot/build.c` output plus `term/hosts/c` vs-embed | `bazel/rules_vs/engine/BUILD.bazel` |
| Platforms linux_x86_64, darwin_arm64, windows_x86_64 | `bazel/rules_vs/engine/platforms/BUILD.bazel` |
| LLVM clang + lld for all three (toolchains_llvm 1.13.0 / LLVM 23.1.5; llvm-mingw 20261117 for Windows), sqlite3 from source, wasmtime c-api pinned per platform | `bazel/rules_vs/MODULE.bazel` (the reason is written there), `bazel/rules_vs/engine/extensions.bzl`, `bazel/rules_vs/engine/llvm_mingw/` |
| `vs-up`: build.c with `-DVS_UP`, fetches pinned LLVM by digest, builds vs-load, vs-aot, vs-term, vs, vs-interp, vs-embed-native, vs-boot and `engine.sources` (needs a JDK, as build.c does); no checkout path in any output (`-ffile-prefix-map`, `-g0`). Its landing waits on R8's llvm.wasm (coordinator 9:57 PM ET) | `bazel/rules_vs/engine/BUILD.bazel` `:vs-up`, `aot/build.c` |
| No checkout path compiled in; each tool finds `<aot>` beside itself | `aot/vs.c` self_locate, `aot/vs-aot.c` aot_dir, `aot/vs-embed-native.c` toolchain_init |
| THE TOOLCHAIN SEAM: the engine's compiler as words in `VS_ENGINE_CC` (pinned LLVM clang today, R8's clang.wasm runner later) | `aot/build.c` cc_prefix |
| Staleness: `<aot>/out/engine.sources` written by build.c; vs.c checks it every launch; stale → one message, the fix, exit 78 | `aot/engine-sources.h`, `aot/build.c`, `aot/vs.c`, `aot/test/engine-stale.c` |
| No-engine notice in `bin/vs`: DROPPED (coordinator 11:45 PM ET: it printed on every fresh-clone call and told the user to run cc; John: users never call cc). The engine check stays strict: no or a mismatched `engine.sources` is STALE, exit 78; the Windows gate writes its manifest at the producer (win32/engine-manifest.c, e239ff41a5) | `aot/vs.c` |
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
   the host clang for clang.wasm does not by itself mark an engine stale.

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

## Reaching the newest instruction sets and GPUs (design; mostly unimplemented)

What is true today: every engine binary and every module vs-aot / vs-embed-native compile at run time is built with
`-O2` and **no** `-march` / `-mcpu` — the compiler's baseline (x86-64 v1 on Linux and Windows x64, armv8-a on Linux
arm64, the Apple default on macOS). Nothing below is implemented unless it says so. LLVM is the reason it is reachable:
one compiler, every CPU target and the GPU backends.

1. **ISA tiers (-march / -mcpu).** Shipped binaries must run on every machine of a platform, so the release ships a
   baseline plus tiers and picks at launch:
   - x86_64: `x86-64-v2` (proposed floor), `x86-64-v3` (AVX2, FMA, BMI2 — Haswell / Zen 1 and later), `x86-64-v4`
     (AVX-512F/BW/DQ/VL — Skylake-SP, Zen 4 and later);
   - arm64: `armv8.2-a` baseline for Linux arm64, `-mcpu=apple-m1` on darwin_arm64 (every Apple-silicon Mac), with
     `apple-m4` / `armv9.x-a` (SVE2, SME where present) as an opt-in tier.
   As Bazel this is a build setting that adds `-march`/`-mcpu` to COPTS, one engine build per tier; `vs` (or its
   loader) reads the CPU (cpuid / `sysctl hw.optional.*` / `getauxval(AT_HWCAP)`) and execs the best tier present. Not
   built: no tier setting, no per-tier artifacts, no launcher choice.
2. **The JIT-like path: compile for this machine.** vs-aot and vs-embed-native already compile C on the user's machine
   at run time (front.wasm, hot functions). There the best ISA is free: `-march=native` / `-mcpu=native`, with the
   CPU identity (and compiler version) added to the object's cache key so a cache moved to another machine is not
   reused. This is the HotSpot-shaped win and the cheapest step. Not built: COMP_FLAGS (vs-aot.c) and vs-embed-native's
   compile carry no `-march`, and the cache key has no CPU identity.
3. **Function multiversioning / runtime dispatch inside one binary.** For hot kernels in the engine itself (hashing,
   memory copy, the interpreter's inner loops), clang's `__attribute__((target_clones("default","avx2","avx512f")))`
   (x86; resolved by an ifunc on ELF — support on Mach-O and COFF is per LLVM version and unverified here) or
   `target_version` / `target_clones` on AArch64 (FMV, per the Arm C Language Extensions), or explicit `__builtin_cpu_supports` dispatch. LLVM's auto-vectorizer then
   specializes each clone. Not built: no function in the engine is multiversioned yet; which ones pay is a measurement
   question.
4. **GPUs: LLVM's NVPTX and AMDGPU backends.** The same clang compiles C to `nvptx64-nvidia-cuda` (PTX, loaded through the
   CUDA driver API) and `amdgcn-amd-amdhsa` (code objects, loaded through HSA / ROCm), and LLVM's offload work
   (`libc` for GPUs, OpenMP offload) gives a C runtime there. The path for vs: a kernel form whose C the module compiler
   emits, compiled by the pinned clang for the GPU triple, loaded by a small driver-API shim in the engine. Not built:
   no kernel form, no GPU triple in the toolchain pins (the LLVM 23.1.5 release includes both backends; the CUDA / ROCm
   driver libraries are the user's), no loader. Apple GPUs are Metal-only and not reachable through LLVM's backends.

None of this is claimed by the receipts on this branch; the gate below is about the first-run engine, not ISA reach.

## Decision (John, 2026-12-01 12:07 AM ET): ship vs.c prebuilt per platform, pinned by digest — design

The ruling: the `vs` launcher (aot/vs.c) ships prebuilt for linux_x86_64, darwin_arm64 and windows_x86_64. Venue Bazel
builds it (`//engine:vs`, `--platforms=//engine/platforms:<p>`) with the pinned LLVM toolchain. It is
path-independent (no checkout path compiled in; build.c and //engine pass `-ffile-prefix-map` and `-g0`) and pinned by
sha256. The prebuilt `vs` then drives the first run through `toolchain/cc-wasm.vs` with R8's clang/lld wasm. Users are
never told to run cc.

What the tree says this design must deal with (re-derived on bfb0021880):

1. **vs alone does not run anything.** vs.c execs `<aot>/out/vs-aot --host …` on the front (vs.c: `AOT = <aotdir>/out/vs-aot`).
   cc-wasm.vs also needs a native host, because it runs clang/lld through `vs.host` proc-run, and
   `toolchain/cc-wasm/cc-wasm.c` execs `vs-aot --host`. vs-aot's host runtime is vs-load's (`-rdynamic` exports).
   So a prebuilt `vs` by itself still needs a native `vs-aot` + `vs-load` before clang.wasm can build anything. The smallest
   set that closes the loop with no user cc is **vs + vs-aot + vs-load per platform**. SETTLED (John was told, 2026-12-01, and did not object):
   commit all three, vs + vs-aot + vs-load, per platform. JOB ER-NE-3 builds them.
2. **Where the prebuilt sits.** vs.c's `self_locate` takes `<aot>` = the executable's directory's parent, and checks
   `<aot>/out/engine.sources`. A prebuilt that bin/vs reaches must therefore land as `<aot>/out/{vs,vs-aot,vs-load}` with
   an `engine.sources` naming the sources it was built from. Otherwise the staleness check (strict: missing or
   mismatched → exit 78) stops it.
3. **Staleness of a prebuilt.** A pull that changes an engine source makes the pinned prebuilt stale. Today's
   message tells the user to run cc. Under this ruling that path must instead be the cc-wasm rebuild: the stale prebuilt
   vs-aot hosts cc-wasm.vs, which rebuilds out/ with clang.wasm. Not built yet.
4. **How the clone gets it, and how it is verified.** Two ways:
   - (a) **Committed.** `spike/chicory-selfhost/aot/prebuilt/<platform>/{vs,vs-aot,vs-load}` (+x in git), with
     `prebuilt/PINS.sha256` (`<sha256>  <platform>/<file>`). A `.vs` check (to be `toolchain/check-prebuilt-pins.vs`,
     run beside check-build-gen-fresh and the records check) recomputes every digest and fails on any mismatch. The
     first run copies `prebuilt/<platform>/*` to `out/` (copy keeps +x) after re-checking the digests. No network, no
     chmod, no fetch. Cost: about 85 KB to 400 KB per platform per rebuild in history.
   - (b) **Fetched.** A release asset per platform, fetched by digest. A fresh clone has nothing that can fetch or set +x
     except bash bin/vs (the leg's WASI cannot do either), so (b) needs new fetch and chmod lines in bin/vs.
   SETTLED (coordinator 12:07 AM ET, under John's 2026-11-25 "no published store": objects stay per box, content-keyed):
   (a), committed, not fetched. It needs at most one bin/vs line (when `out/vs` is absent and `prebuilt/<platform>/vs` exists,
   exec the prebuilt one-shot installer). The digests are checked by a .vs tool, and git delivers the execute bit.
   Not built: no prebuilt binaries exist until the venue job below posts them. No pins file and no check tool have
   been written: there are no digests yet.

R8 gaps that stay open for 1brc (named exactly; status per 1brc, 2026-12-01 12:12 AM ET, via the coordinator):
- **llvm.wasm, with the X86 and AArch64 backends.** Pinned in `toolchain/cc-wasm/PIN.md` and fetched by digest to
  `$XDG_CACHE_HOME/vs/cc-wasm/llvm.wasm`. It is a pinned toolchain artifact, not a store. Its sha256 and size go on
  release/r8-clang-wasm when their Linux gate passes. Pending: PIN.md on the release tip has neither yet.
- **The execute bit.** cc-wasm.vs sets the mode host-side after lld returns. Pending their gate receipt.
- **Linux and Windows sysroots.** Pinned fetches in PIN.md. Pending.
- **Darwin sysroot: SETTLED (John, 2026-12-01 2:57 AM ET: use the Mac's own SDK, not the tarball-built sysroot; his words verbatim are in the eve-release mailbox).** The darwin first
  run compiles against the Mac's own SDK, `xcrun --show-sdk-path`. No Apple file is shipped. R8's
  `toolchain/cc-wasm/darwin-sysroot.cmake`, which assembled a sysroot from another compiler's release tarball, is
  1brc's to replace at its producer (release/r8-clang-wasm).
- **The Mac binary is built only on a Mac (John, 2026-12-01 3:11 AM ET; verbatim in the eve-release mailbox).** No
  Linux cross-build of darwin_arm64: JOB ER-NE-3's darwin builds run on John's Mac only. The third-party compiler is
  dropped entirely, and 1brc removes it from darwin-sysroot.cmake.

## Gate (open)

Fresh clone, no `aot/out`, no user cc: `vs -e "(+ 1 2 3)"` twice → 6, the second ≤ 50 ms. Linux receipts by venue job
(ER-NE-1 covers the Bazel targets and the staleness check on the aot/build.c path); macOS by John; Windows after
teavm-driver's port.
