# W3-C — rules_vs core — GATE REPORT

**Gate (IMPL-PLAN §5, Wave 3, W3-C):** the miniature's VS leg builds under Bazel; worker reuse is proven (the second
build is a worker hit, with no session restart); and the key-equality proof holds: engine A, engine B and the
generator's key table give identical action keys for every miniature target.

**Status: GREEN.** Formal declaration: the WAVE 3 GATE (W3-C leg) IS GREEN. Nothing is missing for W3-C.
The box clauses below were re-proven on the box at fc0d85ef. The venue clauses from W3C-2 on J (Toby, d8df138f;
Coordinator 1:24/1:33 PM ET) remain, cited under docs/evidence/venue-w3/. W3C-3 re-ran the venue half in the
converged miniature shape and PASSed clean on J (Coordinator 3:52 PM ET) at pin
bazel-grok/compiled-hosts-rules-vs `93460877b572e5cef03ea510b9ca0911010050b8`.

| Clause | Box evidence (no Bazel) | Venue evidence (J, W3C-2 @ d8df138f) |
|---|---|---|
| VS leg builds | rvs.rule (defs.bzl's arguments) → worker.vs → 5 outputs per target, 3 targets; action_test 39/39 | exec1a.json: 1 `VsLibrary` spawn (`"runner": "worker"`); exec1b.json: 2 `VsLibrary` spawns (worker); bin/ holds all 15 outputs |
| worker reuse, no restart | evidence/w3c-gate-box/worker-run.log: 7 requests (one of them bad JSON) in 1 pid, start time constant, `vs-worker@216320075 req#1…#7` | W3C-2: workers.txt ONE `multiplex-worker-1-VsLibrary.log`; build1a req#1, build1b req#2 and #3, same stamp (Coordinator 1:24). Confirmed on W3C-3: `vs-worker@140811034` req#1/#2/#3, same stamp, workers.txt one multiplex-worker-1-VsLibrary.log (Coordinator 3:52 PM ET) |
| second build all hits | (Bazel-only clause) | W3C-2: exec2.json 0 bytes, 0 actions. Confirmed on W3C-3: build2 0 actions executed (exec2.json 0 bytes; the single logged action is Bazel-internal) — second build all hits (Coordinator 3:52 PM ET) |
| three-way key equality | evidence/w3c-gate-box/harness.log: 7 sources (spec, engine-a box, engine-b = ds-lanes 7848c9431a, engine-b-own, generator, generator-table = W3-B keys.edn @65f0138a, venue-j) → "equal 3 · differ 0 · three-way PROVEN", exit 0 | W3C-2: bin/*.vs.key.edn as the venue-j column, equal; ds-table-sha.txt OK. Confirmed on W3C-3: harness three-way PROVEN, exit 0, 6 sources equal (spec, engine-a, engine-b, engine-b-own, generator, generator-table) on all three keys; ds-table-sha.txt OK (Coordinator 3:52 PM ET) |

Keys: mini.core `685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379` · mini.app
`4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970` · mini.unused
`afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b`.

### The deliverables

| Deliverable | Where | Proof |
|---|---|---|
| The rule | vs/defs.bzl `vs_library`, vs/providers.bzl `VsInfo`. Guest copies (the J /vs1-cwd fix), --src-path, no-sandbox, and now --dep-caps (dep caps.edn as leaf facts) with output group `vs_caps` | buildifier check/lint clean; venue W3C-2; rvs.rule mirrors its argument construction (action_test `the-rule-args`) |
| The worker | tools/worker.vs (process + protocol loop) over tools/rvs/action.vs (run-action, handle-line) | action_test: protocol step, singleplex/multiplex ids, sandboxDir; negatives: bad JSON, non-object, missing flags, no --src, a --src-path count mismatch, a missing input naming the symlink-escape cause, a bad dep caps manifest |
| The tagger (VS Layer 1, §3.6) | tools/rvs/tagger.vs + table tools/rvs/tags_vs.vs | tagger_test 209/209: every table value is a vs.cap registry name or a build-proof frame family; requires/aliases/refers/imports; Java statics and JS interop; every reader-conditional branch; the manifest shape; negatives: a doctored table, unreadable source, bad leaf facts |
| caps.edn (§3.7) | written by every action: `:caps/status :layer1`, per-ns `{:vs {:inferred :proven #{} :evidence}}`, `:leaf-facts` {dep-label aggregate-world}, `:aggregate-world`, `:analyzers {:layer1 {:id "rvs.tagger" :table-digest …} :layer2 nil}` | action_test `leaf-facts-flow`: a dep's stdout capability reaches the consumer's aggregate world, and the consumer's key is unchanged |
| @deps bridge | tools/deps_render.vs over tools/rvs/deps.vs; vs/deps.bzl | deps_test 20/20: Maven-only, sorted, the dependents edge, byte-stable under reordering, nothing machine-local; negatives: a missing jar fails at once (a laziness defect found and fixed here), an empty basis |
| Key-equality harness | tools/key_harness.vs over tools/rvs/harness.vs | harness_test 21/21: the converged spec keys, verdicts, the PROVEN rule; negatives: a doctored key (differ, exit 1), an absent engine (OWED), a partial engine |
| Determinism harness (§4.1/§4.3) | tools/determinism.vs over tools/rvs/determinism.vs | below |
| Fixtures | test/fixtures/ (the miniature's targets.edn, a pinned tree_sha.txt, a cut-down tools.deps basis with 3 fake jars); examples/miniature (W3-B's output, verbatim @65f0138a) | used by every suite |
| Tests | test/*.vs: 5 files | `VS-TEST: files=5 pass=5 fail=0 walled=0`, 297 assertions (evidence/w3c-gate-box/test.log) |

**Determinism (evidence/w3c-gate-box/determinism.log):** each process runs every target's action in each of the 3
valid topological orders, plus one pass through the worker protocol, each into its own output base, and records the
sha256 of all 15 outputs by relative path plus the 3 keys.
- Within one process, all 4 passes are byte-identical.
- Across 3 separate processes on 3 different output bases, the tables are byte-identical: table-sha256
  `6f3d7444c01b4f56d63e3e5cc571764dab456d2707177c729ad527fe18182a74` × 3, and a fourth process ran the check:
  "PASS 3 tables from separate processes byte-identical".
- W1-B's `check-action-key-determinism` needs vs.host's :proc family, which `bin/vs run` doesn't serve ("no host
  serves op family :proc", measured). The cross-process half is therefore run as separate `determinism.vs run`
  processes and one `determinism.vs check`, the same emit-then-diff shape.

**Run the suite:** `VS_ENGINE=wasmtime VS_LIB_ROOTS=$PWD/bazel/rules_vs/tools VS_TEST_DIR=bazel/rules_vs/test bin/vs test -v --jobs 3`
from the valuescript root, about 95 s on this box. Tests write only under `scratch-w3c/rvs-test/`.

**W3C-3 venue numbers** (JOB W3C-3 PASS, clean as filed — Coordinator reply 2026-11-29 3:52 PM ET), run on J under
John's 3:45 PM ET go-ahead, staged at bazel-grok/compiled-hosts-rules-vs `93460877b572e5cef03ea510b9ca0911010050b8`
(ls-remote verified; HEAD re-verified at launch). Every filed step exit 0.
- WALL-SEC 34. LOAD-START 0.64 0.31 0.17 → LOAD-END 1.22 0.50 0.24.
- gen-manifest 3 × OK (generator output unedited); query lists the 3 vs_library rules `//bazel/gen/src/mini:mini.{app,core,unused}`.
- build1a: 1 VsLibrary action, `vs-worker@140811034` req#1 mini.core `685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379`.
- build1b: req#2 mini.app `4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970` and req#3 mini.unused `afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b`, same worker stamp (reuse across builds; workers.txt: one `multiplex-worker-1-VsLibrary.log`).
- build2: 0 actions executed (exec2.json 0 bytes; the single logged action is Bazel-internal) — second build all hits.
- ds-table-sha.txt: OK. harness.log: three-way PROVEN, exit 0, 6 sources equal (spec, engine-a, engine-b, engine-b-own, generator, generator-table) on all three keys.
- The converged miniature shape therefore passes the full W3-C gate on the venue. Evidence on J at `/home/john/j/w3c3-gate/bazel/rules_vs/docs/evidence/venue-w3c3/` (checkout left in place, nothing committed back from the venue tree).

**Records:** new namespaces only (rvs.*, test namespaces), so there are no records. Nothing in src/, core, the
analyzer, the kernel, scripts/vs-wasm-leg or the records format was touched.

**Known limits, stated plainly:**
- The Layer-1 tagger is name-based. A local that shadows a tagged clojure.core name is over-tagged, never under-tagged.
- `:proven` stays #{}, because the VS leg artifact is still the stub. Layer 2 (build-proof over a real wasm leg) and
  the drift check are W4-D's.
- The executor digest in artifact.edn hashes worker.vs only, not the rvs/*.vs libraries. It is not a key input.

---

# History (earlier updates, newest first)

## Update 2026-11-29 16:52 ET — W3C-3 PASS numbers folded in (close-out follow-up)

JOB W3C-3 PASSed clean on J (Coordinator 3:52 PM ET) at pin 93460877b572e5cef03ea510b9ca0911010050b8. WALL-SEC 34.
build1a was 1 action (`vs-worker@140811034` req#1 mini.core 685f3ee9…); build1b ran req#2 (mini.app 4df24fa7…) and
req#3 (mini.unused afce5592…) on the same worker stamp; build2 was 0 actions; three-way PROVEN across 6 sources.
The front of this report now carries those numbers. Formal declaration: the WAVE 3 GATE (W3-C leg) IS GREEN.

## Update 2026-11-29 ~14:00 ET — miniature convergence (close-out item 3): W3-B's generator output used unedited

**W3C-2 passed on J** at d8df138f (Toby's commit: worker reuse across builds, build2 0 actions, three-way PROVEN
across 5 sources). This change sits on top of it and doesn't touch rules_vs or the worker.
- **Re-copied:** `examples/miniature/bazel/gen/` is now `claude/bazel-w3-starlark @65f0138a` `test/fixtures/build/mini/bazel/gen/`
  verbatim, including `keys.edn` (the key table that was missing before). The diff against the generator's tree is 0 bytes,
  and gen.manifest checks 3 × OK (`evidence/w3-miniature-shape/gen-diff.txt`). The only content change from our old copy
  is the load line: `@rules_vs//vs:defs.bzl` became `//bazel/rules_vs/vs:defs.bzl`.
- **Shape: the workspace root is the MINIATURE PROJECT ROOT** (`examples/miniature`, its own module). It is not the
  valuescript checkout root. `//bazel/rules_vs` resolves inside that module.
  - **Why not the checkout root:** the generated BUILD names its sources `//:src/mini/{app.vs,core.cljc,unused.vs}`,
    and the generator's labels (keys.edn, the harness) are `//src/mini:*`. Both mean that `//:` is the generator's
    project root, test/fixtures/build/mini. At the valuescript root, `//:src/mini/*` doesn't exist (the files are at
    `test/fixtures/build/mini/src/mini/`), and the package would be `//test-fixtures/build/mini/bazel/gen/src/mini`.
    Making that work means editing generator output, which the freshness gate forbids. It would also need a root
    MODULE.bazel; integration (9f2bdd2a) has none, and adding one makes the whole repo a Bazel workspace, which is a
    cross-lane decision this item doesn't need.
  - So the coordinator's "the gate workspace is the checkout root" holds when read as the miniature checkout's root
    (the generator's `//:`). In that sense no label move was needed.
  - **How //bazel/rules_vs resolves:** a two-file re-export package, `examples/miniature/bazel/rules_vs/vs/`
    (BUILD.bazel with `exports_files(["defs.bzl"])`, plus defs.bzl). defs.bzl loads `@rules_vs//vs:defs.bzl` and
    `providers.bzl` and re-exports `vs_library` and `VsInfo`. Because the real defs.bzl is still loaded inside
    @rules_vs, its `Label("//tools:worker.vs")`, `Label("//tools:worker_srcs")` and `Label("@vs//…")` defaults keep
    resolving in rules_vs. So the //tools labels need no change.
  - Rejected alternatives:
    - A symlink `bazel/rules_vs -> ../../..` would create a cycle: the @vs tree glob and `//...` would hit infinite
      symlink expansion.
    - Loading rules_vs's defs.bzl as a main-repo file would turn `//tools` into the miniature's own //tools, which
      doesn't exist.
- **Box proofs (no Bazel):**
  - buildifier `-mode=check -lint=warn` is clean on every non-generated .bzl/BUILD/MODULE file under bazel/rules_vs,
    shim included.
  - Static label check: every file the generated load and srcs name exists from the miniature root.
  - The emulated persistent worker handled 6 requests in one pid with the same keys.
  - The harness had 6 sources (spec, engine-a, engine-b = ds-lanes 7848c9431a, engine-b-own, generator, and the new
    generator-table = the committed keys.edn). Result: "equal 3 · differ 0 · three-way PROVEN", exit 0
    (`evidence/w3-miniature-shape/`).
- **Job:** W3C-3 re-runs the gate in this shape. The old session draft is renumbered W3C-4.


## Update 2026-11-29 ~13:10 ET — the J build-step failure "src/mini/core.cljc (No such file or directory)": FIXED

**Root cause (re-derived on the box, discriminator below):** a WASI preopen *symlink escape*, not the /vs1-cwd
mount by itself. Bazel stages every source input in the execroot as a symlink into the workspace (or into an
external repo). The worker is a wasm guest whose only filesystem is the preopened working directory. WASI won't
follow a symlink whose target leaves the preopen, so `slurp "src/mini/core.cljc"` reads as missing.
**Discriminator:** the unfixed worker, run with real files under the same remapped mounts, reads fine. That held under
raw wasmtime with `--dir tools::/ --dir execroot::/vs1-cwd`, and under `bin/vs run`. Make src/mini a symlink to an
absolute path (the way Bazel stages it) and both give exactly J's error.

**Fix (defs.bzl + worker.vs, nothing in scripts/vs-wasm-leg):**
- `vs_library` hands the guest **real-file copies** under bazel-out. They are made with `ctx.actions.expand_template`
  and no substitutions, which is Bazel's own byte copy (no shell, no tool). The copies are of each src, the
  worker.vs tool-src digest input, and the pin file, and they live at `<name>.vs_inputs/<short_path>`.
- It passes `--src <copy> --src-path <short_path>`. The worker keys `:cmd ["vs-leg" <src-path>]` and the artifact
  `:srcs` on the logical path, so **the keys don't change**.
- It adds `no-sandbox` to the execution requirements, because a sandbox would re-symlink the inputs. The worker
  strategy is unsandboxed already. Multiplex sandboxing (sandboxDir) would hand the guest symlinks again, so it is
  not supported for this rule. The worker still re-roots sandboxDir paths, and with real files it works as before.
- worker.vs: `--src-path` is accepted (multi, in --src order) and falls back to --src with the --project-root strip.
  An input that fails to read now names the symlink-escape cause.
- emulate_rule.vs passes --src-path the same way.

**Before/after (box, Bazel-shaped execroot, `bin/vs run external/rules_vs+/tools/worker.vs`; evidence/w3-vs1cwd/):**
- BEFORE (18af9626 arg shape, symlinked input):
  `ERROR src/mini/core.cljc (No such file or directory) [input src/mini/core.cljc: a symlinked input whose target leaves the guest's preopen reads as missing]`, exit 1. This shows in both one-shot and persistent runs.
- AFTER (real-file copy and --src-path): `//src/mini:mini.core key=685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379`, exit 0.
- Persistent worker: 7 requests in one process (pid 1279418, starttime constant). Request 1 is the before shape and
  gives the error. Requests 2–7 are core/unused/app twice: core 685f3ee9…, unused afce5592…, app 4df24fa7…, the same
  both rounds. The worker exited on stdin close.
- Harness (`evidence/w3-vs1cwd/harness.log`): engine-a = that execroot run; engine-b = ds-lanes' table at
  7848c9431a, sha256 15825d86…fd1b; plus engine-b-own and the generator.
  Result: "equal 3 · differ 0 · three-way PROVEN", exit 0.
- The W3C-2 pin is updated to 7848c9431a and 15825d86…. No label move is needed (coordinator 12:45: the gate
  workspace is the checkout root).
- Still to be shown on the venue: under real Bazel, that expand_template keeps the bytes (it should, since there are
  no substitutions). The unit digests in harness.log would catch it if it didn't.


## Update 2026-11-29 ~11:45 ET — WAVE 3 (John 11:24 ET "wave 3 is ready for impl"; Coordinator 11:45 AM ET)

**Gate (IMPL-PLAN §5, W3-C row):** "Miniature's VS leg builds under Bazel; worker reuse proven (second build = worker
hit, no session restart); key-equality proof: engine A, engine B, and the generator's key table produce identical action
keys for every miniature target." — **NOT DONE**: the three-way equality passes on the box with engine A EMULATED (the
worker fed vs_library's exact requests); the Bazel half needs the venue (JOB W3C-2), and the venue's Bazel install (W3-A)
is still queued.

**Base.** Integration moved e26387fb → **9f2bdd2a26** (Wave 2: W2-A CAS, W2-B engine, W2-C session + REPL build). Merged
into the lane branch (merge commit, not a rebase: the branch was already pushed and is never force-pushed).

**Key-input map — converged, re-derived from the tree (not from lane reports).** Engine B as landed
(src/vs/toolchain/repl_build.vs + src/vs/build_engine.vs key-inputs @9f2bdd2a) keys a VS-leg unit as
`{:rule :vs.build/vs-leg-1 :tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"} :cmd ["vs-leg" <project-relative src>]
:env {} :inputs <direct dep unit digests + own> :sister :vs :unit :ns :grant nil}`, unit digest
`bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [bytes-digest <source>]}`. rules_vs now builds exactly that map
(rvs.spec-keys/vs-leg-key-input, used by worker.vs and gen_keys.vs). Open questions answered by convergence: Q1 :unit =
kind keyword; Q2 :rule = one versioned keyword; Q3 :inputs = direct deps + own; Q5 :cmd = ["vs-leg" path] with the
PROJECT-relative path (Bazel: the source's path in the main repo; the worker's `--project-root` strips a prefix in box
emulation); Q6 :tool = the leg definition, not the executor's bytes (worker.vs's digest moved to the manifest's
`:executor`, a semantic change bumps vs-leg-1 in both engines); Q8 :env {} (VS_ENGINE is an executor setting), :grant nil,
:sister :vs. The prep-era spec choices (DESIGN §6) are superseded.

**The three columns** (box, VS_ENGINE=wasmtime, wasmtime 45.0.1, tree = lane branch on 9f2bdd2a; evidence/w3/):
- engine B — `tools/engine_b_keys.vs`: runs vs.toolchain.repl-build open!/build! (:exec :read, fresh tier-2 CAS) over
  test/fixtures/build/mini and reads the engine's own action-log keys. 3 units, 3 built, 100 s. (engine-b-run.log)
- generator — `tools/gen_keys.vs`: W1-C build-gen's model of the miniature (the targets W3-B's build-starlark renders)
  keyed directly with build-keys, no engine graph. 3 VS targets, 64 s. SEAM: W3-B emits no key table at 332cde5f.
- engine A — worker.vs fed the 3 requests vs_library sends (emulate_rule.vs over build/targets.edn), then the same 3 again:
  6 responses, ONE pid 310242 (starttime 12400196 after every response), stamp vs-worker@115890493 req#1..6, exit 0.
  (worker-run.log)
- harness (`harness-real.log`): `targets 3 · present [spec engine-a engine-b generator] · equal 3 · differ 0 ·
  three-way PROVEN`, exit 0 — mini.app 4df24fa7…, mini.core 685f3ee9…, mini.unused afce5592…. Negative
  (`harness-doctored.log`, generator's mini.core key doctored): `differ 1 · three-way OWED`, exit 1.

**The miniature as a Bazel workspace** — `examples/miniature/`: `src` → `../../../../test-fixtures/build/mini/src`
(symlink, one copy of the sources), `bazel/gen/` = W3-B's build-starlark output for the miniature, verbatim (run from
claude/bazel-w3-starlark @332cde5f's two files in an untracked scratch dir, 94 s; gen.manifest kept; buildifier would
reorder its attrs — left verbatim so W3-B's --check stays FRESH), root BUILD exports the three sources, `build/targets.edn`
= build-gen's rendering. `vs_library` maps a `bazel/gen/<pkg>` label back to the generator's `//<pkg>:<name>`.

**rules_java:** no pin on integration @9f2bdd2a or any W3 branch (git grep) — 8.6.1 placeholder kept.
**ds-lanes' engine-B table** (claude/bazel-w3-engineb-keys @de882756, test/vs/build/ENGINE-B-key-table.edn, sha256 4ee6762c…f25c, verified 11:42 ET): its :keys map is byte-identical to engine_b_keys.vs's; its :rows :inputs equal the worker's unit digests. Harness with both (evidence/w3/harness-ds-lanes.log): 5 sources equal 3/3, three-way PROVEN, exit 0. W3C-2 now consumes it (committed copy, sha256-checked) with engine_b_keys.vs as cross-check.
**JOB W3C-1** never ran (no venue Bazel yet; nothing under evidence/venue on any branch, no reply). Superseded by **W3C-2**
(the gate job, JOB-REQUESTS.md). The old examples/mini fixture keeps the @deps bridge; its proto-era emu keys predate the
convergence and are history.

## Update 2026-11-29 ~07:35 ET — monorepo layout (John, 07:22 ET: "I don't want a separate repo… monorepo")

**Layout chosen.** rules_vs is a top-level package dir `bazel/rules_vs/` in johnmn3/valuescript (lane branch
`bazel-grok/compiled-hosts-rules-vs`, on integration e26387fb). `bazel/` because IMPL-PLAN §3.5 already parks the
generated Bazel tree under `bazel/gen/`; the root stays uncluttered.
```
bazel/rules_vs/
  MODULE.bazel  BUILD.bazel  .bazelignore (examples, docs)
  vs/       defs.bzl (vs_library)  providers.bzl (VsInfo)  deps.bzl (@deps)  extensions.bzl (@vs)  BUILD.bazel
  tools/    worker.vs  emulate_rule.vs  key_harness.vs  deps_render.vs  encoding_probe.vs  rvs/*.vs  BUILD.bazel
  examples/mini/   the fixture: its own MODULE.bazel (local_path_override ../.., vs.tree(path = "../../../..")),
                   src/** (W3-B generator BUILDs, buildifier-formatted), build/deps/** (rendered lock), deps.edn
  docs/     REPORT.md  DESIGN.md  JOB-REQUESTS.md  evidence/ (this round) + evidence/history/ (proto-era logs)
```
**No root MODULE.bazel.** The W0/W1 layout on integration has none (no MODULE.bazel/BUILD/WORKSPACE/.bazelrc
anywhere in the tree), so the module is self-contained in the package, the rules_go/rules_python way: the package is
a Bzlmod module; the example is a nested workspace reaching it by `local_path_override`; `.bazelignore` keeps the
nested workspace and docs out of rules_vs's own package graph. A root module can adopt it later with one
`bazel_dep` + `local_path_override(path = "bazel/rules_vs")`, no file moves.
**build-keys from the tree.** The worker requires `vs.toolchain.build-keys` from the checkout's `src/` (blob
45b08ef4); no vendored copy. In the monorepo `@vs` IS the checkout rules_vs sits in: `vs.tree(path=...)` now takes a
path relative to the Bazel workspace root (`--repo_env=VS_TREE=<abs>` still overrides), so the venue stages one sha.
**Records.** No file under `src/`, `records/` or the records format is touched; the rvs.* namespaces live in
`bazel/rules_vs/tools/` and carry no records (W0-B ruling). records.vs was not run this round.

**Re-proofs from the new layout** (box, VS_ENGINE=wasmtime, wasmtime 45.0.1, no Bazel):
- Worker reuse — `evidence/worker-pid-run-monorepo.log`: cwd `bazel/rules_vs`, `../../bin/vs run tools/worker.vs
  --persistent_worker`, 8 requests → 8 responses from ONE pid 2653351 (vs-embed, starttime 10929692 after every
  response), one stamp `vs-worker@114674987`, req#1..8; exited on stdin EOF. Requests 1–5 = the fixture (exitCode 0;
  unit digests unchanged 5/5 vs the proto-era runs; keys new because worker.vs's text changed — the tool digest is a
  key input). 6–8 = hardening probes (below).
- Deps render — `evidence/deps-render-monorepo.log`: `4 artifacts (2 direct)`, maven.lock.edn sha256 acb42835…,
  all three files byte-identical to `examples/mini/build/deps/`. Exit 0.
- Harness — `evidence/harness-compile-check-monorepo.log`: `key_harness.vs --check` (new: load-only mode) → exit 0,
  38 s. No tables read, no keys compared (coordinator: "no key-equality work yet").
- buildifier 8.x `-mode=check -r bazel/rules_vs` clean (lint=warn leaves one warning on the generator's
  `deps_bridge.bzl` — no module docstring; it is W3-B's "do not edit" output, left as is).
- No macro-image link / byform / records.py process seen during any run.

**Hardening for W3C-1** (what the venue run will exercise):
- `defs.bzl`: `use_default_shell_env = True` (HOME for the launcher cache, PATH for wasmtime/cc; the declared env
  `VS_ENGINE=wasmtime` overrides and stays the only env in the key); `--sister-version-file @vs//:tree_sha.txt` input.
- `extensions.bzl`: relative tree path resolved against `rctx.workspace_root`; fails fast if `<tree>/bin/vs` is
  missing; writes `tree_sha.txt` (`git rev-parse HEAD`, else `unpinned`); glob excludes `**/bazel-*/**`.
- `worker.vs`: honours `sandboxDir` (multiplex sandboxing) — reads/writes re-rooted, but the key, unit and manifests
  keep the exec-root paths: probe req#7 (sandboxDir) gave key 25b2d720… = req#1's, artifact.edn byte-identical. A
  non-JSON line answers `exitCode 1` (req#6) and the worker lives; missing flags answer `ERROR missing flags
  ["--label"]` (req#8) instead of an NPE. `:sister :version` in artifact.edn is now the tree sha (was the hardcoded
  "db4f8f98"): `e26387fb2e9c…`. One-shot (non-worker) mode returns exit 1 + ERROR line on any throw.
- Fixture: `//:deps_probe` filegroup over the 4 `@deps` java_imports, so W3C-1 exercises the http_jar fetch and its
  sha256 pins; `.gitignore` for the fixture's `bazel-*` symlinks.
- W3C-1 adds a warm-up (`bin/vs run … key_harness.vs --check`) before Bazel: bin/vs builds `src/term/hosts/c/vs-embed`
  inside the tree on first use, and that path is in the `@vs//:vs_tree` input glob — building it mid-build would
  change an input under Bazel.

Remaining to the Wave 3 gate: unchanged (below), with paths now under `bazel/rules_vs/`.

## Update 2026-11-29 ~07:20 ET — Wave 1 green; replay onto integration STOPPED at the push

- **Integration tip:** `claude/zealous-lamport-t99phl` @ **e26387fb2e9cc450edfaaaa1446d4b8f68239c05** (ls-remote). It
  merges W1-B fa9ac424 plus W1-A, W1-C and W0. Its `src/vs/toolchain/build_keys.vs` is blob 45b08ef4, the same as
  the lane's verbatim copy, so the copy is deleted and build-keys now resolves from the tree.
- **Fetch problem:** `git fetch origin claude/zealous-lamport-t99phl:refs/peek/integration` in `vs/` failed
  twice the same way (`error: Could not read 430976030fa6…` / `fatal: pack has 11 unresolved deltas` /
  `fatal: fetch-pack: invalid index-pack output`). The depth-1 clone has lost its `.git/shallow` marker, so git
  treats missing parents as corrupt. I didn't retry it. I made a fresh clone instead:
  `vs-int/` (single-branch, depth 50, @ e26387fb).
- **Push: NOT DONE, by the plan.** IMPL-PLAN §2.2 puts rules_vs in `~/src/rules_vs/ (new repo)`. §3.5 says "in its
  own repo". §6 says "Wave 3's rules_vs is a separate repo — its landing route is John's call at Wave 3 start".
  The W3-C brief says keep the Starlark and worker out of the valuescript tree except where §2 names a file. No
  W3-C lane branch is named anywhere (brief, plan, README). That is the "different repo home" case, so I stopped
  before pushing anything into johnmn3/valuescript. **W3C-1 is therefore not filed**: JOB-QUEUE.md requires a
  pushed, ls-remote-verified sha.
- **Local re-proofs on the integration tree** (`VS_ENGINE=wasmtime vs-int/bin/vs run …`, proto at 07:1x ET):
  - worker reuse (`evidence/worker-pid-run-integration.log`): 5 requests got 5 responses with exitCode 0, from
    pid 2430209 (vs-embed, starttime 10843603, the same after responses 1, 2 and 5), one stamp `vs-worker@32742884`,
    req#1..5; 25 outputs written. Unit digests are unchanged (5/5). Keys are new because the worker.vs text changed.
  - deps render (`evidence/deps-render-integration.log`): `4 artifacts (2 direct)`, maven.lock.edn sha256
    acb42835…, and all three files byte-identical to the checked-in render. Exit 0.
  - key harness: build check only, per the coordinator ("no key-equality work yet"). It compiles and runs, exit 0.
    No tables were compared.
- **rules_java:** no pin on integration. 8.6.1 stays a placeholder for W3-A.
- **Job numbering:** JOB-QUEUE.md (toby/bazel-plan, still 5334ddf6) defines no job numbers. The lane name W3C-1
  is kept.


## Update 2026-11-29 ~05:45 ET — engine A on W1-B's real vs.toolchain.build-keys

Coordinator approved this step at 23:13 ET. Light, local, no Bazel.

- **Which path:** I **loaded the real namespace**; nothing was ported. `claude/bazel-w1-keys` re-checked by
  ls-remote: still fa9ac42491cf. I fetched it into `vs/` as `refs/peek/w1-keys`; the checkout stays at db4f8f98 and
  the clone is not shallow. build-keys' require chain is `vs.toolchain.sha256` only, with no defmacro. It sits in
  `proto/rules_vs/tools/vs/toolchain/build_keys.vs` as a **verbatim** copy: `git hash-object` = blob 45b08ef4 = the
  branch's blob (see PROVENANCE beside it). It's there because the worker program's own directory is the first
  source root. The macro_image_link route was **not** taken: I watched my own session for byform-link on every run.
  The first watchdog run fired on the **cas lane's** link (cwd `lanes/cas/work`, started 05:41 ET), not mine. I
  killed only my own session, made the watchdog session-scoped, and re-ran cleanly.
- **Engine A:** worker.vs hashes rvs.spec-keys' input maps with `bk/unit-digest` / `bk/action-key`; its manifests use
  `bk/canonical-edn`. Reuse re-proven: `evidence/worker-pid-run-w1keys.log` shows 5 requests and 5 responses with
  exitCode 0, pid 1660963 (vs-embed, starttime 10313593, the same after responses 1, 2 and 5), and one stamp
  `vs-worker@26599135` with req#1..5.
- **Harness, real** (`evidence/harness-w1keys-run1-real.log`): `targets 5 · present [spec engine-a] · absent
  [engine-b generator] · equal 0 · partial 5 · differ 0 · missing 0 · three-way OWED`, **exit 0**. Spec (§3.3 text)
  = real build-keys on 5/5. The tool is now worker.vs sha256 6ef51bd5…, so the keys are new: app.main 3b1df035…,
  mini.deep.sub 847eccf4…, mini.core 267a8c66…, mini.feat 168bd509…, mini.util 6d8888b5…. Unit digests are
  unchanged from 2026-11-28 (5/5).
- **Doctored negative** (`evidence/harness-w1keys-run2-negative.log`, re-derived from the new spec table, with
  mini.core's last hex digit 7 changed to 0): `equal 4 · partial 0 · differ 1 · missing 0 · three-way OWED`, **exit 1**.
  Selftest copy: equal 5, exit 0.
- **Encoding probe** (`evidence/encoding-probe-w1keys.log`): 6/7 same. The DIFF: a U+0001 character is written raw by
  the spec and as `\u0001` by build-keys.
- **Spec vs real against DESIGN §6:** see DESIGN.md §6a. The library matches on everything the fixture uses. The
  open risk is caller **convention**: W1-B's gate fixture writes `:rule {:name :version}`, `:unit` as a map,
  `:sister :vs`, grants in vs.cap registry names, and `:tool` = the session builder image digest. The lane writes
  a vector, a keyword, a config map, `:fs` facets and the worker sha. Three-way equality needs one shared
  input-map function.
- **Not run:** check-action-key-determinism's gate mode. It needs `vs.host`'s :proc family (native host).

The 2026-11-28 report follows. Its key values are from before this update; the evidence files it names are kept.


Lane: W3-C PREP (rules_vs core). Prep only; **no Wave 3 gate is claimed.** Work ran on the box under the
coordinator's 21:40 ET hold: light local prep only, **no Bazel run anywhere**.

Provenance for every number below: tree valuescript `claude/zealous-lamport-t99phl` @ db4f8f98266c… (single-branch
clone `vs/`, ls-remote 21:2x ET); plan toby/bazel-plan @ 5334ddf6; PATH tools: wasmtime 45.0.1 (83166ba31),
node v24.22.1, Clojure CLI 1.12.6.1673, openjdk 21.0.13.1, buildifier 8.2.1 (lint only, lane scratch);
`VS_ENGINE=wasmtime` on every VS run. `claude/bazel-w1-keys` ABSENT → keys are §3.3 as written (rvs.spec-keys, a
marked SEAM). The rules_clojure scoping report is NOT on toby/bazel-plan or this box → @deps designed from
IMPL-PLAN §3.5's text only.

Work area: `proto/` — local git, branch `prep`, no remote. Commits: 91b99db, 7df777f, c279278, 1701539 (+ the
report commit; tip in the final line of this file's commit log). Design: `DESIGN.md` (also `proto/docs/`).

## Prep gate — item by item

| Item (brief's prep gate) | State | Evidence |
|---|---|---|
| Worker prototype serves two WorkRequests from one process (pid evidence filed) | **PROVEN locally, outside Bazel** (worker protocol driven directly, as the brief allows when the venue isn't staged) | `proto/evidence/worker-pid-run.log`: 5 WorkRequests → 5 WorkResponses `exitCode 0`, all from **pid 1127605** (`vs-embed mesh`, `/proc` starttime **7435009** identical after responses 1, 2 and 5), one instance stamp `vs-worker@30137343`, `req#1…#5`; stdin EOF → worker exits. Request 1 answered 1 s after launch (compiled program cached). A separate earlier worker process (stamp `vs-worker@119756757`) produced byte-identical keys for all 5 → keys stable across two processes. |
| Rule prototype emits artifact + manifest stub on a fixture namespace | **SCAFFOLDED (Starlark unexecuted: hold) + action PROVEN via the worker** | `defs.bzl` parses clean (buildifier 8.2.1 `--mode=check --lint=warn` rc 0). The exact requests `_vs_library_impl` builds were emitted by `emulate_rule.vs` and served by the worker: per target `<name>.vsjar/vs/<ns>.vs.leg` (STUB), `META-INF/vs/artifact.edn`, `META-INF/vs/caps.edn` (`:caps/status :pending-w4`, proven/inferred `#{}`), `.vs.unit`, `.vs.key.edn` — 25 files under `proto/evidence/bazel-out/k8-fastbuild/bin/`. mini.core's source digest 1f05056f… = `sha256sum`. Under Bazel: JOB REQUEST W3C-1, not filed. |
| @deps bridge renders the fixture's deps | **PROVEN (render) / SCAFFOLDED (fetch extension)** | `proto/evidence/deps-render.log`: tools.deps resolution of `fixtures/mini/deps.edn` (1.8 s) → `deps_render.vs` → 4 artifacts (2 direct), `maven.lock.edn` sha256 acb42835…; two renders byte-identical (maven.lock.edn, deps_lock.json 68c5f50c…, deps.BUILD.bazel a2c93fd9…); all 4 VS jar digests = `sha256sum`. `deps.bzl` (http_jar per pin + hub writes the rendered BUILD verbatim) unexecuted (hold). |
| Key-equality harness runs against §3.3-spec keys and reports the comparison shape | **PROVEN (harness real; engine B + generator columns absent)** | `proto/evidence/harness-run1-real.log`: `spec determinism (two insertion orders) equal 5/5` · `targets 5 · present [spec engine-a] · absent [engine-b generator] · equal 0 · partial 5 · differ 0 · missing 0 · three-way OWED` (exit 0). Engine-a column = the worker's own key files, so spec = worker on 5/5. Negative (`harness-run2-negative.log`, one key's last hex digit edited): `differ 1`, full keys printed, exit 1. Selftest (`harness-run3`, a labelled copy of the spec table): `equal 5`, still `OWED` by design. |

Keys (spec = worker, 5/5): app.main 05fa5cbf…, mini.deep.sub 95ccb4af…, mini.core abe17fe4…, mini.feat f46d0302…,
mini.util b9c4a732…; tool (worker.vs) sha256 8ce71507…. Full table: `proto/harness/tables/spec.edn`.

Honest scope of the proofs: the spec column and the worker share one key definition (rvs.spec-keys), so spec =
engine-a proves the plumbing (flagfile/JSON transport, dep unit files read back, path-free key inputs), NOT
cross-implementation agreement. That's what W1-B's build-keys + engine B + the generator table are for.

## Records state

Nothing landed in the valuescript tree. No VS namespace added to it; the prep's VS code (`rvs.*`) lives in
`proto/rules_vs/tools/` and carries no records. `records.vs check` not run (no tree change to check).

## What waits, by name

- **W1-B** (`claude/bazel-w1-keys`, absent): the canonical EDN + `unit-digest` + `action-key`. On landing, delete
  `rvs/spec_keys.vs`, call `vs.toolchain.build-keys` from worker.vs and key_harness.vs, re-run the harness.
  DESIGN.md §6 Q1–Q8 are the §3.3 gaps the stand-in had to choose on (Q6 under-keys the compiler: tool digest =
  worker.vs only).
- **W2-B** (`claude/bazel-w2-engine`): engine B's keys for the miniature as `{:source :engine-b :keys {…}}`.
- **W3-B** (`claude/bazel-w3-starlark` @350289cf, read only): the generator's key table (`:source :generator`) —
  not emitted today; and the ns→@deps mapping for its `VS_EXTERNAL_REQUIRES`.
- **W3-A** (venue): Bazel 8.x + output base for JOB REQUEST W3C-1; the `rules_java` pin (8.6.1 is still a placeholder: integration @ e26387fb has no rules_java pin anywhere — grep of *.edn/*.bazel/*.bzl/*.md, records excluded).
- **W2-C**: the session seam the worker's backend calls (session-start.vs serve); JOB REQUEST W3C-2 waits on it.
- **John (§6)**: rules_vs's repo home; until then nothing can be staged for the venue.

## Corrections and findings (each with its discriminator)

1. **Base:** the brief's `f739af1e` is superseded by `db4f8f98` (README on toby/bazel-plan; ls-remote reads db4f8f98).
2. **rules_clojure report absent:** `git ls-tree -r 5334ddf6` has no research_notes path; not on the box. Nothing
   about it is claimed.
3. **`vs run` of a program whose require chain holds a live `defmacro` starts the macro-image link**, which runs
   `python3 vs/toolchain/records.py linkstream` and `vs/toolchain/byform-link` (scripts/vs-wasm-leg
   `macro_image_link`, ~l.3063 at db4f8f98; "618 s on a 4-core box"). Reproduced twice here, unintentionally (21:31
   and 21:33 ET, `emulate_rule.vs` while it required `vs.edn`; fresh box with no `~/.cache/vs-hosts/dev-image`).
   I killed both process trees within ~2 min (no image produced, no output used) and deleted their partial work
   dir `vs/.work` (87 MB). Removing the `vs.edn` require (core `read-string` instead) avoided the route on every
   later run, with a byform-link watchdog on each. Out of lane: the lane rules say records.py/byform-link are
   deleted, but at db4f8f98 they're still in the tree and still reached by this route. Which namespace in
   vs.edn's chain holds the defmacro was not pinned down.
4. **WASI preopen is the cwd:** a VS program can't open an absolute path (`RUN-TRIP … clojure-1.12.6.jar (No such
   file or directory)`); deps_render.vs takes `<cwd-abs>` and relativizes. Under Bazel the execroot is the cwd and
   every path is relative, so no change is needed in the rule.
5. **Bazel 8 label text:** `str(ctx.label)` is `@@//pkg:name` for the main repo; defs.bzl builds `//pkg:name` for
   keys (Q7).
6. **W3-B's emitted BUILD files aren't buildifier-canonical** (buildifier 8.2.1 `--mode=diff` on
   starlark-mini/src/app/BUILD.bazel @350289cf: attr order, local-label-first deps sort). Bazel doesn't care;
   it only matters if a buildifier gate is added. One line for W3-B, not acted on.
7. **Slip, reported:** one Shell call of mine ran `python3 -` with empty stdin by mistake (21:4x ET). It executed
   nothing. No Python or bash tooling was written.

Side effects outside the lane folder: the tree's run cache wrote `~/.cache/vs/mesh-run/…rules-vs…` entries (8 dirs)
and `/tmp/vs-mesh.*` / `/tmp/vs1-prelude-*` scratch. A probe file briefly in `/tmp/rvs-probe` was removed.
vs-embed was built inside `vs/term/hosts/c/` (lane clone), 27 s.

## Exact remaining steps

**To the prep gate under Bazel** (after the hold): (1) John names rules_vs's home, then push proto/ there and
verify by ls-remote; (2) file JOB REQUEST W3C-1 (JOB-REQUESTS.md) on W3-A's venue; (3) accept when venue-build1
shows 5 VsLibrary actions on one worker (one stamp, req#1..5), venue-build2 shows 0 executed, and venue-harness
shows engine-a = spec on 5/5.

**To the Wave 3 gate** ("Miniature's VS leg builds under Bazel; worker reuse proven (second build = worker hit,
no session restart); key-equality proof: engine A, engine B, and the generator's key table produce identical
action keys for every miniature target"):
1. W1-B lands → swap in build-keys (delete rvs.spec-keys), answer Q1–Q8 in its code, re-run the harness.
2. Session backend: worker.vs `run-action` → the W2-C session seam (`session-start.vs serve`); JOB REQUEST W3C-2.
3. Miniature (§4.2 `test/fixtures/build/`) replaces the starlark-mini fixture; W3-B generates its BUILD tree.
4. Proof inputs, all for the same miniature, same tree pin, same tool digest:
   engine-a = venue `bazel build //… --output_groups=+vs_keys` bazel-bin (`<pkg>/<name>.vs.key.edn`);
   engine-b = W2-B's `{:source :engine-b :keys {…}}`; generator = W3-B's checked-in key table `{:source :generator …}`.
   Run: `key_harness.vs <mini targets.edn> <prefix> <worker.vs> engine-a=<dir> engine-b=<file> generator=<file>`.
   Pass = `three-way PROVEN` (equal on every target, exit 0).
5. Worker reuse "second build = worker hit": after a no-op second build, an edit to one leaf .vs plus a rebuild
   must show the same worker stamp, with only that unit and its true dependents re-run.
