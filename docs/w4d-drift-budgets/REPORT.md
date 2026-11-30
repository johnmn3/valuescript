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

## Plan conformance (15:39–15:55 ET, grok box; logs/plan-conformance-run.txt)

Plans read without changes from `toby/bazel-plan` @ bd9325cd0ae0a4053fcd3e3d6dd1672b819e06f4: `docs/bazel-plan/wasi-capability-mapping-IMPL-PLAN.md` (§1.1, §4.1–§4.4, §5.3, §5.4, §11) and `docs/bazel-plan/IMPL-PLAN.md` (diffed against 5334ddf6b9, the version this lane was built on). Compared against `bazel-grok/jolt-clj-body-w4d` @ 8dc557d325.

| # | Topic | Capability plan says | W4-D had | Disposition |
|---|---|---|---|---|
| C1 | Drift rule | §5.3 step 3: an import in the binary that is not in the synthesized world fails the build. The tags must tell the truth about the binary. | `proven ⊄ inferred` fails packaging, naming the capability and the import. `inferred ⊋ proven` is headroom. | **Conforms.** W4-D's inferred set plays the role of the synthesized world. The wit-diff on a component binary (wasm-tools) is Phase 4/§5.3 work, outside W4-D scope. |
| C2 | Library with capabilities and **no budget** | §4.4: analyzer error "if the ns has capability-tagged vars and no budget at all". | No budget meant no check. | **FIXED.** `check-analysis-budgets!` now raises `:build-model/no-budget` (phase :analysis) when a library leg has a non-empty inferred set and declares no budget for that leg. The doctored-build fixture now declares hello's set as its budget, so the drift rule is still what fails it. |
| C3 | Library vs program mode | §4.4: library = `:vs/library true` ns meta, or any ns under a library root in the build config; program = no per-ns error, lockfile gate. | Target `:kind`, default `:library`. | **FIXED (in part).** `target-kind` now also derives `:program` from a `*_program` / `*_binary` `:rule` (Bazel side of the program mode; `//:miniprobe` now gets it from `:rule :glojure_program`, which is W4-C's rule name). The default stays `:library` because every `:paths` root is a library root. **Not fixed:** reading `:vs/library` ns meta. No ns in the tree carries it, and it needs the ns-form reader from Phase 3. |
| C4 | Where a budget is declared | §4.4: ns form `(ns x {:caps #{…}})`, one flat set per ns. | bazel.vs.edn target `:caps {sister #{…}}` (Bazel plan §3.1). | **Recorded, not changed.** Bazel §3.1/§3.6 governs the build: the per-sister map is the build-side carrier, and a flat ns `:caps` set corresponds to the `:vs` leg. No ns in the tree declares `:caps` (grep), and the ns-form handling is capability-plan Phase 3 (analyzer, off-limits to W4-D). When Phase 3 lands, `leg-budget` should fall back to the ns `:caps` for the `:vs` leg. |
| C5 | Error witness | §4.4: the error names the **var**, the capability, and the protocol method call that introduced it (`:caps-path`). | Names target, leg, and capability at analysis. At Layer 2 it also names the import. | **Recorded, not changed.** Var-level witnesses need the Phase-3 tagger (`:caps-path`, caps-index.edn), which is not in the base. The VS `:vs` inferred sets are still hand-stated. |
| C6 | Core namespaces budget `#{}` | §4.4: any capability tag in the `vs.core` family fails the build. | Budget `#{}` is supported: any inferred capability is over budget. | **Conforms mechanically.** Applying `#{}` to the core is Phase 3 rollout, outside W4-D scope. |
| C7 | Program lockfile shape | §5.4: `caps.edn` beside the program: `{:program :world :facets :exports :grant}`. `vs caps check` recomputes the world and fails on world drift, facet widening, or grant widening. | `bazel.lock.edn :caps {label {sister #{…}}}` (Bazel §3.2: "the file the D2 program-mode gate diffs"). `build-lock verify` / `caps-diff` / `check-build-lock` fail on lock ≠ proof and on a program widening past its budget. | **Recorded, not changed.** The W4-D brief and the Coordinator (§3.6 governs) put the program gate in `bazel.lock.edn`. Per-leg `:caps` is the build's projection of §5.4 `:world`, and the world-drift check is covered. **Gaps:** `:facets`, `:exports`, and `:grant` are not modeled. Facets and grants belong to the grant side (§6, Wave 5-B/6). Exports need the synthesizer (§5.1), and the Layer-2 proof sees imports only. The §3.7 jar `META-INF/vs/caps.edn` should carry §5.4's shape when Wave 7 lands. |
| C8 | Gate / tool names | §5.4: `vs caps check` (.vs tool). §11 Phase 0: `toolchain/caps-census.vs`. | `check-caps-drift`, `check-build-lock`, `build-lock caps\|verify\|caps-diff`, `build-proof --package` (Bazel plan §4.3 names). | **Recorded, not changed.** The Bazel plan's names govern the W4-D gates. `vs caps check` is a separate Phase-4 tool over the caps index. When it lands it can call `build_model/verify-lock`. |
| C9 | Capability naming | §1.1 registry: 35 names (30 standard + 3 provisional + 3 `vsx:`), unversioned strings. Version pin only at WIT emission (§5.2). | Every name is checked against `src/vs/cap.vs`. The proof strips `@version`. | **Conforms.** The §1.1 registry and the base's `vs.cap` registry are identical (scripted diff: 35 = 35, no differences). |
| C10 | Bazel IMPL-PLAN changes 5334ddf6b9 → bd9325cd0a | Objective paragraph (VS linker, link-latency gate open), rules_vs as a directory in valuescript, W5-A bazel-remote HELD. | None of these touch W4-D. | **No action.** W4-D builds no remote-cache or tier-3 dependency. |

Fixes: `src/vs/toolchain/build_model.vs` (C2, C3), `test-fixtures/caps-drift/doctored-build/bazel.vs.edn` (budget declared), `test-fixtures/build/mini/bazel.vs.edn` (`:rule :glojure_program` / `:rule :jank_library`), and `test/vs/build_drift_test.vs` (new `library-without-budget-is-a-compile-error`). The miniature lock's `:caps` is unchanged; only `:generated-digest` was re-stamped (config edit).

Re-run after the fixes (VS_ENGINE=wasmtime, wasmtime 45.0.1):
- Suites: build_drift 51/0, build_model 51/0, build_proof 19/0, build_engine 135/0, wave2_gate 19/0 (logs/suites-conformance.txt).
- Miniature: PACKAGED 7 legs of 5 targets, drift holds. `build-lock verify` PASS.
- Tree gates: `check-caps-drift` GREEN (361 artifacts, 1 caps root, 7 legs). `check-build-lock` GREEN (2 lockfiles).
- Fixtures: still red with the same messages. (a) drift on wasi:http/outgoing-handler. (b) library over-budget at analysis; program `build-lock verify` exit 1 at the D2 program gate.
- `records.vs check records`: stale 0, doubled 0.

## All legs LIVE (17:33–17:50 ET, grok box; logs/all-legs-live-run.txt)

Pins (gate-claimed, Coordinator 5:45 PM ET):
- W4-A: `claude/bazel-w4-teavm-b` @ 5e55cfc0fe525b2ff1d2526b14c6274fd05e118e. Since 94862eb4f7 the only change is doc text; sets and modules are unchanged.
- W4-B: `claude/bazel-w4-basilisp` @ 733f486577bcc624483bd38e9ecdbd9eafcb5fda. Since d2407be517 the only change is the REPORT receipt fold; gate-c.edn is byte-identical.
- W4-C: `claude/bazel-w4c-go-jank` @ c3606e2cc949bee280d2b2fc834f7134f7b22b37.

I read all three branches without changing them, through detached worktrees.

### Re-derived by W4-D
- **:teavm (W4-A).**
  - Module: `toolchain/fixtures/teavm-timefiles.wasm`, sha256 da4e62f8… (= hand-off §3). Copied to `out/teavm/`, not committed.
  - Inferred: `TeavmInfo.caps` `expected/mini_java_teavm.teavm.caps.edn` (7ea8a0ac…).
  - Check: W4-A's `teavm_gate.vs` (compiled from its tree) gives `GATE-B … index-crossing 24 missing 0 extra 0 PASS` and `GATE-C imports 25 unknown 0 proven [vsx:host cli/stdout clocks/wall-clock] … PASS`.
  - W4-D's packaging proves the same 3.
  - **Leg name:** W4-A's leg is `:teavm`, not `:clj`. I adopted it (label `//:mini_java_teavm`), and the fixture-stated `mini.core :clj` leg is gone.
- **:lpy (W4-B).** This is a *shared-runtime* leg: the unit is a hash-based .pyc on python.wasm, with no per-target module.
  - **Inferred (5):** re-run live by W4-B's tagger (`lpy-prove --mini` → `tag-file`).
  - **Ceiling (14):** W4-D's `prove-module` over the box python.wasm (739110bc…, 42 imports, 0 unknown). This equals W4-B's ceiling file.
  - **Observed (3):** I re-ran both WASI traces on the box (`WASMTIME_LOG=wasmtime_wasi=trace`: baseline 296 lines = W4-B's 296; unit 1078 vs W4-B's 1080). W4-B's prover on my traces gives proven {filesystem/types, io/streams, clocks/wall-clock}, the same as `gate-c.edn`. `gate-c.edn` is byte-copied to `legs/mini_paths.lpy.gate-c.edn` (551dc66e…). python.wasm is copied to `out/lpy/` and not committed.
  - J's canonical runtime 9a78637e… is not on the box. The ceiling was proven on 739110bc…, the same 3.13.18 / wasi-sdk 24 series. Per W4-B's receipt, J's unit and pyc digests match the box's.
- **:glojure (W4-C).** Unchanged since 9d31392f8b (Go sources and tagger: empty diff). miniprobe.wasm is still ac048643….
- **:jank (W4-C).**
  - `//jank/clock:clock` is unchanged: declared_ok.wasm is still 89567231….
  - New target **`//:jank_src_hello`**, the jank SOURCE route: `hello_src.wasm`, sha256 61a367e9… (= W4-C's venue SHA256SUMS hello.wasm), declared 12. Added in W4-C's names.

### W4-D changes for this swap
- `build_proof/package-unit-leg!` + `unit-proof` handle shared-runtime legs (`caps.modules.edn` entry `{:runtime … :observed …}`):
  - A fresh runtime proof is the ceiling. An observed name the runtime cannot import is refused (`:build-proof/observed-outside-runtime`).
  - The drift rule and the library budget re-check apply to the observed set, naming the runtime import that reaches each capability.
  - `caps.proof.edn` records `:proof :observed`, `:ceiling` and `:runtime-excess` (ceiling − inferred).
- `check-caps-drift` re-proves the shared-runtime leg the same way.
- `build-lock` / `check-build-lock` / `verify-lock` digest-check the `:runtime` module.
- **Picked from W4-A:** e0f9dbe9c5 = `git cherry-pick -x 6525f57f21a` (W4-A's Layer-2 reader for TeaVM wasm-gc: `wasm/parse-imports` + `teavm-caps`). It is verbatim, not forked, and W4-A's later commits did not touch those files. Without it, W4-D's reader refuses the TeaVM module: `build-proof: const-expr opcode 0 not handled`, measured on base 9f2bdd2a with teavm-timefiles.wasm. **Landing note:** this commit is also in W4-A, so the two lands merge as identical content.
- `build/proof.edn` was regenerated by `build-proof --tree` over the committed artifacts. It adds `toolchain/fixtures/teavm-probe.wasm` (from the pick) and the three negative-fixture modules. `linktools/.../global-init-ext.wasm` changes from refused to `{:proven [] :imports 0}`, because the picked reader reads imports only.
- Tests: `shared-runtime-leg-packages-its-observed-set`. `make-fixtures.vs` no longer writes the `:clj`/`:lpy` stand-ins, and `legs/mini.core.{clj,lpy}.wasm` are deleted.

### Per-leg live comparison (build-proof --package, exit 0: PACKAGED 8 legs of 8 targets, drift holds)
| Target | Leg | Lane @ pin | Inferred / declared | Proven | Headroom | Drift | vs before |
|---|---|---|---|---|---|---|---|
| //src/mini:mini.core | :vs | W4-D | 12 (hand-stated runtime baseline) | 12 | — | none | unchanged; its :clj/:lpy legs are removed |
| //src/mini:mini.app (program) | :vs | W4-D | 12 | 12 | — | none | unchanged |
| //src/mini:mini.unused | :vs | W4-D | 12 | 12 | — | none | unchanged |
| //:mini_java_teavm | :teavm | W4-A 5e55cfc0fe | 3 {vsx:host, cli/stdout, clocks/wall-clock} | 3 | — | none | NEW. The fixture-stated :clj leg proved {wall-clock, fs/preopens, fs/types, io/streams}. Live TeaVM crosses **no filesystem** (java.nio.file is in-memory, hand-off §5) and adds vsx:host (teavmJso). |
| //:mini_paths | :lpy | W4-B 733f486577 | 5 | 3 observed {fs/types, io/streams, clocks/wall-clock} | fs/preopens, clocks/monotonic-clock | none | NEW. The fixture-stated mini.core :lpy proved 4, including fs/preopens; live observes no preopens. Runtime ceiling 14, **runtime-excess 9**: cli/environment, cli/exit, cli/stderr, cli/stdin, cli/stdout, io/poll, random/random, sockets/tcp, sockets/udp. |
| //:miniprobe (program) | :glojure | W4-C c3606e2cc9 | 21 | 14 | 7 (http ×3, sockets ×4) | none | unchanged |
| //jank/clock:clock | :jank | W4-C | 8 declared | 7 | cli/environment | none | unchanged |
| //:jank_src_hello | :jank | W4-C | 12 declared | 12 | — | none | NEW (jank source route) |

- **Lock (`build-lock caps`):** 8 targets / 8 legs, `build-lock verify` PASS. caps-diff vs bedded3fb6: 18 added · 8 removed (the :clj/:lpy fixture sets out; :teavm, :lpy and jank_src_hello in).
- **Gates:**
  - `check-caps-drift --root mini`: GREEN, 8 legs, 0 manifest-only.
  - `check-caps-drift .`: first RED. `toolchain/fixtures/teavm-probe.wasm` had no proven set on file; the gate caught the picked fixture. After `build-proof --tree`: GREEN, 363 artifacts, 8 legs, drift holds.
  - `check-build-lock .`: GREEN (2 lockfiles; mini 8 targets / 8 legs).
- **Fixtures:** unchanged and red. (a) drift on wasi:http/outgoing-handler. (b) library over budget at analysis; program D2 lockfile gate.

### Open — for the Coordinator (not a defect in W4-B)
**The shared-runtime reading of §3.6.**
- W4-B's "proven" for an lpy unit is an *observed* set from one driver run (`run_stamp.py`). It is an under-approximation, not an upper bound: a path the driver does not take is not observed.
- The only sound Layer-2 upper bound for the unit is the runtime ceiling (14). Held to the inferred set, that ceiling is drift: 9 names beyond inferred, sockets included.
- W4-D adopts W4-B's reading **provisionally**. It packages on the observed set, records `:runtime-excess` per leg in caps.proof.edn, and prints it. It does not fail on it.
- Decision needed: either (i) accept "observed" for shared-runtime legs, or (ii) require ceiling ⊆ budget. (ii) needs a narrower runtime or a grant-restricted runtime world (capability plan §5/§6).

### Notes (provenance; no lane defect claimed)
- **W4-B `lpy-prove --mini`** finds its source only with a cwd preopen. Under `--dir /::/` it fails with `build-tags-py: missing source test-fixtures/build/mini/py/mini_paths.py`; it passes with `--dir .::. --dir /::/`. Provenance: w4b-ro @ 733f486577, wasmtime 45.0.1, compiled with `bin/vs compile`.
- **W4-A `teavm_gate.vs`** gives FileNotFound for an absolute module path outside its tree under the same flags. A relative path inside the tree passes.
- Both match W4-D's own errno 44 seen at 14:10 ET with `--dir /::/`. That points at the guest's path resolution in the runner rather than either lane. Not reproduced further.

## Ruling (ii) on shared-runtime legs (18:04–18:25 ET, grok box; logs/ruling-ii-run.txt)

John, 2026-11-29 6:04 PM ET, answering the QUESTION with option (ii): **"Require the runtime's full reach to fit the budget."**

Implemented on `bazel-grok/jolt-clj-body-w4d`:
- **Packaging:** for a shared-runtime leg, `build_proof/unit-proof` + `package-unit-leg!` now set proven = the shared runtime's **full import reach** (a fresh `prove-module` of the runtime). The drift rule (proven ⊆ inferred) and, for a library, the D2 budget re-check run against that set.
  - A violation throws `:build-proof/drift` with `:shared-runtime true :extra [...] :runtime-digest`.
  - The message names the leg, each extra capability with the runtime imports that reach it, and the runtime sha256.
  - The observed set (W4-B's trace) is recorded as `:observed` and is information only. It is never checked.
  - A row that passes is written as `:proof :runtime-reach`.
- **check-caps-drift:** on a shared-runtime leg it prints the same red line, which includes the leg, the extra capabilities and the runtime digest.
  - If a checkout has no runtime module, and the record on file is an observed-set (`:proof :observed`) row, the gate is red instead of trusting it.
- **verify-lock** (`build-lock verify`, `check-build-lock`): red on any manifest row that stands on an observed set.
- **Negative fixture `test-fixtures/caps-drift/shared-runtime/` (EXPECT-RED):** W4-B's //:mini_paths with its 5-name budget and inferred set, on `python-imports.wasm`. That module is python.wasm's import section extracted by `make-fixtures.vs`: the 42 preview1 functions, which prove the same 14 interfaces.
- **Tests:** `shared-runtime-leg-is-proven-on-the-runtimes-full-reach`, `mini-paths-fails-on-pythons-full-reach` (asserts the shape: `:build-proof/drift`, label, leg, the 9 extras exactly, the message with digest 739110bc…, and the first import `args_get`), and `lock-verify-refuses-an-observed-set-record`.

**Result: //:mini_paths fails, as expected.** There is no fake green.
- `build-proof --package` exits 1, so `caps.proof.edn` is **not** rewritten. The file on record is still the 17:43 ET one, where `:lpy` stands on its observed set. `build-lock verify` and `check-build-lock` now refuse that record.
- Red lines, verbatim:
```
build-proof: FAIL drift: //:mini_paths leg :lpy on shared runtime sha256 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00 reaches 9 capabilities outside its inferred set: wasi:cli/environment (import wasi_snapshot_preview1/args_get, wasi_snapshot_preview1/args_sizes_get, wasi_snapshot_preview1/environ_get, wasi_snapshot_preview1/environ_sizes_get); wasi:cli/exit (import wasi_snapshot_preview1/proc_exit); wasi:cli/stderr (import wasi_snapshot_preview1/fd_write); wasi:cli/stdin (import wasi_snapshot_preview1/fd_read); wasi:cli/stdout (import wasi_snapshot_preview1/fd_write); wasi:io/poll (import wasi_snapshot_preview1/poll_oneoff, wasi_snapshot_preview1/sched_yield); wasi:random/random (import wasi_snapshot_preview1/random_get); wasi:sockets/tcp (import wasi_snapshot_preview1/sock_accept, wasi_snapshot_preview1/sock_recv, wasi_snapshot_preview1/sock_send, wasi_snapshot_preview1/sock_shutdown); wasi:sockets/udp (import wasi_snapshot_preview1/sock_accept, wasi_snapshot_preview1/sock_recv, wasi_snapshot_preview1/sock_send, wasi_snapshot_preview1/sock_shutdown) — proven (the runtime's full import reach) ⊄ inferred
build-lock: FAIL …/test-fixtures/build/mini/bazel.lock.edn: caps //:mini_paths :lpy recorded on its OBSERVED set on shared runtime sha256 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00 — superseded: proven is the runtime's full import reach (ruling 2026-11-29 6:04 PM ET); re-run build-proof --package
check-caps-drift: RED test-fixtures/build/mini //:mini_paths :lpy: drift: //:mini_paths leg :lpy on shared runtime sha256 739110bc…(same 9 capabilities and imports as above) — proven (the runtime's full import reach) ⊄ inferred
check-caps-drift: RED test-fixtures/build/mini //:mini_paths :lpy: the proven set on file ["wasi:clocks/wall-clock" "wasi:filesystem/types" "wasi:io/streams"] is not the module's fresh proof [14 names]
check-caps-drift: RED .: 363 wasm artifacts · 1 caps roots, 8 legs (0 manifest-only) · 4 EXPECT-RED fixture dirs skipped (2 finding(s))
check-build-lock: RED test-fixtures/build/mini: caps //:mini_paths :lpy recorded on its OBSERVED set on shared runtime sha256 739110bc… — superseded …
check-build-lock: RED .: 1 of 2 lockfiles fail
```
- **Other legs:** the remaining 7 legs are unchanged and have no drift. Packaging stops at the first failing leg, so none of them were re-packaged in this run; their 17:43 ET results stand, and `check-caps-drift` re-proved all 8 legs fresh with only `:lpy` red.
- **Fixtures:** (a) and (b) are still red with their usual messages. The new shared-runtime fixture is red with the same 9 capabilities; its digest is a372cabc…, the extract module's.

**DEFECT against W4-B** (`claude/bazel-w4-basilisp` @ 733f486577; report only, W4-B's lane is untouched):
- //:mini_paths (`basilisp_library`, `caps = {"lpy": [5 names]}`) runs on a python.wasm whose full import reach is 14 interfaces. That is 9 past its declared/inferred 5: cli/environment, cli/exit, cli/stderr, cli/stdin, cli/stdout, io/poll, random/random, sockets/tcp, sockets/udp.
- Under the 6:04 PM ET ruling the leg cannot package.
- **Provenance:** box rehearsal python.wasm sha256 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00 (W4-B `wasm-cpython-pin.edn` :rehearsal). Proof: 42 `wasi_snapshot_preview1` imports, 0 unknown, by `vs.toolchain.build-proof/prove-module` (W4-D tree ff6c7ec1ad+, wasmtime 45.0.1). This equals W4-B's own `evidence/python.wasm-ceiling.edn`. J's canonical blob 9a78637e… is the same CPython 3.13.18 / wasi-sdk 24 series; it was not re-proven, because it is not on the box.
- **What W4-B must do:** either **narrow the runtime** or **grant-restrict it**, so that the reach of the runtime the leg ships on fits its budget.
  - *Narrow:* a python.wasm built without the socket module, with no `sock_*` imports. The cli/random/poll surfaces still need to be either removed or added to the leg's budget deliberately.
  - *Grant-restrict:* a per-leg runtime world whose imports are only the budgeted interfaces, e.g. componentized with a synthesized world (capability plan §5.3).
  - Alternatively, if W4-B means the runtime's reach, it must declare the full 14-name budget on the leg, and the tagger's inferred set must match.
  - After that, re-run `build-proof --package` here.

## Cross-runtime enforcement: ceiling ∩ spawn grant ⊆ budget (18:18–18:50 ET, grok box; logs/enforcement-run.txt)

### Governing principle (John, 2026-11-29 6:22 PM ET, verbatim)

> "all VS-cohost-sisters - which will be over a dozen runtimes eventually - all have all their capabilities mapped. Nothing gets to run in VS without their capabilities mapped and everything is secure. We are going to prevent supply chain attacks by giving libs only their narrowest access necessary."

What this means for the gates: a runtime or leg that is unmapped (it has no proven full-reach set on file) is **red**. A leg that is **UNPROVEN** is also **red**. Neither ever gets a soft pass.

### The rulings this section reconciles (verbatim)

- **John, 6:04 PM ET:** "Require the runtime's full reach to fit the budget."
- **Coordinator, 6:15 PM ET:** "On your :lpy QUESTION: my recommendation is NOT (i). An observed WASI trace is an under-approximation; shipping it as 'proven' would claim a guarantee the proof does not give, which breaks §3.6's meaning of proven. The sound shape is (ii), reached by narrowing rather than by failing forever. A shared-runtime leg's shipped proven set = runtime ceiling ∩ the grant the host actually instantiates it under. Once the runtime is grant-restricted at instantiation (only budgeted imports supplied, the rest absent and loud — teavm-driver's check-world!/Roots route on claude/bazel-w6-guest-actions is the mechanism), ceiling ∩ grant ⊆ budget holds by construction. Until that enforcement exists, keep packaging provisionally with :runtime-excess recorded and mark the :lpy leg UNPROVEN in caps.proof.edn; do not count it as a passing drift check. I've sent this to Toby for the ruling, since it is a plan-semantics call. Proceed on that basis now, and change course only if Toby rules otherwise."
- **John, 6:24 PM ET** (refines 6:04 and sides with the 6:15 shape): "most runtimes will have _all_ the capabilities, right? They're a clojure-like, so they provide all the usual things. So we'll need the mapping across all of them. And we can use our cohost harness as the global enforcer of that across runtimes. In VS, you can spawn entire runtimes like python or go as threads. So the libs in those threads should only ever be given access to what those libs specify as their capability's needs."

### Cross-runtime enforcement design (the cohost harness is the global enforcer)

1. **Ceiling.** Every sister runtime has a mapped ceiling: its full import reach, proven fresh by `prove-module` and recorded per runtime digest (`:ceiling`, `:runtime-sha256`). A runtime with no ceiling is unmapped, and an unmapped runtime is red.
2. **Budget.** A library or leg's budget is its declared needs, `:caps` in bazel.vs.edn. The bound the gate holds to is inferred ∩ budget. For a program it is inferred, and the lockfile is the program's budget gate.
3. **Spawn grant.** The grant is the set of imports the cohost harness supplies when it spawns the runtime as a thread for this leg. The leg's shipped proven set is **ceiling ∩ grant**, and the gate requires **ceiling ∩ grant ⊆ budget**.
4. **A ceiling larger than the budget is not, by itself, a failure.** Python and Go provide "all the usual things". What gets checked is what the leg is granted.
5. **No enforcement means UNPROVEN.** Until a grant is enforced for a leg, the leg is `:status :unproven`, with `:runtime-excess` recorded (ceiling − budget, each entry with the imports that reach it). It is red and never counts as a pass.
6. **Grant record (the harness contract).** Every shared-runtime leg row in caps.proof.edn now carries `:grant {:caps #{…} :enforced bool [:enforcer "…"]}`.
   - `:caps` defaults to the declared budget, and `:enforced` defaults to false. A grant is read from the leg's `caps.modules.edn` entry, `:grant`.
   - `:enforced` stays false until the cohost harness, or W6's teavm-driver check-world!/Roots on `claude/bazel-w6-guest-actions` (untouched by W4-D), actually supplies only the granted imports, leaving the rest absent and loud.
   - A grant wider than the budget is `:status :over-grant`, with `:grant-excess`. It is red even when enforced.
7. **Narrowing path.** Shipped proven = ceiling ∩ instantiation grant ⊆ budget, once grant-restricted instantiation exists. At that point, flipping the //:mini_paths grant to `:enforced true` (naming the enforcer) turns the leg green with proven = its 5 names. The `shared-runtime-enforced` fixture is that end state. Until then, the leg is UNPROVEN, red.

### Implementation (bazel-grok/jolt-clj-body-w4d)

- **`build_proof/package-unit-leg!`**
  - Strict mode is unchanged, so the earlier tests still hold.
  - `:provisional true` (the packaging path) adds `:grant`. It returns `:status :proven|:unproven|:over-grant`, `:ceiling`, `:proven` (= ceiling ∩ grant), `:runtime-excess`, `:grant`, `:grant-excess`, `:runtime-sha256`, and `:observed` (information only).
  - `unproven-line` produces the single red line used by every tool.
- **`build-proof --package`**
  - It still writes caps.proof.edn, provisionally. All other legs package normally.
  - For each leg that does not pass, it prints an `UNPROVEN` or `OVER-GRANT` line, and it **exits 1**.
  - It is red with **UNMAPPED** for any declared target, or any inferred leg, that has no module or runtime in caps.modules.edn.
- **`check-caps-drift`**
  - Fresh re-proof applies the same model, including the shared leg's `:status` on file against the fresh status.
  - In a manifest-only (clean) checkout, it is red for any row whose `:status` is not `:proven`, and for any shared row that has no grant record.
  - It is red with **UNMAPPED** for any target in bazel.vs.edn, or any leg in caps.inferred.edn, that has no module or runtime.
  - It also fixes `norm` for a `../` runtime path at a root.
- **`verify-lock`** (`build-lock verify`, `check-build-lock`): any manifest row whose `:status` is not `:proven` is a problem, reported with the same UNPROVEN/OVER-GRANT line.
- **Fixtures** (`test-fixtures/caps-drift/`):
  - `shared-runtime` (EXPECT-RED): unenforced default grant, UNPROVEN.
  - `shared-runtime-enforced` (GREEN): ceiling 14 > budget 5, enforced grant = budget, proven = the 5.
  - `shared-runtime-wide-grant` (EXPECT-RED): grant adds `wasi:sockets/tcp`, OVER-GRANT.
  - `unmapped` (EXPECT-RED): a declared target with no module, UNMAPPED.
  - Note: `:enforced true` in the fixtures stands in for enforcement. The live miniature stays `:enforced false`.
- **Tests** (build_drift 92/0):
  - `unproven-record-shape` covers status, ceiling 14, the default grant, the 9 `:runtime-excess` names with imports, `:runtime-sha256`, observed, the UNPROVEN line, and verify-lock.
  - `enforced-grant-within-budget-is-green` and `grant-wider-than-budget-is-red`.
  - The existing tests are kept.

### Result (live; logs/enforcement-run.txt)

- //:mini_paths :lpy is **UNPROVEN, red**. The other 7 legs package normally.
- Gate outcomes:
  - build-proof --package: exit 1.
  - build-lock caps: exit 0. The lock mirrors the provisional manifest.
  - build-lock verify: exit 1.
  - check-caps-drift: red at the root, in the tree, and from a clean checkout.
  - check-build-lock: red at the root and in the tree.
- Fixtures:
  - The enforced fixture is GREEN, both in packaging (exit 0) and in check-caps-drift.
  - The wide-grant fixture is OVER-GRANT, red.
  - The unmapped fixture is UNMAPPED, red.
  - (a) and (b) are unchanged and still red.
- Red lines, verbatim:
```
build-proof: UNPROVEN //:mini_paths leg :lpy on shared runtime sha256 739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00: its ceiling (full import reach) exceeds its budget by 9 capabilities: wasi:cli/environment (import wasi_snapshot_preview1/args_get, wasi_snapshot_preview1/args_sizes_get, wasi_snapshot_preview1/environ_get, wasi_snapshot_preview1/environ_sizes_get); wasi:cli/exit (import wasi_snapshot_preview1/proc_exit); wasi:cli/stderr (import wasi_snapshot_preview1/fd_write); wasi:cli/stdin (import wasi_snapshot_preview1/fd_read); wasi:cli/stdout (import wasi_snapshot_preview1/fd_write); wasi:io/poll (import wasi_snapshot_preview1/poll_oneoff, wasi_snapshot_preview1/sched_yield); wasi:random/random (import wasi_snapshot_preview1/random_get); wasi:sockets/tcp (import wasi_snapshot_preview1/sock_accept, wasi_snapshot_preview1/sock_recv, wasi_snapshot_preview1/sock_send, wasi_snapshot_preview1/sock_shutdown); wasi:sockets/udp (import wasi_snapshot_preview1/sock_accept, wasi_snapshot_preview1/sock_recv, wasi_snapshot_preview1/sock_send, wasi_snapshot_preview1/sock_shutdown) — spawn grant ["wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"] not enforced (:enforced false): not a passing leg until the cohost harness (or W6 check-world!/Roots) enforces ceiling ∩ grant ⊆ budget (John 6:04/6:24 PM ET + Coordinator 6:15 PM ET)
build-lock: FAIL …/test-fixtures/build/mini/bazel.lock.edn: UNPROVEN //:mini_paths leg :lpy on shared runtime sha256 739110bc…(same line)
check-caps-drift: RED test-fixtures/build/mini //:mini_paths :lpy: UNPROVEN //:mini_paths leg :lpy on shared runtime sha256 739110bc…(same line)
check-caps-drift: RED /workspace/bazel-vs-impl/lanes/drift-budgets/vs/.: 363 wasm artifacts · 2 caps roots, 9 legs (0 manifest-only) · 5 EXPECT-RED fixture dirs skipped (1 finding(s))
check-build-lock: RED test-fixtures/build/mini: UNPROVEN //:mini_paths leg :lpy …(same line)
check-build-lock: RED .: 1 of 2 lockfiles fail
build-proof: OVER-GRANT //:mini_paths leg :lpy on shared runtime sha256 a372cabcef7fa355f451e9032f3b5eac5f585f62280927096cb55e968b0a5d7c: its spawn grant ["wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams" "wasi:sockets/tcp"] is wider than its budget by ["wasi:sockets/tcp"] — red: the harness may only grant a lib its declared needs (John 6:24 PM ET)
build-proof: FAIL UNMAPPED //:unmapped_lib: no module or runtime for its full-reach proof in caps.modules.edn (nothing runs in VS without its capabilities mapped)
```
- Suites: build_drift 92/0, build_model 51/0, build_proof 24/0, build_engine 135/0, wave2_gate 19/0. Records: stale 0.

**DEFECT against W4-B (reworded; supersedes the 18:17 ET wording):** //:mini_paths :lpy (`claude/bazel-w4-basilisp` @ 733f486577) **needs a spawn grant enforced by the harness (or a narrowed runtime)**.
- Its python.wasm (sha256 739110bc…) has a ceiling of 14. Its budget is 5. The 9 past the budget are recorded as `:runtime-excess`.
- The leg stays UNPROVEN, red, until an enforced grant record exists for it, or until the runtime it ships on is narrowed to fit.
- This is report only. W4-B's lane is untouched.

### Onboarding a new sister runtime

Each runtime must supply all of the following before anything it runs can pass. The gates enforce every item, and a missing one is red, never a soft pass.

1. **A ceiling input.** This is the runtime module, or a per-target module, that `prove-module` can read for its full import reach. It is listed in `caps.modules.edn`: `{label {leg "<module>.wasm"}}`, or for a shared runtime `{label {leg {:runtime "<runtime>.wasm" :observed "<edn>" :grant {…}}}}`.
   - Every import has to map to a capability in `vs.cap`. An unknown import is red.
   - A declared target with no entry is UNMAPPED, and so is an inferred leg with no entry.
2. **An inferred or declared set per leg.** This is the Layer-1 tagger output in `caps.inferred.edn`, or declared `:caps` (for example jank's).
   - Proven ⊆ inferred is the drift rule.
   - A leg with no inferred set is red.
3. **A budget.** This is `:caps` on the target in `bazel.vs.edn`: the lib's declared needs.
   - For a library, going over budget is a compile error, and a library with no budget is a compile error.
   - For a program, the gate is the lockfile.
4. **For a shared runtime, a spawn grant.** This is `:grant {:caps <⊆ budget> :enforced <true only when the cohost harness/W6 enforcement supplies exactly these imports> :enforcer "<name>"}`.
   - With no grant, the default is the budget with `:enforced false`, which is UNPROVEN, red.
   - A grant wider than the budget is OVER-GRANT, red.
5. **Packaging and lockfile.** Run `build-proof --package <root>`, which writes caps.proof.edn. Then run `build-lock caps <root>`. After that, `check-caps-drift` and `check-build-lock` must be GREEN.

## Spawn grant enforced: W4-B's narrowed python.wasm merged and the grant flipped (20:26–20:45 ET, grok box; logs/grant-enforced-run.txt)

**Coordinator, 2026-11-29 8:14 PM ET (verbatim, mailbox ef3fbc8c7d):** "Nothing is pending through me. The ruling IS John's 6:24 PM ruling: build the runtime without those imports, or start it with only the budgeted ones. Your unblock is on 1brc's branch: claude/bazel-w4-basilisp-grant @ 3ce74e7d8d enforces the spawn grant for python.wasm. Merge it into jolt-clj-body-w4d, flip //:mini_paths to :enforced true naming that enforcer, and re-run build-proof --package, check-caps-drift and check-build-lock. Post each line. If the enforcer still lacks a narrowed runtime, report the exact missing import by name."

So the earlier note "Toby's ruling pending through the Coordinator" no longer applies.

**The enforcer, at the pinned commit `claude/bazel-w4-basilisp-grant` @ 3ce74e7d8d (W4-B, 1brc):** it has two layers.
- **44d5965177: instantiation trap.**
  - `lpy_action.sh` together with `lpy-grant/patch_imports.py` and `stubs.wasm` renames the ungranted-only preview1 imports to `lpy_denied_preview1___`, which unreachable stubs satisfy.
  - W4-B measured that this alone cannot start the full-reach python.wasm (739110bc…). wasilibc's constructors call `wasi_snapshot_preview1/environ_sizes_get` (wasi:cli/environment) from `__wasm_call_ctors` before any Python runs.
- **3ce74e7d8d: a narrowed runtime.**
  - The `lpy-narrow` rewriter makes the 14 ungranted imports internal, in-module functions:
    - `environ_*` and `args_*` (bodies in `args_impl.wat`; the real argv/environ arrive through the granted preopen `__lpy_argv`/`__lpy_environ`)
    - `proc_exit`, `random_get`, `sched_yield`
    - `sock_accept`, `sock_recv`, `sock_send`, `sock_shutdown`
    - `fd_read`, `fd_write`, `poll_oneoff`
  - The narrowed `python.narrowed.wasm` has sha256 aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf and 28 preview1 imports. Its ceiling is 4 interfaces, a subset of the 5-name budget.
  - W4-B pinned the blob in `wasm-cpython-pin.edn :narrowed` and did not commit it. The copy on the box (`basilisp-rule/.lpy-cache/python.narrowed.wasm`) has that sha256 exactly.
  - The grant itself is the 5-name budget, unchanged (`docs/bazel-lanes/w4-basilisp/spawn-grant.edn`).
- The narrowing tool is W4-B's Python script. W4-D did not run it; W4-D only proves the resulting blob with `.vs` tools.

**Merge:** `cd32d0696a` merges 3ce74e7d8d into `bazel-grok/jolt-clj-body-w4d` (from dba46001c2), with no conflicts.
- No W4-D source changed.
- Sibling-side files touched by the merge: `.gitignore`, `bazel.vs.edn`, `build/targets.edn` and `toolchain/check-build-gen-fresh.vs`, plus W4-B's lpy-grant/lpy-narrow tools, fixtures, evidence and `test/vs/lpy_narrow_test.vs`.

**Flip:** `b660be3485` changes //:mini_paths :lpy in `test-fixtures/build/mini/caps.modules.edn`.
- `:runtime "out/lpy/python.narrowed.wasm"` (aa68165b…).
- `:grant {:caps <the 5-name budget> :enforced true :enforcer "W4-B claude/bazel-w4-basilisp-grant @ 3ce74e7d8d: lpy-narrow … narrowed python.wasm aa68165b… — ungranted preview1 imports internalized as in-module stubs, absent from the import section — run by lpy_action.sh under the 5-name spawn grant"}`.
- `.gitignore` keeps `test-fixtures/build/mini/out/` ignored, because the merge re-included `test-fixtures/build/`.
- The rehearsal python.wasm (739110bc…) was moved out of `mini/out/`. Its 14-interface ceiling stays on file in W4-B's evidence.
- The census commit adds `caps.proof.edn`, `bazel.lock.edn` and the regenerated `build/proof.edn`. The tree census gains the 7 W4-B wasm files from the merge and `caps-drift/shared-runtime/python-imports.wasm`, with 0 unknown imports.

**Gate lines (verbatim):**
```
build-proof: PACKAGED 8 legs of 8 targets · drift holds on every leg · library budgets hold (program legs: lockfile gate) -> …/test-fixtures/build/mini/caps.proof.edn
  //:mini_paths :lpy proven ["wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types"] headroom ["wasi:io/streams"] [shared runtime aa68165b…: ceiling 4 caps; proven = ceiling ∩ spawn grant ["wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/streams"] (:enforced true); observed ["wasi:clocks/wall-clock" "wasi:filesystem/types" "wasi:io/streams"], information only · PROVEN]
  (exit 0)
build-lock: :caps <- caps.proof.edn (8 targets, 8 legs) -> …/mini/bazel.lock.edn   (exit 0)
build-lock: PASS …/mini/bazel.lock.edn   (exit 0)
check-caps-drift: GREEN test-fixtures/build/mini: 8 legs (0 manifest-only), drift holds, every proven set on file   (exit 0)
check-caps-drift: GREEN …/vs/.: 370 wasm artifacts, all with a proven set on file · 2 caps roots, 9 legs (0 manifest-only), drift holds · 6 EXPECT-RED fixture dirs skipped   (exit 0, after the census)
check-caps-drift: GREEN test-fixtures/build/mini: 8 legs (8 manifest-only), drift holds, every proven set on file   (clean checkout, exit 0)
check-build-lock: PASS test-fixtures/build/mini (8 targets with :caps, 8 legs) · GREEN test-fixtures/build/mini   (exit 0)
check-build-lock: PASS . (0 targets with :caps, 0 legs) · PASS test-fixtures/build/mini (8 targets with :caps, 8 legs) · GREEN .: 2 lockfiles verify · 6 EXPECT-RED fixture dirs skipped   (exit 0)
```
- Before the census, the tree gate was red on the 7 new W4-B wasm files: "wasm artifact with no proven set on file". That is W4-D's census, and it was fixed at the producer.
- Fixtures behave as before: shared-runtime is UNPROVEN, shared-runtime-enforced is GREEN, wide-grant is OVER-GRANT, and unmapped is UNMAPPED.

**Python leg: PROVEN.**
- Ceiling: monotonic-clock, wall-clock, filesystem/preopens, filesystem/types.
- Grant = budget: those four plus io/streams.
- Shipped proven = ceiling ∩ grant = the 4. Headroom is io/streams, because io/streams is proven only by fd_read/fd_write, which are now in-module.
- **There are no missing imports.** No ceiling import falls outside the budgeted set: all 28 imports map to the 4 granted interfaces.
- Note: the narrowed ceiling is already inside the budget, so the leg would be `:proven` even with `:enforced false`. W4-B's own evidence shows this. The `:enforced true` record names the enforcer that guarantees it.
- The pre-narrowing blocker stays recorded: the full-reach 739110bc… cannot start under the strict 5-name grant, because of `wasi_snapshot_preview1/environ_sizes_get` (wasi:cli/environment).

**Suites:** build_drift 92/0, build_model 51/0, build_proof 24/0, build_engine 135/0, wave2_gate 19/0, and lpy_narrow (merged from W4-B) 22/0. Records: stale 0. Gate (d) now holds on the miniature, with every leg's proven set inside its inferred/declared set.

The W4-B defect (spawn grant / narrowed runtime) is **closed** by 3ce74e7d8d.

## Final state (21:00–21:25 ET, grok box; logs/final-run.txt)

John, 8:58 PM ET: "Clean up after yourself. Then finish your work."

### Cleanup (W4-D's own files only)
- **Deleted:**
  - `lanes/drift-budgets/w4a-ro` (960 MB) and `w4b-ro` (960 MB). These were read-only checkouts of 5e55cfc0fe and 733f486577. Both commits are on origin. Checked against each commit with a temporary index: 0 modified files, 0 untracked. Their worktree metadata was already gone after the 18:43 ET mailbox re-clone.
  - `/home/box/w4d-moved/w4c-ro` (959 MB), a checkout of 9d31392f8b on origin. Same check: 0 modified, 0 untracked.
  - `/workspace/scratch-w4d` (29 MB). It held edit scratch, the census before the regen, and the full-reach python.wasm 739110bc… set aside earlier. Nothing referenced it; that runtime's ceiling stays on file in W4-B's evidence, `python.wasm-ceiling.edn`.
  - `lanes/drift-budgets/scratch` (4.4 MB), `w4c-out` (17 MB, rebuildable W4-C tool builds), `w4c-ro.MOVED`, and W4-D's /tmp files.
- **Freed:** about 2.9 GB. `/workspace` went from 77 GB used / 43 GB free to 75 GB / 45 GB.
- **Kept:**
  - `lanes/drift-budgets/tools` (24 MB), the compiled gate tools the runs use.
  - `vs/` (the work worktree).
  - `test-fixtures/build/mini/out/` (gitignored): the built legs and the narrowed runtime copy, 7 MB.
- **None found:** W4-D bazel output bases, caches, or processes. W4-D never ran Bazel.
- **Not touched, outside W4-D:** `/var/tmp/w3a-venue-bazel` (4.2 GB) belongs to this seat's earlier W3-A lane. Its bazel-out is 1.3 GB, under the 2 GB budget; the rest is three read-only trees.
- Both `git status` results are clean: the work branch and the mailbox clone.

### Making the narrowed runtime reproducible
The narrowed python.wasm stays out of git, as W4-B decided. The //:mini_paths entry in `caps.modules.edn` now carries a pin:
`:pin {:sha256 "aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf" :input-sha256 "739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00" :producer "W4-B lpy-narrow (bazel/rules_vs/tools/lpy-narrow/narrow_python_wasm.py IN OUT, claude/bazel-w4-basilisp-grant @ 3ce74e7d8d; pin …wasm-cpython-pin.edn :narrowed) over the box rehearsal python.wasm"}`
- `build_proof/runtime-pin-problem` checks it. If the runtime is missing, `build-proof --package` fails with a message naming the producer, the input sha and the expected sha. A runtime whose digest differs from the pin is red in both `build-proof` and `check-caps-drift`.
- A clean checkout, with no out/, still verifies from the manifest (manifest-only).
- New test: `runtime-pin-names-the-producer`.
- The producer itself, W4-B's narrowing step, was not forked.

### Sibling pins (ls-remote 21:00 ET)
- **W4-A** `claude/bazel-w4-teavm-b` is at 1128747c21. Since 5e55cfc0fe it has changed only REPORT/HANDOFF documents (venue receipt W4A-1). No effect on the leg.
- **W4-B** `claude/bazel-w4-basilisp-grant` is still at 3ce74e7d8d, the merged pin.
- **W4-C** `claude/bazel-w4c-go-jank` is at 4a657d15e7. Since c3606e2cc9 it carries vocabulary corrections 3c163e7d3a: net/http drops `wasi:http/incoming-handler` (an export, never an import tag) and adds `wasi:sockets/udp-create-socket`.
  - The miniature's :glojure inferred set was updated to match W4-C's evidence `gate-c-miniprobe.txt` (inferred 21).
  - That set is taken from W4-C's committed evidence at the tip, not re-derived by W4-D.
  - The proven set (14) is unchanged and still ⊆ inferred.

### Final gate lines (after cleanup)
```
build-proof: PACKAGED 8 legs of 8 targets · drift holds on every leg · library budgets hold (program legs: lockfile gate)   (exit 0; :lpy ceiling 4 ∩ grant 5 = 4, :enforced true, PROVEN)
build-lock: :caps <- caps.proof.edn (8 targets, 8 legs) · build-lock: PASS …/mini/bazel.lock.edn
check-caps-drift: GREEN test-fixtures/build/mini: 8 legs (0 manifest-only), drift holds, every proven set on file
check-caps-drift: GREEN …/vs/.: 370 wasm artifacts, all with a proven set on file · 2 caps roots, 9 legs (0 manifest-only), drift holds · 6 EXPECT-RED fixture dirs skipped
check-caps-drift: GREEN test-fixtures/build/mini: 8 legs (8 manifest-only), drift holds, every proven set on file   (clean checkout)
check-build-lock: GREEN test-fixtures/build/mini · check-build-lock: GREEN .: 2 lockfiles verify · 6 EXPECT-RED fixture dirs skipped
build-proof: FAIL missing runtime out/lpy/python.narrowed.wasm of //:mini_paths leg :lpy (not in git) — produce it with W4-B lpy-narrow (…3ce74e7d8d…) from input sha256 739110bc…; expected sha256 aa68165b…   (runtime removed on purpose)
(a) build-proof: FAIL drift: //fx:doctored leg :vs proves wasi:http/outgoing-handler (import wasi:http/outgoing-handler@0.2.0/handle) outside its inferred set — proven ⊄ inferred
(b) build-proof: FAIL build-model: compile error: library //fx:lib leg :vs infers wasi:sockets/tcp outside its declared :caps budget ["wasi:cli/stdout"] — D2: a library over budget is a hard compile error
(b) build-lock: FAIL …/program-lock/bazel.lock.edn: D2 program gate: //fx:prog leg :vs :caps widens past its declared budget with wasi:sockets/tcp
fixtures: shared-runtime UNPROVEN (red) · shared-runtime-enforced GREEN · shared-runtime-wide-grant OVER-GRANT (red) · unmapped UNMAPPED (red)
```
Suites: build_drift 98/0, build_proof 24/0, build_model 51/0, build_engine 135/0, wave2_gate 19/0, lpy_narrow 22/0. Records: stale 0, doubled 0.

### Brief items 1–5 and gates (a)–(d): all done on the box
1. Drift rule in packaging: **done**.
2. D2 at both points: **done**. Library: hard error at analysis plus a recheck at Layer 2. Program: the lockfile gate.
3. `check-caps-drift` and `check-build-lock` as live `.vs` tools: **done**. gate-battery was not extended.
4. Lockfile `:caps` for the miniature, written by `build-lock caps`: **done**.
5. Negative fixtures (a), (b) and (c), asserted in the suite: **done**. Also added: shared-runtime, enforced, wide-grant and unmapped.

**GATE (a)–(d): DONE (box).** (d) holds on the un-doctored miniature over all 8 legs: vs ×3, teavm, lpy, glojure, jank ×2.

### C1–C10 final
| # | Final status |
|---|---|
| C1 drift rule | **Done** (conforms). The wit-diff on component binaries is deferred to capability-plan Phase 4/§5.3, outside the lane. |
| C2 library with no budget | **Done** (fixed: `:build-model/no-budget`). |
| C3 library vs program mode | **Done** for the build side (`:rule`-derived program). `:vs/library` ns meta is **deferred**: it needs the Phase-3 ns-form reader (analyzer, off-limits). |
| C4 where a budget is declared | **Deferred, with reason.** Bazel §3.1 per-sister `:caps` governs. The ns `(ns x {:caps …})` fallback for the :vs leg waits for Phase 3 (analyzer). |
| C5 error witness | **Deferred, with reason.** Var-level `:caps-path` needs the Phase-3 tagger. Target, leg, capability and import are named today. |
| C6 core budget `#{}` | **Done** mechanically. Rollout to `vs.core` is Phase 3. |
| C7 program lockfile shape | **Done** for the world/`:caps` and grant parts. The spawn grant is now modeled per shared-runtime leg: `:grant {:caps :enforced :enforcer}`. `:facets` and `:exports` are **deferred**: §6 grant side, and the §5.1 synthesizer. |
| C8 gate/tool names | **Done** (the Bazel plan's names). `vs caps check` (Phase 4) can call `verify-lock` later. |
| C9 capability naming | **Done** (conforms, 35 = 35). |
| C10 IMPL-PLAN diff | **No action needed.** |

### Remaining for J (through Toby; draft not filed)
- **Venue run of the standing battery.** `lanes/drift-budgets/JOB-DRAFT-W4D-gate-battery.md` has been re-pinned to the final tip and now includes the narrowed-runtime staging step. It is **not filed**; John or the coordinator routes it.
- **For the coordinator:** W4-C's :glojure set was refreshed from W4-C's own evidence, not re-derived here.
- **For the coordinator:** a decision on `/var/tmp/w3a-venue-bazel` (W3-A, 4.2 GB). It is not W4-D's, so W4-D left it alone.
