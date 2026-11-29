# W4-D — Drift + budgets · REPORT

Lane: W4-D (drift + budgets), the jolt-clj-body seat on the grok box. Plan of record: IMPL-PLAN.md on
`toby/bazel-plan` @ 5334ddf6b9 (§3.6, §3.1/§3.2, §3.7, §4.1, §4.3, §2.1, §5 Wave 4).
Lane area on this box: `/workspace/bazel-vs-impl/lanes/drift-budgets/` (REPORT.md, STATUS.txt, logs/). A
copy of this report and the gate logs are on the branch under `docs/w4d-drift-budgets/`.

## Step zero

`git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/zealous-lamport-t99phl`
(13:53 ET) → **9f2bdd2a267590bb09e562c0b310baa91ca47ce8**. Branch `bazel-grok/jolt-clj-body-w4d` was cut
from that exact sha and pushed first (ls-remote read-back 9f2bdd2a26…). The Wave 3 landing was not yet on
integration, so the W3 fixture's `test-fixtures/build/mini/bazel.vs.edn` (claude/bazel-w3-fixture
@ 737114bf78) is not in the base. W4-D adds its own copy of that file, with `:caps`/`:kind`, so expect an
add/add merge at landing. The content is the W3 file plus additions.

## What was built (all `.vs`; no python/bash pipeline tooling; gate-battery not extended)

| Item | Where | What |
|---|---|---|
| 1 drift rule | `src/vs/toolchain/build_proof.vs` | `drift`, `check-drift!` (ex-info `:build-proof/drift` with `:capability` and `:import`), `package-leg!`, the packaging step: prove (unknown import refuses), then drift, then the Layer-2 budget for libraries. The proven set is what it answers. |
| 1 packaging path | `toolchain/build-proof.vs --package <root>` | Layer-1 budgets first, then per target per leg `package-leg!`. Writes `<root>/caps.proof.edn` (proven, inferred, headroom, budget, kind, module, sha256) **only when every leg passes**. `build-lock caps` reads only this manifest, so nothing reaches the lockfile without passing drift. The jank leg's inferred slot is its DECLARED `:caps`. |
| 2 D2 library | `build_model.vs` `check-analysis-budgets!`; `build_proof.vs` `check-budget!` | A library whose inferred set exceeds its budget is a hard compile error at analysis (`:build-model/over-budget :phase :analysis`). It is re-checked at Layer 2 (`:build-proof/over-budget :phase :proof`). |
| 2 D2 program | `build_model.vs` `lock-caps-problems`, `caps-diff`, `verify-lock` | A program is never a compile or packaging error. Its gate is the lockfile: `:caps` in `bazel.lock.edn` widening past the budget fails, naming the capability. Target `:kind :library\|:program` (validated, `:build-model/bad-kind`). |
| 3 gates | `toolchain/check-caps-drift.vs`, `toolchain/check-build-lock.vs` | Tree mode and `--root` mode. Dirs with an `EXPECT-RED` marker (the negative fixtures) are skipped in tree mode and run with `--root`. |
| 4 lockfile `:caps` | `toolchain/build-lock.vs caps\|verify\|caps-diff` | `caps` is the tool's own write path. It rewrites only a canonical, tool-written lock and REFUSES a hand-edited one. `write` still refuses any existing lock. Headroom is recorded in the lock census `:targets <label> :headroom`. `verify` checks the canonical text, `:generated-digest` against census or bazel.vs.edn, `:caps` = manifest proven sets, module digests, registry names, and the D2 program gate. |
| 5 fixtures | `test-fixtures/caps-drift/{doctored-build,budget-lib,program-lock}`, `make-fixtures.vs` | Their shapes are asserted in suite: `test/vs/build_drift_test.vs` (43 assertions). |

## Gate (measured on the grok box at 14:29–14:33 ET, wasmtime 45.0.1; logs/gate-run.txt)

- **(a) done.** Doctored module = `toolchain/fixtures/hello.wasm` plus one spliced import. `build-proof --package test-fixtures/caps-drift/doctored-build` → exit 1:
  `build-proof: FAIL drift: //fx:doctored leg :vs proves wasi:http/outgoing-handler (import wasi:http/outgoing-handler@0.2.0/handle) outside its inferred set — proven ⊄ inferred`
- **(b) done, both D2 shapes, distinctly.**
  - Library: `build-proof --package test-fixtures/caps-drift/budget-lib` → exit 1 at analysis, before any module is read:
    `build-proof: FAIL build-model: compile error: library //fx:lib leg :vs infers wasi:sockets/tcp outside its declared :caps budget ["wasi:cli/stdout"] — D2: a library over budget is a hard compile error`
  - Program: `build-proof --package …/program-lock` → exit 0 (not a compile error). `build-lock caps` → exit 0. `build-lock verify` → exit 1:
    `build-lock: FAIL test-fixtures/caps-drift/program-lock/bazel.lock.edn: D2 program gate: //fx:prog leg :vs :caps widens past its declared budget with wasi:sockets/tcp`
    `caps-diff` against the budget-only lock prints `caps + //fx:prog :vs wasi:sockets/tcp`, then the same FAIL.
- **(c) done.**
  - Green over the tree:
    `check-caps-drift: GREEN .: 361 wasm artifacts, all with a proven set on file · 1 caps roots, 7 legs (0 manifest-only), drift holds · 3 EXPECT-RED fixture dirs skipped`
    `check-build-lock: GREEN .: 2 lockfiles verify · 3 EXPECT-RED fixture dirs skipped`
  - On a checkout without the miniature's built :vs modules, the drift check reads 358 artifacts with 3 legs manifest-only, still GREEN.
  - Red on fixtures: `check-caps-drift --root …/doctored-build` → exit 1, `RED … //fx:doctored :vs: drift — proves wasi:http/outgoing-handler (import wasi:http/outgoing-handler@0.2.0/handle) outside its inferred set` (plus `no proven set on file`). `check-build-lock --root …/program-lock` → exit 1, with the D2 line above. A hand-edited lock (scratch copy) gives `build-lock caps` REFUSED and `check-build-lock` RED `not the canonical text of its data`.
- **(d) done for the legs as they stand. Every leg except :vs is FIXTURE-STATED; see below.** `test-fixtures/build/mini/bazel.lock.edn` `:caps`:

| Target | Leg | Proven (shipped) | Headroom | Source of the set |
|---|---|---|---|---|
| //src/mini:mini.core | :vs | cli/environment, cli/exit, cli/stderr, cli/stdin, cli/stdout, clocks/monotonic-clock, clocks/wall-clock, filesystem/preopens, filesystem/types, io/poll, io/streams, random/random | — | REAL module (`vs compile`, 22 preview1 imports); inferred hand-stated |
| //src/mini:mini.core | :clj | clocks/wall-clock, filesystem/preopens, filesystem/types, io/streams | clocks/monotonic-clock | FIXTURE-STATED (W4-A) |
| //src/mini:mini.core | :lpy | clocks/wall-clock, filesystem/preopens, filesystem/types, io/streams | — | FIXTURE-STATED (W4-B) |
| //src/mini:mini.app (:program) | :vs | same 12 as mini.core :vs | — | REAL module |
| //src/mini:mini.unused | :vs | same 12 | — | REAL module |
| //:miniprobe (:program) | :glojure | cli/environment, cli/exit, cli/stderr, cli/stdin, cli/stdout, clocks/monotonic-clock, clocks/wall-clock, filesystem/preopens, filesystem/types, io/poll, io/streams, random/random, sockets/tcp, sockets/udp (14) | http/incoming-handler, http/outgoing-handler, http/types, sockets/instance-network, sockets/ip-name-lookup, sockets/network, sockets/tcp-create-socket (7) | LIVE W4-C (9d31392f8b): module built from W4-C sources, inferred = W4-C tagger |
| //jank/clock:clock | :jank | cli/exit, cli/stderr, cli/stdout, clocks/monotonic-clock, clocks/wall-clock, filesystem/types, io/streams (7) | cli/environment | LIVE W4-C (9d31392f8b): W4-C module, declared set from W4-C |

  Drift holds on all 7 legs, and no leg ships a proven set outside its inferred or declared set. The `build-lock verify` and `check-build-lock` PASS lines are above.

Standing checks:
- Suites, VS_ENGINE=wasmtime: build_drift 43/0, build_model 51/0, build_proof 19/0, build_engine 135/0, wave2_gate 19/0.
- `records.vs check records`: `definitions 18634 · stale 0 · doubled 0`. The new and changed namespaces carry no records.

## Sibling sets: live or fixture-stated (at 13:53–14:33 ET)

- W4-A (Java tagger + shim index): **fixture-stated**. No W4-A branch on the remote. A `lanes/w4a` dir on this box was just starting.
- W4-B (Python tagger): **fixture-stated**. No branch.
- W4-C (Go tagger, jank declared sets): **LIVE since 15:30 ET** at claude/bazel-w4c-go-jank @ 9d31392f8b; see "W4-C live comparison" below. W4-C's names were adopted (:glojure, //:miniprobe, //jank/clock:clock); my :glj and :jank stand-ins were removed.
- VS leg Layer-1 (capability plan Phase 3 analyzer tagging): **not in the base**, so the inferred set is hand-stated as the linked runtime's import baseline. That makes the VS leg's drift check trivially true until the tagger exists, and I say so here rather than claim more.

The non-:vs proofs run on the real Layer-2 reader over stand-in modules written by `make-fixtures.vs`. Those modules hold only imports: each leg's stated crossing surface. To re-run live, replace a leg's set in `caps.inferred.edn` and its module in `caps.modules.edn` with the sibling's output, then run `build-proof --package` and `build-lock caps`.

## Seams, limits, corrections

- The packaging path is `build-proof --package` in the VS tree. There is no `vs_wasm_jar` and no `META-INF/vs/caps.edn` in the base (Wave 7, §3.7). When that rule lands, its packaging action should call `--package` or `package-leg!`, and the jar's caps.edn is `caps.proof.edn`'s proven sets.
- Budget for a per-sister `:caps` map: a sister absent from the map declares no budget for that leg. A flat set is the budget for every leg.
- The doctored module is a valid proof input but not a runnable module, because the splice shifts function indices. It has the same shape as the build_proof suite's existing splice.
- Wave 4 exit, "all legs in parallel under one graph": not measured. No Bazel run was made, and the sister rules are W4-A/B/C's. One lockfile across all 7 legs is in place.
- Capability plan (wasi-capability-mapping IMPL-PLAN §4.4/§5.4): not found on any valuescript branch or on this box. A QUESTION was posted at 13:58 ET, and the lane proceeded on the Bazel plan's §3.6/§3.1/§3.2 shapes.
- Corrections banked: none. No defect claim was handed to this lane.

## Provenance

Grok box. Tree: `bazel-grok/jolt-clj-body-w4d` on base 9f2bdd2a26. Tools: wasmtime 45.0.1 (`/home/box/.local/bin`), `bin/vs` → scripts/vs-wasm-leg (VS_ENGINE=wasmtime), builder `src/vs/kernel/wasm/valuescript.wasm` at that tree. Each tool was compiled with `bin/vs compile toolchain/<tool>.vs -o …` and run with `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/`.

## W4-C live comparison (15:26–15:31 ET, grok box; logs/w4c-live-run.txt)

Input: `claude/bazel-w4c-go-jank` @ 9d31392f8b7e021ecf976284385c32305c37c685, as a read-only detached worktree. The branch tip has since moved to 26331222f3, which I did not use. Coordinator reply 3:14 PM ET.

**Re-derived first.**
- Go module: `GOFLAGS=-buildvcs=false GOOS=wasip1 GOARCH=wasm go build -trimpath ./cmd/miniprobe` with go1.27.3 gives sha256 **ac048643cc0b5c0b…**, equal to W4-C's measured digest. A second build from another directory gives the same bytes. 28 imports.
- Go Layer 1: W4-C's own `build-tags-go` over minihttp.go, then main.go with `--dep example.com/mini/minihttp`, gives `//:miniprobe leg :glojure inferred 21 findings 0`.
- W4-C's `check-go-caps` on that module: `PASS proven ⊆ inferred 14/14 · findings 0`.
- Jank: W4-C's `build_jank_test` passes 14/0 at 9d31392f8b. `declared_ok.wasm` sha256 89567231….

**Names adopted from W4-C:**
- Go leg `:glojure` (W3-D's sister keyword), not my `:glj`.
- Go target `//:miniprobe`, a `glojure_program` and so `:kind :program`. `//:minihttp` is a library with export data only and no wasm module, so it has an inferred set (the same 21) but no proven set and no lock entry.
- Jank target `//jank/clock:clock`, with W4-C's declared set.

| Leg | Inferred / declared | Proven (W4-D drift rule) | Headroom | Drift | Changed vs. fixture-stated |
|---|---|---|---|---|---|
| //:miniprobe :glojure | 21 (W4-C tagger) | 14 | 7 | **none** | It was a 2-cap stand-in (`http/types, io/streams`) on mini.core `:glj`. Live, the module proves the Go wasip1 runtime baseline plus `sockets/tcp` and `sockets/udp` (sock_accept/sock_shutdown), and no http interface: http is headroom on wasip1, as W4-C's table says. 12 more proven names than the stand-in; `wasi:http/types` dropped. |
| //jank/clock:clock :jank | 8 declared (W4-C) | 7 | `cli/environment` | **none** | It was a 2-cap stand-in (`cli/stdout, io/streams`) on mini.core. Live, it adds `cli/exit`, `cli/stderr`, both clocks and `filesystem/types`. |

- **Agreement with W4-C:** W4-D's packaging step and W4-C's gates give the same answer on both legs. Go: 14 ⊆ 21 with the same 7 headroom. Jank: 7 ⊆ 8 with `cli/environment` as headroom. Feeding W4-C's `over_import.wasm` through W4-D's step fails the same way W4-C's suite does: `build-proof: FAIL drift: //jank/clock:clock leg :jank proves wasi:random/random (import wasi_snapshot_preview1/random_get) outside its inferred set — proven ⊄ inferred`.
- **Lock:** `caps-diff` against the fixture-stated lock gives `21 added · 4 removed`.
- **Gate results:** `build-lock verify` PASS. `check-caps-drift` GREEN (361 wasm, 7 legs). `check-build-lock` GREEN (2 lockfiles; mini 5 targets / 7 legs). Both fixtures still red.
- **Drift found:** none.

**Defect found and fixed at its producer (W4-D's own `build-lock caps`):**
- `check-build-lock` went RED on the miniature after `bazel.vs.edn` changed: `:generated-digest 5910b0e0… is not the sha256 of bazel.vs.edn (8403a306…)` (logs/w4c-live-run-1-digest-defect.txt).
- Cause: `caps` rewrote `:caps` but kept the old lock's digest.
- Fix: `caps` now re-stamps `:generated-digest` from the current census or bazel.vs.edn. On the re-run, verify PASSes and the tree is GREEN.
- Provenance: tree `bazel-grok/jolt-clj-body-w4d` @ e251cfaf13 plus the miniature edit; wasmtime 45.0.1; reproduced from fresh `build-lock caps` then `verify`.

**W4-C: no code defect.** One note: the `:measured` line in `build_tags_go.edn` omits `GOFLAGS=-buildvcs=false`. Off-Bazel inside a git checkout, the same command stamps VCS info and gives sha256 967f576c… instead of ac048643…. The imports, and so the caps, are identical. The Bazel rule (rules_go `go_binary`) is unaffected. Provenance: grok box, go1.27.3, worktree at 9d31392f8b, two builds with and without `-buildvcs=false`.

**Still fixture-stated:** mini.core `:clj` (W4-A) and `:lpy` (W4-B). The `:glojure` and `:jank` modules are build outputs under `out/`, not committed, so a fresh checkout checks them manifest-only.

**Capability plan:** checked once at 15:26 ET. `toby/bazel-plan` @ fe30f2d6c0 has no `docs/bazel-plan/wasi-capability-mapping-IMPL-PLAN.md`, so the §4.4/§5.4 diff is still owed.
