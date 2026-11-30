# W4-C (Go + jank rules) — lane REPORT

Branch `claude/bazel-w4c-go-jank` (johnmn3/valuescript). Times ET, 2026-11-29. Box: go1.27.3 linux/amd64, wasmtime
45.0.1, wasi-sdk 24.0 (clang 18.1.2), jank 0.1-alpha (official deb), binaryen 120, buildifier. **No Bazel on the box**:
every gate below is measured off-Bazel with the exact argv the Starlark passes; the venue receipts (W4C-A/D/E/E2) are
receipt requests, not blockers. Evidence: `docs/bazel-lanes/w4c-go-jank/evidence/` (this lane, at the tip) and
`bazel/rules_vs/docs/evidence/venue-w4c/jank-src/` (jank-source route).

**Status: box-side gate claimed — (b) (c) (d) (e) done on the box; (a) receipt pending (W4C-A). Ready for stream-1
landing against integration.**

## Base and every producer merge (exact shas)

| ET    | Commit                                          | What                                                                                                                         |
| ----- | ----------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| 13:50 | base `9f2bdd2a267590bb09e562c0b310baa91ca47ce8` | integration claude/zealous-lamport-t99phl at cut — no bazel/rules_vs (STOP posted, ds-lanes d26e309b8e)                      |
| 13:56 | d500893f54                                      | merge bazel-grok/compiled-hosts-rules-vs @ d8df138fed (bazel/rules_vs), John's 13:56 order, 0 conflicts                      |
| 13:56 | 8e25139596                                      | merge claude/bazel-w3-starlark @ 65f0138af0, 0 conflicts                                                                     |
| 13:57 | ca31248e54                                      | merge claude/bazel-w3-sisters @ 1e0439b6a8 (W3-D glojure sister_runtime), 0 conflicts                                        |
| 14:18 | 8aebd98a5c                                      | merge integration @ 3f0f0278fd (Wave 3 landed), 0 conflicts                                                                  |
| 15:01 | 9d31392f8b                                      | merge claude/bazel-w3-starlark @ c3627760044 (regenerated VS tree), 0 conflicts                                              |
| 17:29 | c3606e2cc9                                      | merge integration @ ae99ee3df7 (landing-defect fix merge of c3627760; both parents already in), 0 conflicts, tree = 74b6babe |

Lane commits (first-parent, commit time): ee7c00de68 14:02 Go tagger + table + os/exec fixture · 174b2e7993 14:04
jank declared caps + proof · c4582926f5 14:10 build-twice checker + Go drift tool · 7b741a83d2 14:12 rule action tools
· e318615310 14:18 rules_vs Starlark · 2c8fa5d1a3 14:23 leg rendering · 48c928ed2f 14:24 JOB REQUESTs · 916be27c05
14:28 W4C-A GOTOOLCHAIN pin · 26331222f3 15:10 regenerate on 9d31392f8b · 8af9502964 15:37 jank source → wasm32-wasip1
· f4751b41f4 15:37 jank-src evidence · 74b6babefe 15:47 jank_library jank-source route (pushed 15:50) · e787705b35
17:42 JOB REQUESTs re-filed at c3606e2cc9 · 3c163e7d3a 17:47 vocabulary corrections. (The coordinator's 4:47 PM
"stalled, no commit since 15:47; Go leg and os/exec fixture are next" was stale: Go leg + os/exec fixture landed
14:02–14:29, the jank-source route 15:37–15:50.)

## What is built

| Piece                              | File(s)                                                                                                                                                                                                                          |
| ---------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Go package-import table (data)     | `src/vs/toolchain/build_tags_go.edn` — :leg :glojure, :runtime baseline (10), 24 capability rows, 5 finding rows                                                                                                                 |
| Go Layer-1 tagger                  | `src/vs/toolchain/build_tags_go.vs` — import scanner, table validation vs `vs.cap/capabilities` (unknown name and export-direction name refused), tag-target, tag-leg                                                            |
| os/exec finding fixture            | `test-fixtures/build/w4c/go/execer/execer.go`                                                                                                                                                                                    |
| Miniature Go leg                   | `test-fixtures/build/mini/go/{go.mod,minihttp/,cmd/miniprobe/}`                                                                                                                                                                  |
| jank declared caps + Layer-2 proof | `src/vs/toolchain/build_jank.vs`                                                                                                                                                                                                 |
| jank fixtures                      | C++ route `test-fixtures/build/w4c/jank/{declared_ok,over_import}.{cpp,wasm}`; jank-source route `src/w4c/{hello,over_import}.jank` + `{hello,over_import}_src.wasm`                                                             |
| Build-twice                        | `src/vs/toolchain/build_twice.vs`, `toolchain/check-build-twice.vs`                                                                                                                                                              |
| Rule action tools                  | `toolchain/build-tags-go.vs`, `toolchain/build-proof-leg.vs`, `toolchain/check-go-caps.vs`                                                                                                                                       |
| Starlark                           | `bazel/rules_vs/go/defs.bzl` (glojure_library/program), `jank/defs.bzl` (jank_library: cc_srcs + jank-source routes), `sister/` (sister_runtime made real, digest fetch, CAS first), `caps/`, `examples/w4c/`, MODULE.bazel pins |
| jank wasm runtime recipe           | `bazel/rules_vs/jank/wasm/` — CMakeLists.txt, wasi-sdk-24-p1-eh.cmake, unwind/, entry/, patches/ (3), README.md, blobs/                                                                                                          |
| Leg target rendering               | `src/vs/toolchain/build_starlark_legs.vs`                                                                                                                                                                                        |
| JOB REQUESTs                       | `bazel/rules_vs/docs/W4C-JOB-REQUESTS.md` — W4C-A, W4C-D, W4C-E, W4C-E2                                                                                                                                                          |

New namespaces carry no records (D11). No analyzer/core/kernel/records-format change.

## Gates (box, measured at c3606e2cc9 / 3c163e7d3a)

- **(a)** the miniature's Go dep builds under host Bazel — **receipt pending** (W4C-A, venue only). Off-Bazel the same
  build (`GOTOOLCHAIN=go1.27.3 GOOS=wasip1 GOARCH=wasm go build -trimpath -buildvcs=false`) gives miniprobe.wasm
  ac048643… and minihttp.a eb541b98… (17:31 re-run = 14:27). Not a blocker.
- **(b)** os/exec finding fires, no tag minted — `check-go-caps` execer (7400a345…): `FINDING process-spawn os/exec at
  test-fixtures/build/w4c/go/execer/execer.go:8`; inferred 11 = runtime ∪ fmt (no exec/process capability); proven 12
  (fd_read → wasi:cli/stdin via os's reach) → `FAIL proven ⊆ inferred 11/12 · findings 1`, exit 1. Evidence
  `gate-b-execer.txt`.
- **(c)** Go inferred ⊇ proven — miniprobe (ac048643…, 28 imports): `PASS proven ⊆ inferred 14/14 · findings 0`,
  inferred 21, proven 14, headroom 7 = wasi:http/{types,outgoing-handler},
  wasi:sockets/{network,instance-network,ip-name-lookup,tcp-create-socket,udp-create-socket}. Evidence
  `gate-c-miniprobe.txt`.
- **(d)** build-twice — two dirs, separate GOCACHEs, reversed order: miniprobe.wasm ac048643… = ac048643…, minihttp.a
  eb541b98… = eb541b98…; `check-build-twice: PASS 2/2 equal · tier 3 admitted`. Evidence `gate-d-build-twice.txt`.
- **(e)** jank declared caps + Layer-2 proof only (`:tagger :none`, `:inferred nil`), evidence `gate-e-jank.txt`:
  - C++ route: //:jank_declared_ok PASS proven 7 ⊆ declared 8; //:jank_over_import FAIL `wasi:random/random not
    declared — proved by wasi_snapshot_preview1/random_get`, exit 1.
  - jank-source route: //:jank_src_hello (hello_src.wasm 61a367e9…fe890, "jank on wasm: 42") PASS 12 ⊆ 12;
    //:jank_src_over_import FAIL `wasi:sockets/tcp` + `wasi:sockets/udp not declared — proved by
    wasi_snapshot_preview1/sock_accept`, exit 1.

Suites at 3c163e7d3a (`VS_ENGINE=wasmtime bin/vs test -v`, 14 files): 14 files, 14 PASS, 0 fail, 0 walled — bazel_parse_check 39, build_cas 153, build_engine 135, build_gen 26, build_jank 23, build_keys 49, build_model 51, build_proof 19, build_starlark_fresh 23, build_starlark 61, build_tags_go 43, build_twice 7, cap_registry 206, rules_vs_w4c_static 43 = 878 assertions (evidence `suites-3c163e7.log`; W4-C's own: build_tags_go 43, build_jank 23, build_twice 7, rules_vs_w4c_static 43).
check-build-gen-fresh: PASS both halves (targets.edn + Starlark tree, stamp 1fdc0ffb). Records: `RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0` (compiled toolchain/records.vs, evidence `records-check-3c163e7.log`).

## The jank wasm runtime story

John t206u (15:06): "Why doesn't building from sources link?" — upstream having no wasm target is not an
exists-nowhere blocker. Provenance of the old failure: the deb's `libjank-static-runtime.a` is x86-64 ELF
(`wasm-ld: archive member 'nanobench.cpp.o' is neither Wasm object file nor LLVM bitcode`); compiling generated C++ with
wasi-sdk 24: `<thread> is not supported since libc++ has been configured without support for threads`; from source,
64-bit assumptions (NaN-boxed oref, pointer-size static_assert) and `#error Unsupported environment`.
Fix (15:06–15:50): jank-lang/jank f3d82d65 (= the deb's tree) common + static (JIT-free) runtime, folly subset, bdwgc
WASI port and the core libs (AOT C++ as `clojure.{core,string,walk}-aot`) built for wasm32-wasip1 with wasi-sdk 24
over an overlay sysroot (wasi-libc a05277a stub pthreads; libc++/libc++abi 18.1.2 threads + wasm EH with an LLVM 19
backport; libunwind Unwind-wasm.c). Patches merged from h0rv/jank-wasm d6daae39 (provenance in each header).
Post-link binaryen `--spill-pointers` (bdwgc scans linear memory, not wasm locals: without it a collection traps) and
`--translate-to-exnref` (wasmtime 45 rejects legacy EH). GC on: 12 collections in the hello run. Recipe is CMake +
patches + README commands, no scripts. Runtime archive sha256 0a48220297ae93bf4ed6de91ae0b52f1bc32ec14c0221099d26ba02aba7da725
(re-links hello to the same 61a367e9…). jank_library's `srcs` route: JankCpp (sister_jank deb ca6bf453…) → entry
template → clang++ (sister_wasi_sdk) against sister_jank_wasm → wasm-opt (sister_binaryen 120 ddb097af…) → declared
proof. Open: the core C++ embeds its generation path (archive pinned by bytes); threads are stubs; JIT/eval disabled.

## Corrections banked (with discriminators)

1. W3-D's glojure rehearsal digest 12bf3f5c… is not a cross-machine CAS digest — plain `go build` from two dirs gives
   c578b33e… vs ec160c91…; `-trimpath -buildvcs=false` (go1.27.3) gives c1ba8325… from both. rules_vs pins c1ba8325….
2. W3-D's sister_runtime was a `fail()`-only stub (@1e0439b6a8); made real in `bazel/rules_vs/sister/`.
3. build_proof (W1-D) has no drift/declared comparison; W4-C composes it (build_jank, build-proof-leg). W4-D owns the
   drift rule in packaging.
4. "jank → wasm exists nowhere" (lane REPORT, 14:28) — WITHDRAWN 15:50: built from source (above). Discriminator: hello_src.wasm
   runs and proves.
5. os/exec's transitive `os` reach proves wasi:cli/stdin the finding-only inferred set lacks: drift FAIL alongside the
   finding; consistent with the fixture law (no tag minted).
6. **Vocabulary vs wasi-capability-mapping-IMPL-PLAN** (toby/bazel-plan bd9325cd0a, read 17:44; NOT FOUND on any branch at
   14:28) §1.3 / §5.1 / §8.1, fixed at the source in 3c163e7d3a:
   - math/rand, math/rand/v2 `#{wasi:random/random}` → `#{wasi:random/insecure wasi:random/insecure-seed}` (§1.3:
     IInsecureRandom/IInsecureSeed; crypto/rand keeps ISecureRandom).
   - net/http dropped `wasi:http/incoming-handler` — registry `:direction :export`, the world declares it from a
     reachable IHttpHandler (§5.1/§8.1), never an import tag; the loader now refuses export-direction names
     (`:build-tags-go/export-not-import`).
   - net/http + `wasi:sockets/udp-create-socket` (closure over net; §1.3 INetwork udp-create).
     Discriminator: the pre-correction table is refused by the new loader check and fails the new
     `vocabulary-matches-the-capability-plan` assertions (build_tags_go_test 32 → 43). Gate (c) stays 14 ⊆ 21.
     Checked, no mismatch: time → IWallClock+IMonotonicClock (§8.1 timer), crypto/rand → ISecureRandom, net → the 7
     sockets interfaces (§1.3), findings os/exec / syscall / plugin / C / unsafe (no registry capability covers process
     spawn; plugin is dynamic load — §4.3 has the build refuse to synthesize a world without a declared one, our
     :dynamic-load finding is that refusal), jank declared sets (8 C++ / 12 source) all registry names, no export.

## What W4-D consumes

- Go: `<name>.caps.edn` (inferred, §3.1 budget-map shape `{:caps {:glojure #{…}}}`, CapsLegInfo.inferred) and
  findings; `<name>.proof.edn` (proven, headroom, over).
- jank: `<name>.declared.edn` (CapsLegInfo.declared; inferred None, `:tagger :none`) and `<name>.proof.edn`; drift for
  this leg runs against the declared set.
- Both: `<name>.legjar/META-INF/vs/artifact.edn` (toolchain + sister digests, native record), OutputGroupInfo caps /
  modules. Pure-function forms: vs.toolchain.build-tags-go/tag-target, vs.toolchain.build-jank/prove!.

## Binaries committed (~11 MB) — note

`bazel/rules_vs/jank/wasm/blobs/jank-wasm-runtime-0.1-f3d82d65-wasm32-wasip1.tar.gz` (8.2 MB; the only route to the
exact pinned bytes for the venue CAS, since a rebuild elsewhere has a different digest) and
`test-fixtures/build/w4c/jank/{hello,over_import}_src.wasm` (9.3 MB each, ~1.5 MB each in git). Remove or move to a
CAS host if repo size matters more; the MODULE pin and JOB W4C-E2 staging step say where the archive must come from.

## Venue receipts

All on toby/coordinator-updates (Toby, J). Folded 22:20 ET (John t214u 21:59 ET).

**Run 1 (J, 6:24–6:26 PM ET, at the c037da7de0 filing): A, D, E, E2 FAIL.** A/D: the glojure pin c1ba8325… was a
wasip1/wasm build (GOOS/GOARCH leaked into the box shell) → re-pinned to the reproducible linux/amd64 static build
3150d5b9… (2caee1d22d). E/E2: the jank deb was absent on J (the PPA URL serves other bytes) → committed to the CAS
stand-in (2caee1d22d); the cc route fetched sister_jank through attr defaults → jank_library became a macro (21476d9450).
Re-filed at 21476d9450 (3a4359d416).

**Run 2 (J, re-filed pin 21476d9450, venue checkout /home/john/j/w4c-venue2):**

| Job               | Receipt (ET)     | Result                 | Measured                                                                                                                                                                                                                                                                                                                                                                                                       |
| ----------------- | ---------------- | ---------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| W4C-A gates a/b/c | 8faabaeaae 21:23 | **PASS**               | GLJ-DIGEST 3150d5b90430aef5387bddeb43abf9cd2932698eb3e4fa99ca82319803640c1e exactly (static x86-64 ELF); build exit 0, 31 actions, 175.5 s; miniprobe.proof.edn `:over []` proven 14 ⊆ inferred 21 (the box numbers); execer.caps.edn one `:process-spawn` finding `os/exec` line 8, no exec-derived cap                                                                                                       |
| W4C-D gate d      | 6c89d30326 21:27 | FAIL (filed command)   | both builds green (14 actions each, reversed order, two output bases); the filed `cquery … //:minihttp //:miniprobe` got two positionals (`unexpected token`), stderr was swallowed, nothing was copied. Hashed read-only by the venue: all nine outputs byte-identical across bases (miniprobe_wasm f4ac33d74a31d38c…, minihttp_go.a 093cbc57…, miniprobe_wasm.a 8f4d7157…) — the determinism substance holds |
| W4C-E gate e      | a675c911b4 21:29 | FAIL (JankWasm action) | deb blocker gone, cc route fetches only wasi-sdk; `'cstdio' file not found` in the compile; header present in the pinned tarball; no GlojureTags in the jank graph                                                                                                                                                                                                                                             |
| W4C-E2 gate e'    | a256135440 21:34 | FAIL (repo rule)       | both CAS inputs staged by digest; sister_jank held only debian-binary, control.tar.zst, data.tar.zst → `missing input …usr/local/bin/jank`; identical under Bazel 9.3.3 and 8.9.0                                                                                                                                                                                                                              |

**Fixes, e34ea028b4 (each with a static test that fails on the old code: rules_vs_w4c_static 86/86 now, 70 pass / 16
fail on 21476d9450):**

- D: one cquery expression `'//:minihttp + //:miniprobe'` (b side reversed), stderr to cquery-a/b.log, an empty result refused.
- E: root cause — clang 18 adds `<sysroot>/include/wasm32-wasip1/c++/v1` only after reading the libc++ version from
  `<sysroot>/include/c++/v1`, which is EMPTY in wasi-sdk 24; a Bazel sandbox has no empty directories, so libc++ was never
  on the path although every header was an input. `_cc_module` now passes `-isystem` to that directory (found among
  llvm.files, refused by name if absent). Box, 22:03 ET, in a file-symlink forest of the pinned tarball with the rule's
  flags: without it the venue's error reproduces; with it, declared_ok PASS proven 6 ⊆ declared 8 and over_import DRIFT
  wasi:random/random (proven 8 ⊆ 8 over 1). The filed "7 ⊆ 8" came from the fixture build without the rule's -O2 -s.
- E2: Bazel's `download_and_extract(type = "deb")` unpacks only the ar layer. The sister extension now extracts
  data.tar.{zst,xz,gz,bz2} or data.tar with strip_prefix, deletes the ar members, and fails by name if the entry is missing.
  Box, 22:14 ET: ar → data.tar.zst gives usr/local/bin/jank (entries carry `./`); all four source-route actions run by
  hand in a forest → "jank on wasm: 42", PASS 12 ⊆ 12, module 393ff4f7… (the 15:33 run's 61a367e9… used other paths).

Box verification at e34ea028b4: buildifier --lint=warn clean (jank/defs.bzl, sister/extensions.bzl); bazel_parse_check,
build_jank, build_starlark, build_starlark_fresh, cap_registry, rules_vs_w4c_static all PASS; check-build-gen-fresh PASS.
Bazel was not run on the box.

**Re-filed: D, E, E2 at e34ea028b4 (6898545a7d).** Venue: J, bilbo or frodo, whichever runs first (John t212u/t213u).

**Run 3 (J, 10:52 PM ET, at be29d7985c, Bazel 8.9.0):** W4C-D **PASS** (533d4d7c97: both builds exit 0, the one-expression cquery copies, digests equal — minihttp_go.x 99201454…, miniprobe_wasm f4ac33d7…; filing nit: check-build-twice needs tree-relative paths → fixed 5339c11556). W4C-E **PASS** (4e02937e02: -isystem cures cstdio; proof `:over []` proven 7 ⊆ declared 8 — the venue measurement; the box forest hand-run read 6; over_import DRIFT wasi:random/random verbatim; no GlojureTags). W4C-E2 FAIL lane-side (6671020442: deb extraction proven, usr/local/bin/jank runs; JankCpp died building jank's PCH under HOME=/) → 5339c11556 gives JankCpp a declared writable HOME (box: HOME=/ reproduces, relative HOME builds the PCH, C++ byte-identical; rules_vs_w4c_static 92/92, old 88/4). **Re-filed: W4C-E2 only, at 5339c11556 (4a8433f92e).** Gates (a) (d) (e) are venue-green; (e') waits on E2.

## Waits (by name, none blocking the box gate)

Venue receipt for W4C-E2 at 5339c11556 (J, bilbo or frodo); stream 1 landing of W3-D (claude/bazel-w3-sisters)
for the glojure sister_runtime in integration; DYNAMIC-REACH signing policy (John).
