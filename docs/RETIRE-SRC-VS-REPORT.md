# Retiring the parent's `src/vs` — report

Lane `claude/retire-src-vs`, from BASE `19371a631` (origin/main, 2026-10-07). Times are US Eastern, read from the
clock. Every claim below was measured on this box (Claude Code cloud container, wasmtime 45.0.1, wabt 1.0.39,
Node v24.21.0) unless it says otherwise.

## What `src/vs` was

At BASE the parent's `src/vs/` held 162 files, all `.vs`, no JavaScript (`find src/vs -type f`): `infra/` and
`infra.vs` (`vs.infra`: planner, providers, observability, recipes), `stdlib/` (`vs.json`, `vs.cf.*`, `vs.http.*`,
`vs.crypto` …), `net/` (peer server/client/registry, remote atom, sync engine, http), `lang/` (CST, PEG engine,
language adapters), `builtins/` (inspector, webview, window, copies of `clojure.{set,string,walk,pprint}`),
`provider/`, `eve/` brokers, `aegis/prover`, `signing/`, `runtime/predicates`, `types/deftype`. It is the VSv1-era
source tree: its consumers load it as compiled JavaScript modules (`*.vs.js`, `*_vs_artifact.mjs`), and the wasm
stack emits neither.

The wasm stack never read it. `vs/bin/vs` → `vs/scripts/vs-wasm-leg` → `vs/src/vs/kernel/wasm/valuescript.wasm`
resolves a `(:require …)` over `vs/src`, `vs/vendor/cljs/*` and `VS_CLJS_ROOTS` only (`lib_roots`, vs-wasm-leg).
The one caller that adds the parent's `src/` to `VS_CLJS_ROOTS` is `vs edit`'s Veil page; its compile at BASE
composes 36 files and none of them is in the parent's `src/vs` (`--print-argv compile src/veil/app/page.vs`, the
prelude map). Most of the tree's namespaces are at no namespace path anyway (`vs.json` is `stdlib/json.vs`).
Only `vs.dom` is defined in both trees, and lookup finds `vs/src/vs/dom.vs` first.

## The audit

Every reference outside the tree, by two scans of the tracked files at BASE: every `src/vs[/…]` path token (each
resolved against both trees: only the parent's, only `vs/src/vs`, both, neither), and every name of one of the
tree's 162 namespaces (the `clojure.*` copies aside: `vs/src/clojure` defines them). **2,545 references in 534
files.** Each one is a row of [`RETIRE-SRC-VS-AUDIT.tsv`](RETIRE-SRC-VS-AUDIT.tsv) (file, line, reference, kind,
code). The codes:

**(b) live: needed the tree, repointed at `vs/`**

| code | refs | files | disposition                                                                                                                                               |
| ---- | ---: | ----: | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| B01  |   57 |    21 | `test/broker`: a namespace a test/broker standin defines (`vs.cf.d1`, `vs.json`, `vs.fetch`, `vs.session`, `vs.codec`, `vs.crypto`). Unchanged            |
| B02  |   26 |    19 | `test/broker/*_test.vs` `;; UNIT:` lines naming `src/vs/stdlib/{cf/worker,http/router,cf/kv,cf/analytics}.vs`: repointed at `vs/src/vs/stdlib/` (fd88f50) |
| B03  |   23 |    13 | `test/broker`: a namespace of a moved file (`vs.cf.worker`, `vs.http.router`, `vs.cf.kv`, `vs.cf.analytics`). Satisfied by the composed unit as before    |
| B04  |   22 |    10 | `services/atom-broker`: requires of the moved namespaces. Satisfied when test/broker composes them                                                        |
| B05  |   10 |     3 | `test/broker`: a namespace no unit composes (`vs.time`, `vs.uuid`, `vs.sql`). No reachable source at BASE either; unchanged                               |
| B06  |    4 |     2 | `scripts/stage-mirror-deploy.sh`, `test/tiered-atom/phase-7-mirror-gate-real.pw.mjs`: stage `vs/src/vs` alone (61c944f)                                   |

**(a) points at `vs/` already, or was a pointer to fix**

| code | refs | files | disposition                                                                                                                                                                                                                       |
| ---- | ---: | ----: | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| A07  |  347 |   112 | inside `vs/`: `src/vs/…` relative to `vs/` names the language tree. Correct as written                                                                                                                                            |
| A08  |   40 |    23 | in the parent, `src/vs/…` that means the language tree, in the pre-split spelling (`CLAUDE.md` rule 13, `demo.mjs`, the vs-wasm-interop phase docs, FIXES-*): kept verbatim. With the parent's tree gone it can name nothing else |
| A09  |   37 |     1 | `docs/vs-infra.md`: kept, with a retirement banner                                                                                                                                                                                |
| A10  |    8 |     1 | `CLAUDE.md` rules 4a and 10: kept, each with a dated note on the retirement                                                                                                                                                       |
| A11  |    8 |     4 | living docs (`CLAUDE.md` Build & Deploy and trust layer 2, `README.md`'s signing line and `vs.infra` section, `docs/build-deploy.md`, `docs/vs-infra.md`): updated or bannered                                                    |
| A12  |    8 |     6 | pointers to the moved files (`spike/guest/worker.vs`, `spike/SPIKE-NOTES.md`, `test/up1-conformance/perf/INVENTORY.md`, `test/broker/{run,auth_deps_standin.vs,kv_facade_test.vs}`): updated (fd88f50)                            |
| A13  |    1 |     1 | `vs/test/vs/identical_test.vs`'s comment `src/vs/stdlib/{cf,http}` (relative to `vs/`): correct now that the files moved                                                                                                          |

**(c) dead: removed with its referrer, or a referrer that stays and was dead at BASE**

| code | refs | files | disposition                                                                                                                                                                                                                                                                                                         |
| ---- | ---: | ----: | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| C14  |  569 |    89 | removed with its referrer (60ddd3d): a test or harness of `src/vs` — `test/stdlib/**` (73), `test/unified_peers/**` (9), the 7 `test/ewig/zf4_*_twin_test.mjs` and their 2 `test/helpers/zf4_*.mjs`, `test/aegis/zf4_vs_aegis_prover_twin_test.mjs`, `test/vs/net/*` (2), `test/webview_rewrite/foundation_test.js` |
| C15  |  526 |    95 | dated records (FIXES-*, STATUS, `*-REPORT.md`, phase and lane docs): kept verbatim                                                                                                                                                                                                                                  |
| C16  |  422 |   131 | names a path already gone at BASE (`src/vs/core.js`, `src/vs/eve/*.js` …). This lane changes nothing for it                                                                                                                                                                                                         |
| C17  |  113 |     1 | `scripts/build-inspector-app.mjs`: its 56 TARGETS rows whose source is under `src/vs` removed (92e2d1a). The script was dead at BASE                                                                                                                                                                                |
| C18  |  103 |    31 | dead consumer kept: an app or harness on the JS-target path, dead at BASE — `infra.vs`, `calb01.vs`, `scripts/{backfill-mirror-atom,calibration-real-workload}.vs`, `scripts/build-script-broker.mjs`, `src/{aegis,script,clojurians/mirror,src/edit/app,valuescript}/**`, `test/tiered-atom/**`                        |
| C19  |   42 |    16 | `services/atom-broker`: requires whose real source is deleted and which test/broker satisfies by a standin                                                                                                                                                                                                          |
| C20  |   30 |     1 | comments in `scripts/build-inspector-app.mjs`: kept                                                                                                                                                                                                                                                                 |
| C21  |   27 |    10 | history and perf records in `vs/bench/**`: kept verbatim                                                                                                                                                                                                                                                            |
| C22  |   11 |    10 | `services/atom-broker`: requires no runner resolves before or after (`vs.time`, `vs.uuid`, `vs.infra`, `vs.infra.provider.local`, `vs.http.middleware`). Their source is deleted                                                                                                                                    |
| C23  |    9 |     9 | `test/veil_*_test.js`: a history comment. The tests import `vs/src/vs/*_boot_artifact.mjs` (gone at BASE), not `src/vs`                                                                                                                                                                                             |
| C24  |    8 |     5 | test/broker standins naming the sources they replace (`cf/d1`, `fetch`, `session`): cited at `19371a631` (fd88f50)                                                                                                                                                                                                  |
| C25  |    6 |     3 | reference text left as is: `CLAUDE.md` rules 13/16 in the pre-split spelling (the language tree), `README.md`'s related-docs line for `docs/vs-infra.md` (bannered), two rows of `docs/build-deploy.md`'s tables (bannered)                                                                                         |
| C26  |    5 |     2 | dead patterns: `.gitignore` (`!/src/vs/build/`, the pre-split `regex.wasm`) and `script-broker.yml`'s `src/vs/**` filter. Dropped (61c944f)                                                                                                                                                                         |
| C27  |    4 |     1 | `vs/src/vs/browser_loader.vs`: runtime module names (`vs.html`, `valuescript.inspect`) a JS-host boot asks for. Dead at BASE; kept                                                                                                                                                                                  |
| C28  |    2 |     1 | `vs/bench/router_bench.vs` requires `vs.http.router`: unresolvable before and after (`stdlib/` is no namespace path); its RUN-TRIP is unchanged                                                                                                                                                                     |
| C29  |    2 |     2 | `vs/src/vs/src_{api,cmd}.vs`: "the JS-era language adapters (`src/vs/lang/`), retired". Accurate; kept                                                                                                                                                                                                              |
| C30  |    1 |     1 | a comment in the corpus file `vs/src/vs/jit_wasm.vs`: kept (a corpus byte changed reads STALE)                                                                                                                                                                                                                      |

**(n) names something else**

| code | refs | files | disposition                                                                                                |
| ---- | ---: | ----: | ---------------------------------------------------------------------------------------------------------- |
| N31  |   71 |    28 | `vs.dom`: `vs/src/vs/dom.vs`, the language tree's own. Unaffected                                          |
| N32  |    2 |     1 | `vs/src/vs/net/coordinator.vs` docstring ("nothing goes through a vs.net.http / vs.codec layer"). Accurate |
| N33  |    1 |     1 | `test/up1-conformance/perf/callsites.py` docstring example (`vs.http.router/router`). Unaffected           |

### Why each dead referrer was dead at BASE

- The `zf4` twins and their helper import `vs/src/vs/core_surface_boot_artifact.mjs`. It is not in the tree
  (`check-wasm-ratchet`: 0 JavaScript files under `vs/src/vs`). Measured: `node --test
  test/ewig/zf4_typescript_twin_test.mjs` dies before its first test.
- `scripts/build-inspector-app.mjs` exits `ERR_MODULE_NOT_FOUND` on that same import, before reading TARGETS, and
  every row's output is a `*.vs.js` the census admits none of.
- `scripts/stage-mirror-deploy.sh` and the phase-7 gate both copy `src/clojurians/mirror/boot_vs_artifact.mjs`,
  which is not in the tree. The staging script runs under `set -e`.
- `test/stdlib/**` has no runner. `vs test` reads `vs/test`, and `vs.json`, `vs.infra` … do not resolve from
  `vs/src`. Four of its 73 files (`s1/{fs,host,process}_test.vs`, `s2/vlj_integration_test.js`) name no `src/vs`
  file. They test implementations retired before BASE and went with their suite.
- `test/webview_rewrite/foundation_test.js` was already red: it asserts `vs/src/vs/*_boot_artifact.mjs` exist.

## What was repointed

`test/broker/run` was the one live consumer. Each test's `;; UNIT:` line concatenates library files in front of
the broker sources and compiles the unit on the wasm leg (`vs-wasm-leg --cli compile`). Four of those files were
in `src/vs/stdlib/`. They moved, byte-identical (`git mv`), to the same relative path under `vs/src/vs/stdlib/`:
`cf/worker.vs` (16 tests), `http/router.vs` (8), `cf/kv.vs` (1), `cf/analytics.vs` (1).

`stdlib/<path>` is no namespace path (`vs.cf.worker` would resolve at `cf/worker.vs`), so `lib_chain` finds none
of them by name, exactly as before. No program's compile input changes; `vs/bench/router_bench.vs` still composes
no `vs.http.router`.

Each test's unit was composed at BASE and on the branch and the two diffed. Only `;;` comment lines and two
namespace-docstring lines differ; every code byte is identical. The largest unit is 106,300 B, far from the
327,680 B windowed-compile threshold.

`vs/.js-allowlist` gains four `js-refs` rows, the policy the `vs/src/vs/net/*` host files sit under. They are
required: without them `js-census --check` refuses all four (`UNLISTED js-refs`).

The other three stood-in sources (`cf/d1.vs`, `fetch.vs`, `session.vs`) were never composed. They are deleted,
and the standins now cite them at `19371a631`.

## Commits

| commit               | unit                                                                                                                                   |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| `fd88f50`            | test/broker: the four Workers libraries move to `vs/src/vs/stdlib/`; UNIT lines, comments, four census rows                            |
| `61c944f`            | hosting: mirror staging and its phase-7 gate stage `vs/src/vs` alone; two dead `src/vs` patterns go                                    |
| `60ddd3d`            | dead referrers: the 95 tests whose subject is `src/vs` (its message also describes the next commit's prune, which it does not contain) |
| `92e2d1a`            | dead referrers: `build-inspector-app.mjs`'s 56 `src/vs` TARGETS rows (−308 lines)                                                      |
| `78dc666`            | **the deletion**: `src/vs` (158 files, −45,068 lines)                                                                                  |
| `f4015c8`            | docs: `CLAUDE.md`, `README.md`, `docs/build-deploy.md`, `docs/vs-infra.md`; this report and its TSV                                    |
| `d391599`, `d06772d` | the first gate results; the correction of their cause                                                                                  |
| (this commit)        | the gate results on bake 5                                                                                                             |

## What the coordinator should know

- **`vs.infra` has no source in the tree now.** `CLAUDE.md` rule 10 tells agents to declare resources with it and
  calls `infra.vs` canonical. But the shipped CLI has no `infra` verb (`vs-wasm-leg --help`: run, eval, count,
  compile, detranspile, dwarf, test, edit, src, src!), and `infra.vs` / `calb01.vs` were not runnable at BASE.
  Rule 10 keeps its text, with a dated note.
- **The broker's other requires lost their real sources**: `vs.json`, `vs.cf.d1`, `vs.crypto`, `vs.codec`,
  `vs.fetch`, `vs.session`, `vs.time`, `vs.uuid`, `vs.http.middleware`, `vs.infra*` (C19, C22). test/broker supplies
  standins for the ones it reaches. A production build of `services/atom-broker` would need them, but none exists
  on the shipped CLI (its `vlj.edn` names `vlj infra apply`). `vs.net.s3-delete` already had no source at BASE.
- **`.github/workflows/script-broker.yml` deploys on any push to main touching `vs/src/vs/**`**, which this branch
  does (the four moved files). Its build step, `scripts/build-script-broker.mjs`, imports `src/vs/core.js`, which
  is not in the tree, so it stops before deploying. It did the same at BASE.
- **The box.** wasmtime was not at `/usr/local/bin` as the brief said. I installed 45.0.1 from its release tarball
  (`scripts/ccweb-setup.sh`'s method), and wabt 1.0.39 with `npm i --no-save wabt@1.0.39`. That lands in the root
  `node_modules`, since the parent declares `vs` a workspace.
- `scripts/build-inspector-app.mjs`'s opt-in `app` row still writes its output to
  `src/vs/builtins/inspector/app.vs.js`. Run, it would recreate a file under `src/vs`; the script cannot run (above).

## Gates

**Ratchet numbers.** Bridges 0 → 0 (`vs/.wasm-ratchet-bridges`). JavaScript under `vs/src/vs`: 0 files, 0 lines →
the same. Repository JavaScript (`js-census` at each rev): 26,541 lines in 159 files → 22,289 in 141. Tests account
for −3,944 lines and −18 files; tooling for −308 (`build-inspector-app.mjs`). `js/` occurrences in `.vs` under
`vs/src/vs`: 1,418 → 1,508. The +90 are the four moved files (67 + 10 + 12 + 1), uncounted while they were in the
parent. The parent's `src/vs` held 3,991 `js/` occurrences: 90 moved, 3,901 deleted.

**The builders.** The committed artifacts at BASE are `f87257fca` (STALE: gate 10 trips, the suite walls widely).
The brief's bar holds for bake 5, `570ba338`, which no branch commits (`claude/refreeze`, at `6879a3f6`, carries its
report and commits no artifact). So I baked it here.

The bake used the re-freeze lane's procedure, on the branch at `d391599` with the committed artifacts, alone on
the box, 01:18–01:39 AM ET:

- `vs/scripts/kernel-rebuild`, then `wat2wasm --enable-threads --enable-exceptions --enable-multi-memory`:
  `kernel.wasm` 157,197 → 157,210 B.
- `vs/toolchain/chain <work> cut gen1 gen2 gen3 land`.

It reproduced bake 5 at every stage: cut `48727e68` (2,180,811 B), gen1 `d1069c0f`, the fixed point
`570ba33834fb6afa69d3e1026d51034f6070fea817c75165a821a907ed23eb02`, and the core
`ee8e31ed80669442796533d7ab436d856acb4b75aab74f4aa5670c5ac3c70d14` (6,509 functions; kept 82, orphans 0, dropped
583). The branch's corpus is byte-identical to BASE's and to bake 5's source `f2bd74eb`, and the lane changes no
kernel source.

The eight landed files and `kernel.wasm` were installed only in scratch worktrees, never committed (`git diff
19371a631 HEAD -- vs/src/vs/kernel`: empty).

**A first bake, and its wrong explanation.** Before that, from 11:23 to 11:40 PM ET, I ran the chain without
rebuilding `kernel.wasm`. It landed `c270adf6`, 13 B smaller than bake 5 at every stage. My first report blamed the
builder that compiles the chain's tools; that was wrong. The cause was the committed, stale `kernel.wasm`: the
13 B are exactly 157,197 → 157,210.

That rebuild was on the record (COLLATE-FINAL-REPORT §3, REFREEZE-REPORT) before I started, so the second bake is
time charged to this lane (rule 22): about 70 minutes of bake and consumers run twice. The first builder still served
as a same-builder before/after check: BASE and the branch gave identical results on it in each check run on both
trees (suite, smoke, broker, self-test; last column).

| check                                                                                          | committed builder `f87257fca` · BASE = branch                                                                                                                 | **bake 5 `570ba338`, branch**                                                                                                                                                                                          | first bake `c270adf6` · BASE = branch                                                                                                        |
| ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| pre-commit gates (`scripts/pre-commit-gates`: dangling imports, ratchet, intern table, census) | BASE OK (dangling 0 of 522, census js-refs 19); branch OK on every commit (dangling 0 of 265, js-refs 23, refusals 0; without the four new rows `refusals=4`) | —                                                                                                                                                                                                                      | —                                                                                                                                            |
| gate battery (`bash vs/scripts/gate-battery`)                                                  | 9 / 10 on both: gate 10 `RUN-TRIP form 168 vs.core/prog-h-pr-install!` (10:40 PM, 11:42 PM)                                                                   | **10 / 10, `RESULT: GREEN`** (01:39–01:42 AM)                                                                                                                                                                          | branch 10 / 10, hello 203,407 B (bound 203,407 B)                                                                                            |
| freshness (`check-artifact-freshness`)                                                         | `gen=f87257fca … corpus-drift files=9 kept=83 kept-changed=1 -> STALE` on both (the battery's line: it reads the committed builder at HEAD)                   | **FRESH** at `6b7a63e2` (`d391599` + the eight landed files, a temporary index, in no ref, not pushed): `gen=570ba3383 … corpus-drift files=0 kept=82 kept-changed=0 orphans-changed=0 core=ok sidecars=ok` (02:28 AM) | FRESH at `0dcb3595` (`f4015c8` + its landing)                                                                                                |
| `vs test` (`VS_TEST_TIMEOUT=60 vs/bin/vs test -v`)                                             | BASE `files=267 pass=162 fail=6 walled=99` (10:54–11:22 PM)                                                                                                   | **`files=267 pass=266 fail=0 walled=1`**, the one wall `vs/epoch_large_scale_test.vs` (run trap) (01:42–02:19 AM)                                                                                                      | `264 / 2 / 1` on both, all 267 lines identical (`retire_oracle_rows_test`, `retire_parity_test`: `(= 0 1)` — the stale kernel's retire code) |
| smoke (`test/up1-conformance/run --smoke --check-receipt …`)                                   | —                                                                                                                                                             | **23 / 23**; every verdict matches `collate-final-570ba338.tsv` and `collate-compiler-wat-d2b448db.tsv` (02:19–02:21 AM)                                                                                               | 23 / 23 on both, `d2b448db` receipt                                                                                                          |
| `test/broker/run`                                                                              | `files=21 pass=2 walled=19` on both, line for line (`find-var` compile trips, `prog-h-pr-install!`)                                                           | **`files=21 pass=21 fail=0 walled=0`** (02:21–02:23 AM)                                                                                                                                                                | 21 / 21 on both, line for line                                                                                                               |
| launcher self-test (`vs/scripts/vs-wasm-leg --self-test`)                                      | —                                                                                                                                                             | 68 ok, 1 FAIL `eval ev.vs: rc=0 out=[[2 s :k 1/3 {:a 1} 3]]` — BASE's own (COLLATE-FINAL-REPORT §5) (02:23–02:27 AM)                                                                                                   | 68 ok + the same FAIL on both; lines identical but a temp-dir name                                                                           |
| `js-census --check` · `check-wasm-ratchet` · `check-dangling-imports`                          | OK · OK · OK                                                                                                                                                  | in the battery (gates 4, 1) and the hook                                                                                                                                                                               | —                                                                                                                                            |

On bake 5 the re-freeze lane measured, at its base plus the `about` correction: suite 266 / 0 / 1, battery 10 / 10,
smoke 23 / 23, FRESH. The branch reads the same on the same bytes.
