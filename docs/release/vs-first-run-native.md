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
| The engine as Bazel cc targets, one `cc_binary` per `aot/build.c` output plus `src/term/hosts/c` vs-embed | `bazel/rules_vs/engine/BUILD.bazel` |
| Platforms linux_x86_64, darwin_arm64, windows_x86_64 | `bazel/rules_vs/engine/platforms/BUILD.bazel` |
| LLVM clang + lld for all three (toolchains_llvm 1.13.0 / LLVM 23.1.5; llvm-mingw 20261117 for Windows), sqlite3 from source, wasmtime c-api pinned per platform | `bazel/rules_vs/MODULE.bazel` (the reason is written there), `bazel/rules_vs/engine/extensions.bzl`, `bazel/rules_vs/engine/llvm_mingw/` |
| `vs-up`: build.c with `-DVS_UP`, fetches pinned LLVM by digest, builds vs-load, vs-aot, vs-term, vs, vs-interp, vs-embed-native, vs-boot and `engine.sources` (needs a JDK, as build.c does); no checkout path in any output (`-ffile-prefix-map`, `-g0`). Its landing waits on R8's llvm.wasm (coordinator 9:57 PM ET) | `bazel/rules_vs/engine/BUILD.bazel` `:vs-up`, `aot/build.c` |
| No checkout path compiled in; each tool finds `<aot>` beside itself | `aot/vs.c` self_locate, `aot/vs-aot.c` aot_dir, `aot/vs-embed-native.c` toolchain_init |
| THE TOOLCHAIN SEAM: the engine's compiler as words in `VS_ENGINE_CC` (pinned LLVM clang today, R8's clang.wasm runner later) | `aot/build.c` cc_prefix |
| Staleness: `<aot>/out/engine.sources` written by build.c; vs.c checks it every launch; stale → one message, the fix, exit 78 | `aot/engine-sources.h`, `aot/build.c`, `aot/vs.c`, `aot/test/engine-stale.c` |
| No-engine notice in `bin/vs`: DROPPED (coordinator 11:45 PM ET: it printed on every fresh-clone call and told the user to run cc; John: users never call cc). The engine check stays strict: no or a mismatched `engine.sources` is STALE, exit 78; the Windows gate writes its manifest at the producer (win32/engine-manifest.c, e239ff41a5) | `aot/vs.c` |
| Static checks | `test/vs/rules_vs_engine_static_test.vs` |

## R8 first run: landed on main at 9f0bf3dcccc (2026-12-01)

What landed. These facts are re-derived from the tree at 9f0bf3dcccc; the commits are 5a23128121, f2995cef0f,
4a74e7e322, 2a8604934a and adc66412c2.

- **The first bin/vs builds the native engine with clang.wasm and lld.wasm, with no host C compiler.** The boot lives in
  `bin/vs` itself. With no `out/vs`, bin/vs fetches the pinned module by digest (`toolchain/cc-wasm/pin.h`: zstd, else
  gzip). It then compiles `toolchain/cc-wasm/cc-wasm-boot.c` with the module into `out/.boot/cc` (one compile,
  `clang -###`, lld, chmod), builds aot/build.c with it, and runs the engine's build with `VS_ENGINE_CC` set to that.
  Its log is `out/boot.log`. A failure keeps `out/boot.failed`, which holds the commit it failed at; this call runs on
  the wasmtime leg, and a new commit retries the build. `VS_BOOT=0` or `VS_ENGINE=wasmtime` skip the boot.
- **Module pins.** `toolchain/cc-wasm/PIN.md`:
  - `llvm-x86_64.wasm`: 85,981,730 B, sha256 `7050f451a3b634a85cecea22d2e37de7b45d998d1805b65886206d9a20089791`;
  - `llvm-aarch64.wasm`: 87,087,847 B, sha256 `3d268142eb913b937a0cd378106ff62991433ac70f8dc7051f1352ebf7377b7f`;
  - the zst/gz forms and the resource tarball are pinned there too.
- **Darwin** uses the Mac's own SDK, found at run time (`$SDKROOT`, else `xcrun --show-sdk-path`), and no Apple file is
  shipped. Mach-O builds run only on a Mac (John, 3:11 AM ET). The tarball-built sysroot path is gone from
  `darwin-sysroot.cmake`. Linux compiles with `--sysroot=/`.
- **A stale engine rebuilds itself.** When vs exits 78, bin/vs reruns the boot with clang.wasm, and the call then runs on
  the new engine. Nobody is told to run cc. `VS_BOOT=0` keeps the old stop.
- **First-run speed.** cc-wasm-boot runs a precompiled clang.wasm module: `wasmtime compile` once per wasmtime binary,
  then `run --allow-precompiled`. Measured there: 14 front files took 3,493 ms precompiled against 15,999 ms with
  wasmtime's cache. vs-aot sizes its compile jobs by cores and memory (`_SC_NPROCESSORS_ONLN`, and
  `hw.memsize` on a Mac).

Still open on this lane:

- **The prebuilt set is not in the tree.** The 12:07 AM ET ruling, as settled below, is vs + vs-aot + vs-load per
  platform, committed and pinned by sha256. None of those binaries, no `PINS.sha256` and no check tool exist in the
  tree yet. JOB ER-NE-3, which builds them, stands.
- **First run now boots from bin/vs itself.** This follows John's 9:06 AM ET note that users should not run cc. A
  fresh clone therefore no longer depends on the prebuilt set to get an engine. What the prebuilt set adds on top of
  the boot is John's call.

## The JDK question

(Closed 2026-12-25: the module compiler and the adapters' generator are ValueScript, carried in the engine as C
(`src/engine/aot/vs-modc-seed.c`), so neither the build nor a run needs a JDK. What follows is the state before.)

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
3. **Staleness of a prebuilt.** A pull that changes an engine source makes a pinned prebuilt stale. That path is the
   clang.wasm rebuild, which landed on main (above).
4. **How the clone gets it, and how it is verified.** Two ways:
   - (a) **Committed.** `src/engine/aot/prebuilt/<platform>/{vs,vs-aot,vs-load}` (+x in git), with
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

John's rulings that settled the R8 gaps (verbatim in the eve-release mailbox):
- 2:57 AM ET: darwin uses the Mac's own SDK.
- 3:11 AM ET: the Mac binary is built only on a Mac. JOB ER-NE-3's darwin builds run on John's Mac only, and the
  third-party compiler is gone.

Every other R8 gap listed here earlier (the module pins, the execute bit, the sysroots) is closed on main; see "R8 first
run" above.

## Gate (open)

Fresh clone, no `aot/out`, no user cc: `vs -e "(+ 1 2 3)"` twice → 6, the second ≤ 50 ms. Linux receipts by venue job
(ER-NE-1 covers the Bazel targets and the staleness check on the aot/build.c path); macOS by John; Windows after
teavm-driver's port.

### Gate, measured on Linux, 2026-12-07 (Agent C, dispatch 1207): NOT MET

The setup:
- Main is `8062c6b678`, as a fresh partial clone with no `src/engine/aot/out`.
- PATH has no `cc`, `gcc` or `clang`; wasmtime 45.0.1 is the only engine tool on it.
- The cache is an empty `XDG_CACHE_HOME`.
- The box is the 4-core session box.
- The script is `docs/release/mac-seat.sh`.

Receipts: `docs/release/receipts/box-20261207-2125-er10-gate.txt` (the first run, with 120 s step caps) and
`box-20261207-2133-er10-gate.txt` (the rerun with `SEAT_CAP=600` and the script's settle step). All times are walls
from those receipts, so they are VERIFIED.

| step | run 1 | run 2 |
| --- | ---: | ---: |
| `vs --version` (fetches and unpacks the pinned pack, no compile) | 15.4 s | 15.5 s |
| `vs upgrade` | killed at 120 s | 332.9 s |
| `vs release check` | 0.9 s, OK 0.9.5.5 | 0.75 s, OK |
| `-e '(+ 1 2 3)'` #1 (interpreted; starts its native compile and the fast evaluator's build in the background) | 344 ms | 327 ms |
| **`-e '(+ 1 2 3)'` #2, the gate (bar ≤ 50 ms)** | **425 ms, FAIL** | **188 ms, FAIL** |
| the background work #1 started, until it ended | — | 267.7 s |
| `-e '(+ 1 2 3)'` after that, compiled | — | 149 ms |
| fib 25 `-e` ×3 | 3.1–3.6 s | 3.6–4.0 s |
| fib 30 `-e` | 33.0 s | 41.0 s |
| a new expression's tier-up | not within 120 s | not within 120 s; run 8 blocked 105 s |

What the receipts show:
- **The engine came up without a host compiler** on every run. The pack was fetched, the bundled clang.wasm compiled
  the native code, and the compiled route ended with exit 0.
- **The gate as written cannot pass on a cold cache.** The second run starts before the first run's background
  compile has finished, and here that compile took 267.7 s. Most of that time is the first-ever precompile of
  clang.wasm: `llvm-x86_64-o2.wasm`, 106 MB, becomes a 364 MB `.cwasm`.
- **Compiled `(+ 1 2 3)` took 149 ms**, three times the bar. That is one sample.
- **`vs upgrade` is slow: 332.9 s, of which "verify" is 316.3 s**, re-checking the caps of 16,810 records (chain 5 to
  0.9.5.5). The Dec 6 receipts both installed 0.9.4 with "caps re-verified 0 records": verify took 7.5 s on Linux and
  3.8 s on the Mac.
- **Who fixes these:** `-e` tier-up, cc-wasm-boot and the release verifier are not Agent C's to touch (dispatch
  1207). They are reported to the integrator with these receipts.

Questions for John:
- **(D5) ER-NE-3, the committed prebuilt set.** In practice it is superseded by the fetched engine packs that `pin.h`
  pins (`vs: fetching the linux-x86_64 prebuilt engine (sha256 24edfe431aea…)`, run 1). Should ER-NE-3 be retired,
  and is a Bazel `:vs-up` gate still wanted?
- **(D11) "Built only on a Mac."** The darwin-aarch64 pack is built by `.github/workflows/engine-prebuilt.yml` on
  GitHub's `macos-15` Apple-silicon runner (macos-14 was retired on 2026-11-02), with that runner's own Apple SDK.
  Does a GitHub-hosted Mac satisfy the 3:11 AM ET ruling, or must the build run on John's Mac?

Also checked: no remnant of the compiler ruled out on 2026-11-30, nor of any other third-party compiler (VERIFIED).
A search of the tree for its name as a word, `docs/` and `records/` left out, matches two files, and neither is a remnant:
- `test/vs/rules_vs_engine_static_test.vs`: its last deftest enforces the ruling, on the toolchain's files and on this page;
- `test/src-editing/coal-mine/problem_73.cljc:7352`: a local variable of that name in a puzzle fixture.

The macOS receipt for this gate is John's. From a fresh clone, `SEAT_CAP=600 bash docs/release/mac-seat.sh` writes
`docs/release/receipts/mac-<stamp>.txt`. The 600 s cap lets `vs upgrade` finish so that its time is recorded.

## The first `-e` after an install runs at full speed (2026-12-07, 6:30 PM ET, branch `disp-1207/c-first-run`)

John, 2026-12-07: "stop forcing users to compile what can already be pre-compiled, other than the expression or file
itself, before they try on the first time."

**Why the gate above failed.** The first `-e` ran on the packed interpreter (~330 ms) and started two builds
behind it: the fast evaluator and the expression's own compile. The download already carried the fast evaluator. It
was refused because its saved memory was one size on the machine that built the download (993 pages) and another here
(1009 pages). So this machine baked its own and compiled it on wasmtime for 106 s.

**What changed.**
- The fast evaluator saves its memory at one fixed size on every machine (`toolchain/eval-snap.vs` SNAP-PAGES, 1536
  pages). The download's copy fits every machine.
- It no longer depends on the working directory (`aot/vs.c` `snap_dir`, vs-e-snap-v2; `toolchain/eval-any.vs` reads the
  directory's project after the save point). One evaluator serves every directory.
- Installing or upgrading the engine prepares it, compiling nothing; the step moves from `bin/vs` into `aot/vs.c`
  (John 2026-12-08: "python and bash are illegal"; disp-1207/a-unbash).
- A download that does not fit is logged as the download's defect. It is not compiled around, and the check stops at
  the size before any work.
- Guards: `test/vs/eval_snap_pages_test.vs`, the seat's gate on the FIRST run (`docs/release/mac-seat.sh`), and the rule
  in `CLAUDE.md`.

**Measured on the session box** (receipt: `docs/receipts/first-run-2026-12-07.txt`, VERIFIED):

| | |
| --- | ---: |
| saved memory, two trees at different paths, cwds and HOMEs | 100,759,848 B each; the evaluator files are byte-identical |
| the install's prepare step, empty cache, with a stand-in download of this commit | 4.8 s, no compiler run |
| the first `vs -e '(+ 1 2 3)'` after it, from another directory | 13 ms, prints 6, nothing started behind it |
| `vs -e '(+ 1 2 3)'` warm (hyperfine, 15 runs) | 8.7 ms |
| the prepare step on the CURRENT download (built before this fix) | stops in 1.0 s; `-e` stays on the packed interpreter (177 ms) |

**What remains:** the engine downloads of this branch's source key. They are built by the integrator, not by this lane.
Until they are pinned, a machine whose saved memory differs from the download builder's gets the packed interpreter
on its first `-e`.
