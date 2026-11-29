# W3-B PREP — Starlark generator — REPORT (eve-release seat)

Venue: the box (`/workspace/bazel-vs-impl/lanes/starlark-gen/`).
Plan of record: `toby/bazel-plan` @ 5334ddf6 (`docs/bazel-plan/IMPL-PLAN.md` §2.1, §3.1–§3.3, §3.5, §4.2, §4.3, §5 Wave 3; `briefs/W3-B.md`; `JOB-QUEUE.md`).
**Wave 3 is open (Coordinator 11:45 ET, `d17bdcf4`; John 11:24 ET "wave 3 is ready for impl").** Wave 2 is green on integration. The Wave 3 gate is the miniature building under venue Bazel, a second build that is all hits, and three-way key equality: engine A = engine B = the generator's key table. rules_vs stays local and unpushed (11:45); its home is now ruled to be `bazel/rules_vs` inside valuescript (12:14/12:20). This lane carries no rules_vs; it reads W3-C's branch only.
Times ET. Updated 2026-11-29 ~14:35 ET: item 4 (freshness gate) landed at `c3627760` on top of integration `3f0f0278`; item 3 byte-identical.

## Wave 3 gate — item 4 freshness gate, item 3 — 2026-11-29 13:50–14:35 ET

**Branch:** `claude/bazel-w3-starlark` @ `c36277600448d82f2d0b8b7fcce4cf1662003f6f`, fast-forward from `65f0138a` and verified with ls-remote. It sits **on top of integration `3f0f0278`**, the Wave 3 landing (rules_vs + W3C-2, the generator @ `65f0138a`, the `:vs` sister). The landing seat needs this sha for item 4.

**Commits:**
- `febddc89` (item 4):
  - `stale-paths` now also names any file under `bazel/gen/` that a fresh generation does not emit. A hand-edit or deletion was already caught; a hand-added file was not, so I fixed that at the source.
  - `sync-tree!` (used by the CLI) removes such files on regeneration.
  - New suite `test/vs/build_starlark_fresh_test.vs`, 23/0, on a scratch copy of the miniature. Each hand-edit or deletion makes the stale set exactly that file, and regeneration makes the tree fresh again: a BUILD line, a keys.edn digit, gen.manifest + deps.MODULE, a deleted BUILD (restored by regeneration). Two extra files are both named, and regeneration removes them. A source edit names keys.edn and gen.manifest.
- `9edf35eb`: merges integration `3f0f0278` cleanly.
- `c3627760`: VS's tree regenerated on that tip (stamp `f6ad70cf…`, 521 keys).

**Integration `3f0f0278` is stale against its own `bazel.vs.edn`.** It merged the `:vs` sister without a regenerated tree. Measured on a worktree: check-build-gen-fresh rc=1, with the targets half FAIL and 54 Starlark files stale. `c3627760` passes both halves.

**Real RED/GREEN on a scratch copy of VS's tree.** The hand-edit was the first `unit = "ns"` → `unit = "lib"` in `bazel/gen/src/vs/toolchain/BUILD.bazel`. Log: `logs/w3f-vs-real.log`.
- RED (exit 1): `check-build-gen-fresh: FAIL stale Starlark file bazel/gen/src/vs/toolchain/BUILD.bazel`
- GREEN (exit 0, after `build-starlark`): `check-build-gen-fresh: PASS the Starlark tree is byte-identical to a fresh generation`

**Gate at `c3627760`'s content:**
- Tests: 12/12 files, 631 assertions.
- Two generations are byte-identical (55 files). The miniature is FRESH (stamp `5e47b410…`, unchanged).
- check-build-gen-fresh `.` PASS on both halves.
- **check-key-table `.`: 521/521**. F4 is closed: the `:vs` sister landed, so VS's own table now equals engine B on every target.
- check-key-table on the miniature: 3/3.
- Records: 18634 · stale 0 · doubled 0.

**Item 3:** compiled-hosts is at `93460877` and re-copied from `65f0138a`. The diff against my miniature is **0 bytes**: all four files match, with the `//bazel/rules_vs` load and `unit = "ns"` ×3. There is nothing to answer.

**Working shape for `//bazel/rules_vs` (measured, statically; no Bazel on the box):**
- The miniature must be its own module, because its labels are `//:src/mini/*`.
- compiled-hosts' re-export package `examples/miniature/bazel/rules_vs/vs/defs.bzl` (which loads `@rules_vs//vs:defs.bzl` and `providers.bzl`) resolves. rules_vs's internal `//tools:…` and `@vs//…` labels stay inside `@rules_vs`.
- At the checkout root (VS's own tree), the load reaches the real `defs.bzl` as a main-repo file. Its `Label("//tools:worker.vs")` and `//tools:worker_srcs` would then resolve to `<checkout>/tools`, which does not exist. Integration also has no root MODULE.bazel.
- The checkout-root shape therefore needs both: rules_vs labels changed to `//bazel/rules_vs/tools:…`, and a root module that `use_repo`s `@vs`.

**Blockers:** none.

## Wave 3 gate: miniature diff vs W3C-2 tree — 2026-11-29 13:28 ET

Coordinator 1:20 PM ET (`92d89686`). I compared `test-fixtures/build/mini/bazel/gen` @ `65f0138a` with compiled-hosts' `bazel/rules_vs/examples/miniature/bazel/gen` @ `5f82487218` (ls-remote verified), using git-archive extracts and `git diff --no-index` (`logs/w3g-mini-diff.txt`).
- `deps.MODULE.bazel`: identical.
- `src/mini/BUILD.bazel`: only line 2 differs. Theirs is `load("@rules_vs//vs:defs.bzl", …)`, mine is `load("//bazel/rules_vs/vs:defs.bzl", …)`. The rest is byte-identical, with `unit = "ns"` ×3 in both.
- `gen.manifest`: the BUILD hash is `6f16d9c8…` in theirs and `2bf1d41b…` in mine; mine also adds the `keys.edn` line `198be9de…`.
- `keys.edn`: absent from their copy.

Their copy still loads `@rules_vs`; it has not changed since `18af9626`. `5f82487218` left vs_library's attributes as they were, so the generator is not wrong. Their copy is stale and I did not change the generator; the branch stays at `65f0138a`, and J-W3B-3 stays staged there. The W3C-2 workspace at `5f82487218` is still its own module using `@rules_vs`, not the checkout root, so W3-C must re-copy the tree and resolve `//bazel/rules_vs` there, or move the gate workspace to the checkout root. Mailbox `fd12b172`.

## Wave 3: rules_vs home — 2026-11-29 12:27–12:45 ET

**Rulings (Coordinator replies `0210a878` 12:14 ET and `00966c55` 12:20 ET, relaying John):**
- rules_vs lives in the directory `bazel/rules_vs` inside valuescript.
- The generator's key table must use the real fixture digests. Engine B's real keys are mini.core `685f3ee9…` and mini.app `4df24fa7…`.

The routine's check-in `d0be012b` was fetched before this work.

**Branch:** `claude/bazel-w3-starlark` @ `65f0138af0f13e3d1290eb678f98eb84eed7bbed`, pushed fast-forward from `3ecfcea8` and verified with ls-remote. Integration is still `9f2bdd2a`. No `bazel/rules_vs` file is in the branch; rules_vs is still only on W3-C's `bazel-grok/compiled-hosts-rules-vs` @ `18af9626`, not on integration.

**Changed:**
- `call-shape :load` is now `//bazel/rules_vs/vs:defs.bzl`, and the `@deps` bridge's `use_extension` is now `//bazel/rules_vs/vs:deps.bzl`. Both come from one constant, `rules-vs-package`.
- No generated file names an `@rules_vs` repo. This is tested.
- `bazel-parse-check`'s stand-in moved into the throwaway workspace at `bazel/rules_vs/vs/{BUILD.bazel,defs.bzl,deps.bzl}`, with no `bazel_dep`/`local_path_override`. Its `deps.bzl` stub now has the `lock` tag and an empty `@deps`.
- `check-build-gen-fresh` was not affected: it names no rules_vs label.
- Regenerated: VS's tree (54 files, stamp `25b382a3…`; only the load lines and the manifest moved; `targets.edn` unchanged at 521 targets) and the miniature (stamp `5e47b410…`).

**Diff, miniature vs compiled-hosts `examples/miniature` @ `18af9626`** (`git diff --no-index`, `logs/w3r-mini-diff.txt`):
- `deps.MODULE.bazel`: identical.
- `src/mini/BUILD.bazel`: one line differs, `-load("@rules_vs//vs:defs.bzl", "vs_library")` / `+load("//bazel/rules_vs/vs:defs.bzl", "vs_library")`. All three vs_library calls are identical.
- `gen.manifest`: the BUILD hash `6f16d9c8…` → `2bf1d41b…`, plus a new line `198be9de… bazel/gen/keys.edn`.
- `keys.edn`: new on this side; their copy predates it.

All differences are in their copy, which is stale against `65f0138a`. I did not push to their branch.

**F8 (finding):** the `//bazel/rules_vs` load only resolves when the Bazel workspace root is the valuescript checkout. W3-C's `examples/miniature` is its own module, with rules_vs as `@rules_vs` via `local_path_override`, so `//bazel/rules_vs/vs:defs.bzl` does not exist there. Inside rules_vs, `defs.bzl` names `Label("//tools:worker.vs")`, `//tools:worker_srcs`, `@vs//…` and `@rules_java`. Loaded as a main-repo .bzl, `//tools:…` resolves against the main repo, not `bazel/rules_vs/tools`. The root module would also have to `use_repo` `@vs` and depend on `rules_java`. Making the miniature build under the new home is W3-C's and W3-A's to settle, by either:
- moving the gate workspace's root to the valuescript checkout, or
- changing rules_vs's internal labels to `//bazel/rules_vs/...`.

**Key table (miniature, `test-fixtures/build/mini/bazel/gen/keys.edn`):**
- `//src/mini:mini.app` `4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970`
- `//src/mini:mini.core` `685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379`
- `//src/mini:mini.unused` `afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b`

The keys are derived from the real fixture bytes, not hardcoded:
- `build-starlark` reads each source and digests it with `build-cas/digest`: app.vs `e422ddec…`, core.cljc `13b74982…`, unused.vs `0f77cf43…`.
- No key hex appears in `src/`, `toolchain/` or the suite (`rg`: none).
- Mutation probe: a copy of the miniature with one comment line appended to core.cljc re-keys mini.core to `f93350c4…` and mini.app to `709f70b4…`. mini.unused stays `afce5592…`, and `check-key-table` on the copy still passes 3/3.
- `check-key-table test-fixtures/build/mini`: PASS 3/3. Its `--emit` engine-B column is byte-equal to `keys.edn`'s `:keys`. These match the Coordinator's engine-B keys and ds-lanes' table @ `de882756`.

**Measured** (box, `bigjob.lock`, `VS_ENGINE=wasmtime`):
- `vs test -v`: 11/11 files, 608 assertions. bazel_parse_check 39/0, wave2_gate 19/0, build_cas 153/0, build_engine 135/0, build_gen 26/0, build_keys 49/0, build_model 51/0, build_proof 19/0, build_starlark 61/0, repl_build 24/0, session_hook 32/0.
- Two generations are byte-identical: VS 55 files; miniature 4 files.
- `check-build-gen-fresh .`: PASS on both halves. `build-starlark test-fixtures/build/mini --check`: FRESH.
- `check-key-table .`: 0/0 (F4).
- Records (compiled wasm, `--dir .::/`): 18634 · stale 0 · doubled 0.

**J-W3B-3:** re-staged at `65f0138af0f13e3d1290eb678f98eb84eed7bbed`. The commands are unchanged except the checkout sha. The expected counts are now build_starlark 61, bazel_parse_check 39, 608 total.


## Wave 3 — 2026-11-29 11:24–11:55 ET

**Branch:** `claude/bazel-w3-starlark` @ `3ecfcea8bbaefa39d60eb7c30e16de30ebaebbd2`. Pushed fast-forward from `332cde5f` and verified with ls-remote. Ancestry: `3ae9b615` merged the integration tip `claude/zealous-lamport-t99phl` @ `9f2bdd2a26` (Wave 2: W2-A CAS, W2-B engine, W2-C session) cleanly, then `3ecfcea8` adds the Wave 3 work. No `bazel/rules_vs` is in the tree. I merged W3-C locally once and reset that merge before any push, following the 11:45 ruling.

**What was implemented:**
- **The generator's key table:** `bazel/gen/keys.edn` holds `{:source :generator :keys {label key}}`, the format W3-C's key_harness reads. Each VS-leg target (`:vs` among its sisters) gets its §3.3 action key, built on Wave 2's engine-B action shape as landed on integration (`vs.toolchain.repl-build`). The fields are: `:rule :vs.build/vs-leg-1`, `:tool {:id "vs.toolchain.repl-build" :digest "vs-leg-1"}`, `:cmd ["vs-leg" <src>]`, `:env {}`, `:grant nil`, `:sister :vs`, `:unit :ns`. `:inputs` is its own unit digest plus the unit digests of its direct deps that are VS-leg targets. A unit digest is `bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [build-cas/digest src]}`. The table is listed in `gen.manifest`, so `check-build-gen-fresh` and `build-starlark --check` cover it. A source edit re-keys only the table, which is tested.
- **`toolchain/check-key-table.vs <root> [--emit <path>]`:** the generator ↔ engine-B leg. It computes engine B's keys with Wave 2's own code and executes nothing: `repl-build/project-graph` + `repl-build/unit-digest` + one `build-engine/edit` with every unit seeded, then the plan's `:key`. It compares those keys label by label against `keys.edn`.
- **Miniature tree:** the tree and key table for the shared miniature are under `test-fixtures/build/mini/bazel/gen/` (force-added; the path is gitignored). Its `src/mini/BUILD.bazel` and `deps.MODULE.bazel` are byte-identical to W3-C's copy in `examples/miniature` @ `18af9626`. Only `gen.manifest` differs, because it now lists `keys.edn`.
- **deps.MODULE.bazel** is reconciled to rules_vs prep's `@deps` bridge (`deps.lock(json=, build=)` + `use_repo(deps, "deps")`). `:pip`/`:go` requests are emitted as comments because rules_vs has no bridge for them yet.
- **Tree stamp** (D3 default) = sha256(`gen.manifest`), printed by the CLI.
- VS's `build/targets.edn` was regenerated at the tip (521 targets, up from 517 with Wave 2's namespaces), along with `bazel/gen` (54 files plus targets).

**Measured (box, under `bigjob.lock`, `VS_ENGINE=wasmtime`, at `3ecfcea8`'s content):**
- Tests (`vs test -v -j 2`, 11:42–11:45): bazel_parse_check 46/0, wave2_gate 19/0, build_cas 153/0, build_engine 135/0, build_gen 26/0, build_keys 49/0, build_model 51/0, build_proof 19/0, **build_starlark 58/0**, repl_build 24/0, session_hook 32/0. `VS-TEST: files=11 pass=11 fail=0`, 612 assertions. Log: `logs/w3-suites.log`.
- **Byte-stable:** two generations of VS's tree gave identical sha256 lists over all 55 files (`logs/w3-gen1.sha` = `w3-gen2.sha`), tree stamp `5d6392f8…` both times. The miniature also matched across two generations, stamp `6fd3994b…`.
- `check-build-gen-fresh .`: PASS on both the targets and Starlark halves. On the miniature, the Starlark half passes; its targets half reports FAIL only because the miniature has no `build/targets.edn`, which is W1-C's file, not mine.
- **Key equality, generator = engine B:** the miniature passes **3/3**: mini.app `4df24fa7…`, mini.core `685f3ee9…`, mini.unused `afce5592…`. These are byte-identical to ds-lanes' published table (`claude/bazel-w3-engineb-keys` @ `de882756`, `test/vs/build/ENGINE-B-key-table.edn`) and to W3-C's box values in W3C-2. VS's own tree passes 0/0 (see F4).
- **Records:** `records.vs check records`, run compiled with `--dir .::/`, gives definitions 18634 · stale 0 · doubled 0, unchanged from `332cde5f`. None of the new code carries records. Log: `logs/w3-records.log`.

**Rulings and defaults.** There are no new rulings on Q1, Q3, D3, D4, `:srcs`, D2 or D5: `toby/bazel-plan` is unchanged at `5334ddf6`, and the mailbox has no Coordinator reply after `d17bdcf4`. These plan defaults were taken:
- **Q1:** keep the `#` Starlark header. `keys.edn` carries the same text as `;;` lines, since `#` is not valid EDN.
- **Q3/D4:** one `vs_library` per ns, carrying its sisters.
- **D3:** tree stamp = sha256(gen.manifest). Lock wiring stays W1-A's.
- **`:srcs`:** digests (engine B's source-bytes digest).
- D2 and D5 are still open.

**New findings:**
- **F4 (D2 consequence, measured):** VS's real `bazel.vs.edn` names no `:vs` sister (`:cloudflare :eve-mmap :jvm :lpy :teavm-sister`). Engine B's `repl-build/vs-targets` therefore builds 0 units of VS, and the generator's table for VS is `{}`. The three-way proof runs on the miniature (default `[:vs]`) until D2 is re-keyed.
- **F5:** engine B on integration has two action shapes. `repl-build` (`:vs.build/vs-leg-1`, project source builds) is the one the generator predicts and the one ds-lanes and W3-C converged on. `session-hook` (`:vs.session/eval-1`, keyed by the builder digest over per-form digests) serves told session scripts and is not a generator target.
- **F6:** engine B keys every unit `:unit :ns`, whatever a target's `:unit` override says. The generator follows engine B. A `:unit :lib` override would diverge from any rule that passes the override through.
- **F7:** W3-C's `examples/miniature/bazel/gen` @ `18af9626` is a copy of the generator's output from before `keys.edn` existed. Its `gen.manifest` is now stale against `3ecfcea8`. W3-C's `gen_keys.vs` says that once W3-B emits a table, the harness reads it as `:generator`. The file is `test-fixtures/build/mini/bazel/gen/keys.edn` @ `3ecfcea8`.
- **C9:** `bin/vs run toolchain/records.vs check records` prints an empty pass (definitions 0), the same symptom as C8. Only the compiled-wasm run with `--dir .::/` reads the records root. I measured this at 11:49 ET.

**Jobs:**
- **J-W3B-3 (filed 11:54 ET; re-staged 12:45 ET at `65f0138a`, see above):** the generator half of the Wave 3 gate on the venue, first staged at `3ecfcea8`, using .vs tools only. Commands are in the mailbox entry and below. It builds no Bazel. The Bazel half (venue build, second build all hits, engine A) is W3-C's JOB W3C-2. It needs W3-A's venue Bazel and rules_vs's home, which John has not named. J-W3B-1 is superseded by W3C-2, because W3-C's `examples/miniature` exercises the real rules_vs.

```
cd <R> && git checkout 3ecfcea8bbaefa39d60eb7c30e16de30ebaebbd2 && export VS_ENGINE=wasmtime
bin/vs test -v 'vs/(bazel_parse_check|build_cas|build_engine|build_gen|build_keys|build_model|build_proof|build_starlark|repl_build|session_hook)_test|vs/build/'
bin/vs run toolchain/check-build-gen-fresh.vs .
bin/vs run toolchain/build-starlark.vs . --check
bin/vs run toolchain/build-starlark.vs test-fixtures/build/mini --check
bin/vs run toolchain/check-key-table.vs test-fixtures/build/mini --emit w3b-engine-b.edn
bin/vs run toolchain/check-key-table.vs .
bin/vs compile toolchain/records.vs -o w3b-records.wasm
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ w3b-records.wasm check records
```
The job passes if:
- `VS-TEST files=11 pass=11 fail=0`.
- Both `check-build-gen-fresh` halves PASS.
- Both `--check` runs report FRESH. `--check` is a second generation compared byte for byte.
- `check-key-table` reports PASS 3/3 with the keys above, and 0/0 on `.`.
- The records check reads 18634 · stale 0 · doubled 0.
Outputs: the log and `w3b-engine-b.edn`, returned through Toby. Needs: 2 cores, 4 GB, wasmtime 45.0.1, node; about 10 min.

**Blockers:**
- The Wave 3 gate's Bazel half needs W3-A's venue Bazel install, and needs John to name rules_vs's home before W3C-2 can be staged anywhere other than W3-C's own branch.
- D2 must be re-keyed (W1-A) before VS's own tree has any VS-leg keys.
- No blocker in this lane's code.

## What landed — `claude/bazel-w3-starlark` @ `332cde5fe86cdf0052adf461d16a03b981702143` (ls-remote read-back)

Ancestry: base `db4f8f98` + `claude/bazel-w1-gen` `fd2699c1` + `claude/bazel-w1-model` `becf6692`, then the **integration tip** `claude/zealous-lamport-t99phl` @ `e26387fb2e9cc450edfaaaa1446d4b8f68239c05`. Integration carries all of Wave 1, verified by `merge-base --is-ancestor`: W1-A `becf6692`, W1-B `fa9ac424`, W1-C `246fa0f6` (records carry; supersedes the `fd2699c1` I had merged), W1-D `bd84397d`. Both merges were clean. Integration then moved fast-forward to `64807d4dbdb936c0c5b796ca7d5ec9fb0197223f` (D11), merged at `332cde5f`, also clean. The earlier direct W1 merges stay in history (no rewrite) and are superseded by integration.

| commit | what |
|---|---|
| e4ec8346…6881593e | generator, CLI, suite, fixture, `check-build-gen-fresh` Starlark half (Nov 28, reconciled to §3.5) |
| df7b5b63 | merge W1-A `becf6692`; `build/targets.edn` regenerated by build-gen (514 targets; now stamped `bazel-vs-edn-digest 7f148997…`, was `none`) |
| 374d5c4f | **W1-A seam replaced.** `read-edn` → `build-model/read-config` (schema-validated). `model-from-config` / `project-model` then run `build-model/validate` with the generated ∪ override labels, so an override `:deps` edge to an unseen label is `:build-model/unresolved-dep`. Fixture drift fixed. Suite 33/0. |
| 2f4f5963 | `bazel/gen/` generated from **VS's own** `bazel.vs.edn`: 53 files (51 `BUILD.bazel`, 514 `vs_library` calls, `deps.MODULE.bazel`, `gen.manifest`) |
| 96cb944b | `:srcs` emitted as root-package labels `//:<path>` (see P1). VS tree + fixture regenerated. Suite 34/0. |
| 203e9a82 | **C5 fixed.** Fixture `:sisters` per the 06:12/06:13 rulings: `:clj` (Clojure/JVM) kept as the sister with `:runtime :teavm` as its provider; the fixture comment records the rulings. A new suite case pins keys `[:clj :lpy :vs]`, `:clj :runtime :teavm`, and no `:teavm`/`:teavm-sister` key. Fixture tree + `build/targets.edn` regenerated (digest stamps only). Suite 38/0. |
| 5aa0b838 | merge integration tip `e26387fb` (clean, no conflicts) |
| 76624283 | regenerated on integration: `build/targets.edn` 516 targets (+ `vs.toolchain.build-keys`, + `vs.toolchain.build-proof`) by build-gen; `bazel/gen/` by build-starlark (only `src/vs/toolchain/BUILD.bazel` + `gen.manifest` change) |
| 7e102b4d | `scripts/bazel-w3b/parse-check.sh`: a **bash** job script. **Rule break** ("No Python or bash, ever. All tools are .vs."); see C6 |
| 149219b0 | **C6 fixed.** The `.sh` is removed. It is replaced by `vs.toolchain.bazel-parse-check` + `toolchain/bazel-parse-check.vs` + `test/vs/bazel_parse_check_test.vs` (46/0). `build/targets.edn` (517 targets) and `bazel/gen/` regenerated for the new namespace |
| 332cde5f | merge integration tip `64807d4d` (D11, John's Option B ruling: the records of `vs.toolchain.build-gen` removed, W0-B rule; mirrors W2-C's `da777064`). Clean. The generated tree is unchanged by it (`git status` clean after regeneration) |

Files touched: `src/vs/toolchain/build_starlark.vs`, `toolchain/build-starlark.vs`, `toolchain/check-build-gen-fresh.vs` (Starlark half added; the targets half's text and verdict are unchanged), `test/vs/build_starlark_test.vs`, `test-fixtures/build/starlark-mini/**`, `bazel/gen/**`, `build/targets.edn` (regenerated by W1-C's tool only).

Nothing touched in `scripts/vs-wasm-leg`, the analyzer, the core, the kernel, the records format, or W1-A/W1-C's code.

## Prep-gate evidence (measured, box, wasmtime 45.0.1; integration merged)

### At the lane tip `332cde5f` (integration `64807d4d`), 08:28–08:35 ET (`logs/d11-gate.log`)

| suite (`VS_ENGINE=wasmtime bin/vs test -v`) | result |
|---|---|
| build_starlark | `PASS (38 passed, 0 failed)` |
| bazel_parse_check | `PASS (46 passed, 0 failed)` |
| build_model | `PASS (51 passed, 0 failed)` |
| build_gen | `PASS (26 passed, 0 failed)` |
| build_keys | `PASS (49 passed, 0 failed)` |
| build_proof | `PASS (19 passed, 0 failed)` |

- **Real `bazel.vs.edn`:** build-gen → 517 targets; two build-starlark generations identical: 53 files, 188,195 bytes, 517 `vs_library` calls, `gen.manifest` sha256 `c6c3a19d81148e72…` (same as `149219b0`). `check-build-gen-fresh .` PASS/PASS, exit 0; `git status` clean after.
- **Records:** `records.vs check records` → `RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0` (= 18,661 − the 27 `vs.toolchain.build-gen` records D11 removed). Kernel line: 3,731 kernel-port records. 74 s; `logs/d11-records3.log`.

Earlier receipts below are superseded by this block.

Logs: `logs/integ-gate.log`, `logs/integ-handedit.log`, `logs/tip-receipts.log`. The 05:47–06:20 receipts (at `96cb944b`/`203e9a82`) are superseded by these.

### Tests on the wasmtime leg (at `5aa0b838`, the integration merge; code unchanged to the tip)

| command | result |
|---|---|
| `VS_ENGINE=wasmtime bin/vs test -v build_starlark` | `PASS (38 passed, 0 failed)` (42 s) |
| `… build_model` (W1-A) | `PASS (51 passed, 0 failed)` (15 s) |
| `… build_gen` (W1-C) | `PASS (26 passed, 0 failed)` (33 s) |
| `… build_keys` (W1-B) | `PASS (49 passed, 0 failed)` (10 s) |

### VS's real `bazel.vs.edn` (W1-A) at `7e102b4d` (tree = `76624283`)

- **Two generations:** 4388 ms and 4390 ms; `diff -r` identical: 53 files, 187,884 bytes, 516 `vs_library` calls, `gen.manifest` sha256 `9026baad25782217…`.
- **`check-build-gen-fresh .`:** PASS targets + PASS Starlark, exit 0; `git status` clean after.
- **Hand-edit in a scratch copy** (`scratch/integ-edit`; `+ :targets [{:label "//src/vs/net:vs.net.broker" :unit :lib}]`):
  - baseline green: PASS/PASS, exit 0;
  - after the edit, red: exit 1, targets half FAIL, 53 stale Starlark files;
  - regenerate (build-gen 516 targets + build-starlark 53 files) → green: PASS/PASS, exit 0;
  - 53 files differ from the committed generation; **bodies changed: exactly `bazel/gen/src/vs/net/BUILD.bazel`** (`unit = "ns"` → `"lib"`) plus `gen.manifest` (it lists every file's sha256, so every header change moves it). All others change line 1 only (F1/Q1).
- **At `149219b0` (07:22 ET, `logs/pc-run.log`):** 517 targets (+ `vs.toolchain.bazel-parse-check`). Two generations identical: 53 files, 188,195 bytes, `gen.manifest` sha256 `c6c3a19d81148e72…`. `check-build-gen-fresh .` PASS/PASS, exit 0. `VS_ENGINE=wasmtime bin/vs test -v bazel_parse_check` → `PASS (46 passed, 0 failed)`.
- **F3, found:** integration's own committed `build/targets.edn` is stale against its own `bazel.vs.edn`: 512 targets, `bazel-vs-edn-digest: none`. The fresh generation (516, stamped `7f148997…`) is on this branch at `76624283`.

### Lane fixture (`test-fixtures/build/starlark-mini`, §3.1 schema, §4.2-shaped)

- **At the tip `7e102b4d`:** two generations 104 ms / 107 ms, identical (4 files, 1,991 bytes, `gen.manifest` sha256 `992f21de…`); `check-build-gen-fresh` PASS/PASS, exit 0. Hand-edit (in-suite and on disk): an override changes exactly its package's body; a new `:pip` request changes exactly `deps.MODULE.bazel`'s body.
- **Hand-edit:** in-suite and on disk, an override changes exactly its package's body, and a new `:pip` request changes exactly `deps.MODULE.bazel`'s body.

**Prep checklist: met** (tests green; byte-stable; hand-edit changes exactly the expected BUILD bodies; the real-EDN run is filed). The Wave 3 gate itself (host Bazel builds the tree) is owed and venue-only.

## W1-A seam state

**Closed.** The generator reads only through `vs.toolchain.build-model` (`read-config` + `validate` with labels).

The suite proves the validator's errors surface through the generator by class:
- `:build-model/bad-cache`
- `:build-model/unknown-key`
- `:build-model/unknown-capability`
- `:build-model/unresolved-dep`

## Drift measured (fixture ↔ W1-A validator; plan ↔ W1-A/W1-C artifacts)

- **D1, fixed.** My pre-W1-A fixture had `:cache {:remote nil …}`, which W1-A's validator rejects (`:build-model/bad-cache`: `:remote` must be a string). I dropped `:remote`, and a suite case pins the rejection. The rest of the fixture (`:bazel/version :module :deps :sisters :targets :cache`, a per-sister `:caps` map with registry names) validates unchanged.
- **D2, ruled by the operator (2026-11-29 06:12 ET, t55u; refined 06:13 ET, t56u).** Verbatim, 06:12: "Yeah, teavm isn't a sister. Sisters are particular clojure-like dialects." Verbatim, 06:13: "teavm is a provider/host for the official, core Clojure/JVM sister."
  - So sisters are the Clojure-like dialect legs, for example `:clj` (Clojure/JVM, the official core sister), `:vs`, `:lpy`, `:cljs`, `:jank` and glojure.
  - **TeaVM is not a sister: it is a provider/host of the `:clj` sister.** The VS hosts (`:cloudflare :eve-mmap :jvm`) are not sisters either.
  - VS's `bazel.vs.edn` (W1-A) currently keys `:sisters` by `:cloudflare :eve-mmap :jvm :lpy :teavm-sister`. Of those, only `:lpy` is a sister key under the rulings, and `:teavm-sister` names the `:clj` sister by its provider.
  - **Re-checked at integration `e26387fb` (07:15 ET): unchanged.** W1-A's `:sisters` still does not follow the ruling.
  - Measured effect at this tip: all 516 VS targets carry those five keys and none carries `:vs`. The reason is that W1-C gives every namespace with no `#?` (features `[]` for all 516) every listed key.
  - **W1-A follow-up, for the coordinator; I am not editing W1-A's file:** key `bazel.vs.edn :sisters` by dialect feature. `:teavm-sister` becomes `:clj`, with TeaVM as its provider (e.g. `:clj {:runtime :teavm …}`), and the hosts move out of `:sisters`. Where the hosts go is W1-A's or the plan's call.
  - No generator change is needed: the generator renders whatever `:sisters` the model carries. My lane fixture already had this shape (`:clj {:runtime :teavm :version "fixture"}`); see C5.
- **D5, found (W1-B, not my file).** W1-B's `check-action-key-determinism` fixture keys a unit `"mini.core@teavm"` with `:sister :teavm`. Under the 06:13 ruling that unit's sister is `:clj` with TeaVM as its provider. It is fixture data (keys are data to `unit-digest`), so nothing breaks; it is the same vocabulary follow-up as D2, for W1-B.
- **D3, reported.** `bazel.lock.edn :generated-digest` holds the **census** digest (`2032f322…`). §3.2 says it is "the Starlark tree stamp". The candidate stamp is `gen.manifest`'s sha256 (`9026baad…` at the tip `7e102b4d`). `build-lock write` refuses to clobber, so wiring it is a W1-A/landing decision.
- **D4, reported.** §2.1 says build-gen emits "one target per namespace **per applicable sister**". W1-C emits one target per namespace carrying a `:sisters` vector, so the generator renders one call with a `sisters` attribute. Whether rules_vs wants per-sister targets or configurations is open (Q3).
- **F2 (Nov 28), still true at fd2699c1.** W1-C `build-gen` doesn't create `<root>/build/` (`build-gen: ERROR nobuild/build/targets.edn (No such file or directory)`, exit 1).

## Placeholders — resolved against real sources vs still open

- **P1, resolved: sources outside the package.** A `bazel/gen/<pkg>` package can name a file outside itself only by label, and VS has no BUILD file under `src/` (measured: 0 BUILD files outside `bazel/gen/` and the fixture). So `:srcs` are root-package labels `//:src/…`.
  - **Requirement on W3-A's skeleton:** a root `BUILD.bazel` that exports them.
  - Also a `.bazelignore` for `test-fixtures/`: the fixture's own `bazel/gen/**/BUILD.bazel` would otherwise be packages of VS's workspace.
- **P2, resolved: MODULE fragment name.** Bazel's `include()` (7.2+, so Bazel 8.x per §3.5) requires a repo-relative `//` label whose file name ends in `.MODULE.bazel` (bazel.build/rules/lib/globals/module; `ModuleFileFunction.INCLUDE_FILENAME_SUFFIX`). It works only in the root module, so `bazel/gen/deps.MODULE.bazel` stands. Whether the include label must name an existing package (`//bazel/gen:…` vs `//:bazel/gen/…`) is not settled from docs; it goes to the venue's parse-only check (bonus).
- **P3, resolved: one BUILD per package.** §3.5's plural "`bazel/gen/BUILD.bazel` fragments" plus Bazel's label/package rules give one file per generated package, one call per target. The brief's "per target" is met at call granularity.
- **Q1, open: header.** §2.1/§3.5 want files "stamped with the EDN digest". Implemented, with Starlark's `#` (`;;` isn't Starlark). Every EDN edit therefore touches every file. Ruling wanted: keep (gate measured on bodies), or stamp only `gen.manifest` / the lock.
- **Q2, open: rules_vs names.** The load label `@rules_vs//vs:defs.bzl` and the extension/tag names (`deps.maven`, `pip.requirements`, `go.modules`) are W3-C's. The plan fixes only the rule names (§2.2) and the repos `@deps/@pip/@go` (§3.5).
- **Q3, open: per-sister targets** (D4) and the per-sister rule choice (§2.2 names `basilisp_library`, `jank_library`, `glojure_library`; its `teavm_library` is not a per-sister rule under the 06:12/06:13 rulings: TeaVM is a provider/host of the `:clj` sister, so whether `teavm_library` is the `:clj` leg's rule or a provider toolchain is W3-C's call). A target's `:rule` override is honoured, and the default is `vs_library`.
- **Q4, measured at integration: not buildable yet without inventing W3-C's shape.** `vs.toolchain.build-keys` is on integration (W1-B `fa9ac424`; suite 49/0). What it fixes and what it leaves:
  - **Action keys:** need `:rule {:name :version}`, `:tool {:id :digest}`, `:cmd`, `:env` and `:grant` per action. All five are rules_vs's (W3-C), and W1-B's own gate uses fixture values (`:vs/compile`, `f7a16406…`). **Not derivable.**
  - **Unit digests:** need `{:unit :sister :records :srcs}`. `:unit` comes from targets.edn. `:records` is derivable for VS-leg units (`vs.toolchain.session/record-digest` over `records/<ns>/*/record`; 18,661 records on disk). Two inputs are not settled: (a) `:sister`: VS's real EDN gives no target a `:vs` key (D2), so a `:vs`-leg table over the real tree would invent the sister vocabulary the ruling is changing; (b) `:srcs`: §3.3 says "sorted source digests" but W1-B's fixture passes source **paths**. `unit-digest` treats either as data.
  - The table's file format and location aren't specified either (§3.3 says only "a checked-in key table the generator emits").
  - **Done:** nothing emitted. Built only what is derivable, which here is the analysis. Wanted: D2 re-keyed by W1-A; a ruling on `:srcs` paths vs digests (W1-B); and W3-C's action shape + table format.
- **Q5, open: `:npm`.** It's in §3.1 `:deps` but has no §3.5 bridge. Named in a comment, never dropped.

## Records

**D11 / W0-B rule applied to this lane: nothing to remove.** This lane's new namespaces, `vs.toolchain.build-starlark` and `vs.toolchain.bazel-parse-check`, carry **no records**. There's no `records/` directory for either, and no file under `records/` names them (checked at `332cde5f`; the tool namespaces `vs.tool.*` have none either). Integration's D11 removed `vs.toolchain.build-gen`'s 27 records.

**Records check at the tip `332cde5f`: clean.** `records.vs check records` → definitions 18634 · stale 0 · doubled 0 (local, 74 s, under `bigjob.lock`, at the operator's direction).

- **D11, banked as a finding:** integration `64807d4d` applies the W0-B rule to W1-C (John's Option B ruling, 2026-11-29). The count fell 18,661 → 18,634 with stale 0 · doubled 0.

## Corrections banked

- **C1, base:** `db4f8f98`, not `f739af1e`. `merge-base --is-ancestor` exits 0, and `git diff --stat f739af1e..db4f8f98` = `docs/chicory-selfhost/C7-STATUS.md | 10 +`.
- **C2:** `bin/vs run` and `bin/vs compile` + `wasmtime run --dir .::/` do host this lane's tools (`build-starlark`, `check-build-gen-fresh`, `build-gen`), exit 0. `session-start.vs` itself was not tried.
- **C3:** my first entry's time read 21:14 but was posted at ~21:07 ET.
- **C5, fixed at 203e9a82 (06:12 ruling, refined 06:13).** At 06:12 I banked that my fixture's `:clj {:runtime :teavm …}` treated TeaVM as a sister and that the TeaVM runtime should go. The 06:13 refinement, verbatim: "teavm is a provider/host for the official, core Clojure/JVM sister." Under it that fixture shape was already right: `:clj` is the sister and TeaVM is its provider. So my 06:12 call to remove it was itself wrong, and nothing was removed. Fixed in-lane: the fixture comment records the rulings (replacing a stale "seam reader" note), and a new suite case pins sister keys `[:clj :lpy :vs]`, `:clj :runtime :teavm`, and no `:teavm`/`:teavm-sister` key. Still standing from 06:12: my 05:53 D2 said "language sisters" without placing TeaVM, and my Q3 listed `teavm_library` as a per-sister rule (Q3 now revised). Discriminator: the operator's rulings, quoted under D2.
- **C6, rule break, fixed at 149219b0:** at `7e102b4d` I committed `scripts/bazel-w3b/parse-check.sh`, a bash job script. The brief says "No Python or bash, ever. All tools are .vs." I removed it in a new commit (no history rewrite, no force) and replaced it with the `.vs` tool and suite above. J-W3B-1 is re-filed against `149219b0`.
- **C7, routine entry corrected:** the 07:16 ET check-in on `bazel-grok/eve-release` (`b847711f`) said "Did not merge the integration tip". That is wrong: the integration tip `e26387fb` was merged at `5aa0b838` (07:10 ET) and pushed with `76624283`.
- **C8, self-correction (J-W3B-2's command):** the records command I filed at 05:53, 07:19 and 07:24 ended `check .` (the repo root). Run that way it prints `definitions 0 · stale 0 · doubled 0`, an empty pass, because `check` takes the **records root** (`toolchain/records.vs check <root>`, docs/procedure.md §4). The right form is `check records`, which reads 18,634 definitions. Measured locally at `332cde5f`; J-W3B-2 is withdrawn because the receipt now exists.
- **C4, self-correction:** from 21:40 Nov 28 to 05:39 Nov 29 this lane posted only hold entries. W1-A's branch had landed at `becf6692` in that window, and my entries still described it as "may not exist yet". The seam work could have started then.

## Jobs filed (JOB-QUEUE.md, to Toby; re-staged 08:38 ET)

- **J-W3B-1 (re-staged at `332cde5f`):** a parse-only `bazel query //bazel/gen/...` + `deps(...)` on the venue. Run `bin/vs run toolchain/bazel-parse-check.vs . w3b-parse`, then the six commands it prints. The workspaces use a stand-in `@rules_vs` with attribute/tag schemas only, no actions; expect 517 targets. This is parse prep, not the Wave 3 gate, and it builds nothing. The Wave 3 gate build is not filed: Wave 2's gate isn't green, and there's no W3-A skeleton or rules_vs.
- **J-W3B-2: withdrawn.** The records check was run locally at `332cde5f` (stale 0 · doubled 0, 18,634 definitions), and its earlier filed command was wrong (C8).

## Exact remaining steps to the Wave 3 gate

1. ~~Toby's Wave-1-green signal~~: done (07:09/07:13 ET). Integration merged; receipts re-derived.
2. Rulings on Q1, Q3, D3, D4; D2 and D5 re-keying by W1-A/W1-B (sisters = dialect legs, `:teavm-sister`/`:teavm` → `:clj` with TeaVM as provider, hosts out). Reconcile `call-shape` / `bridge-shape` to rules_vs as W3-C lands it.
3. Q4: the key table, once W3-C fixes the action shape and table format, D2 is re-keyed and `:srcs` (paths vs digests) is ruled.
4. Stamp `bazel.lock.edn :generated-digest` with the tree stamp (D3), with W1-A.
5. Move the fixture onto the shared §4.2 miniature at `test-fixtures/build/` when it exists.
6. Venue: J-W3B-1 result (parse + P2 include label). W3-A: a root `BUILD.bazel` exporting `src/**` + `.bazelignore` + `include(…deps.MODULE.bazel)`.
7. **Wave 3 gate (owed):** the tree from the miniature's EDN builds under host Bazel with the real rules_vs; hand-edit the EDN → gate red; regenerate → green.
8. ~~`records.vs check` → stale 0 · doubled 0 at the tip~~: done at `332cde5f` (18,634 definitions). Re-run after any change that touches `records/`.
