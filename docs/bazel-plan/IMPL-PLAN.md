# Implementation Plan — the Bazel build-out in VS

Low-level plan, 2026-11-28. Companions:
`~/workspace/bazel-vs-scoping/SCOPE.md` (two engines, one model;
`bazel.vs.edn`; rules_vs; granularity dial §10b; namespaces
correction §10c), `~/workspace/wasi-vs-bazel-manybody/SCOPE.md`
(capability projection over the whole graph, three layers, drift
rule, endive execution), `~/workspace/wasi-capability-mapping/`
(MAPPING.md + IMPL-PLAN.md — `vs.cap`, tagging, budgets, worlds;
decisions D1/D2 locked). This document is the buildable version:
codebase map, exact change surface, data formats, and a test-gated
wave/lane breakdown.

**The objective (John, 2026-11-29).** This build-out exists to
make VS's own linker — implemented in pure VS — blazing fast
and parallel: static linking (pair production) and dynamic
linking (the session installing records into a running image),
with the bar of per-edit compile + relink in milliseconds.
That incremental caching and linking is what lets updates move
through git in a shared work environment — an edit produces
only its changed records, git carries them, other seats'
sessions install just those — so records committed in git are
the artifact store until a dedicated artifact repo exists.
**Open planning item:** no current wave carries a
link-latency gate; a measured per-edit relink bar
(milliseconds) is to be added as a gate when the linker lane
is staffed.

**Standing constraints this plan is written under (not re-decided
here):**
- **Two engines, one model.** Host Bazel (engine A) for native tools;
  the in-VS session engine (engine B) for REPL-time work. Identical
  target graphs, identical action keys, one CAS. Full Bazel never
  runs in-guest (full JRE + fork/exec); guest actions are
  capability-granted wasm.
- **Granularity dial (John, 2026-11-28).** Records = identity /
  addressing / change detection. The action/cache unit defaults to
  the namespace (`:unit :ns` default, `:record`, `:lib` per target).
  An ns-unit digest = hash of its sorted record digests.
- **D1/D2.** Dynamic roots only behind `clojure.*`; `vs.*` strictly
  explicit. Budget violations: hard compile error in libraries,
  lockfile gate in programs.
- **The Harmony.** Vendored eve/cohost layers are never forked; VS
  joins by filling adapter slots. Sister runtimes are *targets* in
  this build, never a second copy of anything.
- **Fast loop only** for all VS development (session, records
  installed not recompiled, harvest, `records.vs check` stale 0 ·
  doubled 0). Landings through stream 1 onto the integration branch
  (`claude/zealous-lamport-t99phl`); main is stopped.
- **CP33 direction:** toolchain tools are `.vs` tools. Every new
  tool in this plan is a `.vs` file under `toolchain/` or a
  `vs.toolchain.*` namespace. The one exception is engine A's
  Starlark, which is host-Bazel configuration living in the
  `rules_vs` repo — it is not a VS toolchain tool and never enters
  the VS tree's `toolchain/`.
- **Pure VS (John, 2026-11-28):** nothing in this plan builds on
  the old Python/bash originals. Where a step exists as twins, the
  `.vs` twin is the live one — `toolchain/records.vs` is the
  records tool of record (its `check` verb is the records gate),
  `toolchain/session-start.vs` is the session entry. New gates are
  `.vs` tools; `scripts/gate-battery` is the tree's existing
  harness and is not extended with bash.
- **Kernel exclusion.** No wave touches the kernel files
  (boot/slab_io/vars/program_runtime/closures), a macro or emitter
  rule other code compiles from, or the records format. The build
  system is ordinary `.vs` library/tool code throughout.

---

## 0. Codebase map — ground truth (read firsthand 2026-11-28)

Checkout: the Wave-0 census was taken at the integration base
`claude/zealous-lamport-t99phl` @
`f739af1e27b7b3ad110ad3982c21c9c5dd690ef9` (2026-11-28), not the
`1brc` checkout this section was first drawn from. The landing
target is the integration branch via stream 1; Wave 0 establishes
the working base (§5, W0-D).

### 0.1 The pieces this build stands on

| Piece | Path | State |
|---|---|---|
| Analyzer | `src/vs/analyzer.vs` (15,216 lines) + `analyzer_scope.vs` | Builds the var-reference graph the capability tagging already plans to run over. Engine B's dirty-set is the same fixpoint family (§3.4). |
| Records system | `records/` (per-namespace dirs, per-definition record files, URL-escaped names), `toolchain/records.vs` (the `.vs` records tool; the Python original is retired and not built on) | Content-hashed per-form units; `records.vs check` reads stale/doubled. The identity layer — **unchanged by this plan**. |
| Fast loop | `toolchain/session-start.vs`: `serve` / `exec` / `prepare` / `harvest` | Records installed, not recompiled; per-host digest-keyed caches under `~/.cache/vs-session` (install bundles + builder `.cwasm` images). This is cache tiers 1–2 in embryo (§3.3). |
| Session | `src/vs/session.vs` (248 lines), `src/vs/src_eval.vs`, `src/vs/src_api.vs` | Where engine B hooks in (Wave 2). |
| vs CLI | `bin/vs` (node launcher) → `bin/valuescript.js` → `scripts/vs-wasm-leg` | `vs test`, `vs run` entry points. New subcommands (`vs build …`) hang off this (§2.3). |
| Host surface | `src/vs/host.vs` (584 lines) | Op families announced via `VS_HOST_OPS` env (net, http, fetch, kv, sql, timer, opfs, idb, worker, prove, random); frames on fd 1, answers fd 0; per-op runtime failure `no host serves op family :x`. The capability plan's §8 convergence target; Wave 6 makes the announcement grant-derived. |
| File surface today | `src/vs/file.vs` (31 lines), `src/vs/fetch.vs` (30), `src/vs/net.vs` (45) + `src/vs/net/*` (10 files, incl. `remote_atom.vs` — deletion already ruled), `src/vs/http/{router,server,url}.vs`, `src/vs/thread.vs` (344), `src/vs/crypto.vs` (180), `src/vs/mmap.vs` | The census's starting namespaces (capability plan §10) and the build census's first real tree. |
| .vs toolchain tools | `src/vs/toolchain/{bake,bytes,callgraph,code,corpus,facts,manifest,seal,sha256,sourcemap}.vs`, `src/vs/toolchain/wasm` reader (used by `callgraph.vs`) | The pattern new tools follow: `{:vs/lang true}`, no host interop in solution code. **`vs.toolchain.wasm` already reads wasm modules in pure VS** — the Layer-2 import checker (Wave 1) is built on it, not on a host script. |
| Toolchain scripts | `toolchain/{bake-cut,byform-link,byform-land,vs-build.vs,session-start.vs,records.vs,kernel-assemble.vs,bake.vs,manifest.vs,merge2.vs,…}` | The ad-hoc build steps the Wave-0 census inventories as would-be targets (202 steps at the census base; no single build driver — the only composed entry is the landing, `vs build --land`). At that base `mint-records`, `pmint.py` and `session-start.py` do not exist; their roles are carried by `toolchain/vs-build.vs` and `toolchain/session-start.vs`. Eleven steps exist twice under one base name (a Python or shell original beside its `.vs` port: `records.py`/`records.vs`, `kernel-records`, `eve-kernel`, `served-stream`, `serving-table`, `wat-port-gen`, `wat-roundtrip`, `gen-net-fixtures`, and the `cljs-ns`/`core-modules` awk twins); the `.vs` twin is the live one everywhere (John's pure-VS directive). `byform-link` already refuses the decommissioned flow. Correction (John, 2026-11-29): what is decommissioned is the python/shell mint/link *implementation* (347 s a relink, ~235 s a mint) — linking itself, static and dynamic, implemented in VS, is the product this plan builds (see the objective above); the session's record-install is dynamic linking, not a way of avoiding links. |
| Test surface | `test/vs/*_test.vs` (`vs test <pattern>`), `test/` suites per area, `scripts/gate-battery` (12 static gates, one exit code, PASS/FAIL rows) | New suites land in `test/vs/build/` (§4); new static gates are `.vs` tools (§4.3) — `gate-battery` itself is not extended. |
| Docs of record | `docs/procedure.md` (§1 fast loop, §3 landing), `docs/build.md`, `docs/testing.md`, `docs/import-dag.md` | `docs/build.md` is rewritten at Wave 3 to describe the two engines; procedure/testing gain sections at the waves that change them. |

### 0.2 The sisters, as they sit

`~/src/cohost` (branch `coord/b11` on this box): sister adapters in
`src/cohost/hosts/` — `basilisp.lpy`, `cljrs.cljrs`, `cljs.cljs`,
`cljw.clj`, `jank_host.jank`, `java.clj`, `jolt.clj`, `jvm.clj`,
`lg.lg`, `phel.phel`/`phel_host.php`, `auto.cljc`. Shim layer:
`src/cohost/shim.cljc` + `shim_names.clj` — the Layer-1 tag source
for stock-Clojure legs. Sisters are built today by ad-hoc scripts
(`src/cohost/build.clj`, `build_jank.clj`); there is no per-sister
build description. **`src/cohost/aot.cljc` (the basis-keyed AOT
cache) is not in this checkout's branch** — it is on cohost main
per memory (2026-11-14). Wave 0 reconciles which tree the cache
generalization (§3.3) is written against.

VS hosts: `hosts/{cloudflare,eve-mmap,jvm}` — the frame hosts whose
`VS_HOST_OPS` announcements Wave 6 derives from grants. At the
census base the tree also carries `hosts/teavm-sister/` (a
Python/wasmtime embedder for a TeaVM wasm-gc image; a host
runtime, out of scope as a build step — the sister's own build
story belongs to the TeaVM reconciliation lane) and
`hosts/lpy/` (the basilisp sister host runtime, likewise not a
build step).

### 0.3 What does not exist yet (the build list, in one view)

- No `bazel`/`bazelisk` binary on hatch (`which` verified
  2026-11-28). Java is present (`~/.local/bin/java`); Go is not on
  hatch. `wasm-tools` and `wasmtime` 45.0.1 are present
  (`~/.local/bin`) — transition tooling for Layer 2 only.
- No Bazel anything in any tree: no `bazel.vs.edn`, no BUILD files,
  no Starlark, no `rules_vs`.
- **TeaVM sister host at the census base:** `hosts/teavm-sister/`
  exists (a Python/wasmtime embedder for a TeaVM wasm-gc image).
  It is a host runtime, not a build step of this tree; the
  sister's own build story belongs to the TeaVM reconciliation
  lane (W0-C). Endive / the in-guest runner tree is not claimed
  by the census (W0-C's report). Every TeaVM/endive-facing item in
  this plan remains specified against the shape in memory (VS
  primary, sister same-thread lazy, shimmed calls never wake the
  sister, endive interpreter carriable / AOT backend not) and
  gated on the Wave-0 reconciliation report (W0-C) before its
  wave starts.
- Vendored eve inside VS: this tree (the integration / census
  base) carries eve through `toolchain/eve-kernel*` +
  `src/vs/eve_constants.vs` / `eve_disk.vs` and the `vendor/eve`
  layout of the Nov-26 layering ruling. Engine B's graph home
  (§3.4) is specified against the Eve atom API (`eve.alpha`) so
  it survives either layout.

---

## 1. What gets built — the seven components

1. **The model** — `bazel.vs.edn` schema, target graph data,
   `bazel.lock.edn`. (§3.1, §3.2)
2. **Keys & units** — the action-key function; per-sister native
   record digests rolled into ns-unit digests. (§3.3)
3. **The CAS** — three tiers over one key space; trust tiers as
   key namespaces. (§3.3)
4. **Engine B** — session-held graph, dirty-set + pruning,
   in-process VS-leg execution, dispatch, install/reload. (§3.4)
5. **Engine A** — host Bazel: Bzlmod workspace, generated Starlark,
   `rules_vs`, resolver bridges, `sister_runtime` targets. (§3.5)
6. **The capability projection in the build** — Layer-1 taggers per
   sister, Layer-2 import proof, drift rule, per-leg budgets,
   action grants in keys, jar manifests. (§3.6)
7. **Packaging & execution** — `vs_wasm_jar`, basis-keyed JIT
   cache (grant shape in the key), endive runners. (§3.7)

Dependency spine: 1 → 2 → 3 → 4 (engine B VS leg) and 1 → 2 → 5
(engine A); 6 layers onto both as its waves land; 7 last. The
`vs.cap` registry is a *prerequisite input* to 6, owned by the
capability plan (its Phase 1) — Wave 0 of this plan freezes the
registry file as the shared vocabulary (many-body M0) without
building the capability plan's carriers.

---

## 2. Change surface — exact files

### 2.1 New files in the VS tree

Namespaces (all `{:vs/lang true}`, fast-loop developed):

| File | Namespace | Contents |
|---|---|---|
| `src/vs/toolchain/build_model.vs` | `vs.toolchain.build-model` | `bazel.vs.edn` reader + schema validation; target graph as data (labels, configured instances); `bazel.lock.edn` read/write. |
| `src/vs/toolchain/build_keys.vs` | `vs.toolchain.build-keys` | Action-key function; unit digests (record-set → ns digest; per-sister native record digests, §3.3); key component serialization (canonical EDN → sha256 via `vs.toolchain.sha256`). |
| `src/vs/toolchain/build_gen.vs` | `vs.toolchain.build-gen` | The census/generator (gen_srcs analog): walks source roots, reads ns forms, emits one target per namespace per applicable sister (from `#?` features), `:unit :ns` default; EDN holds overrides only. |
| `src/vs/toolchain/build_proof.vs` | `vs.toolchain.build-proof` | Layer-2 checker on `vs.toolchain.wasm`: import extraction → capability sets via the WIT/frame mapping tables; drift-rule comparison. |
| `src/vs/toolchain/build_cas.vs` | `vs.toolchain.build-cas` | CAS client: tier-2 disk layout (§3.3), tier-3 REAPI/HTTP remote, trust-tier namespaces, promotion. |
| `src/vs/build_engine.vs` | `vs.build-engine` | Engine B core: graph atom, edit → dirty-set → prune → action plan; action log; dispatch (§3.4). |
| `src/vs/build_dispatch.vs` | `vs.build-dispatch` | Dispatch routes: host-Bazel client (CLI + BEP stream parse), REAPI cache-only route, in-guest endive route with tool-world check. |
| `src/vs/build_install.vs` | `vs.build-install` | Artifact install into live sisters; `:reload` policy; pending-reload notes. |

Tools (`.vs`, under `toolchain/`, CP33-conformant):

| File | Role |
|---|---|
| `toolchain/build-census.vs` | Wave-0 census tool: inventories current build steps as would-be targets; emits `build/census.edn`. |
| `toolchain/build-gen.vs` | CLI wrapper over `build_gen`: regenerate targets; `--check` mode for the stale-tree gate. |
| `toolchain/build-starlark.vs` | Engine-A generator: `bazel.vs.edn` + generated targets → `BUILD.bazel`/`MODULE.bazel` fragments into the generated tree, stamped with the EDN digest. |
| `toolchain/build-proof.vs` | CLI wrapper over `build_proof`: prove a module/jar; used by packaging and the drift gate. |
| `toolchain/build-lock.vs` | Lockfile tool: resolve (via the per-ecosystem resolvers), write/verify `bazel.lock.edn`; caps-diff mode for the D2 program gate. |

Project files (in each consuming project; VS itself is the first):

| File | Role |
|---|---|
| `bazel.vs.edn` (repo root) | The project's build description (§3.1). VS's own is authored in Wave 1 from the census. |
| `bazel.lock.edn` (repo root) | Resolved, digested pins across all ecosystems + per-target action keys census. |
| `build/` (dir) | Generated, checked-in build state: `census.edn`, generated targets EDN. (Starlark generated tree lives repo-side under `bazel/gen/`, §3.5.) |

### 2.2 New files outside the VS tree

| Path | Contents |
|---|---|
| `~/src/rules_vs/` (new repo) | Engine-A Starlark: `vs_library`, `vs_wasm_jar`, `teavm_library`, `jank_library`, `basilisp_library`, `glojure_library`, `sister_runtime`; the persistent-worker protocol impl; `@deps`-style module extensions (tools.deps, pip lock, go modules). |
| Venue/cache host | `bazel-remote` deployment (Wave 5) + output-base budget/GC policy config; Bazelisk + Bazel 8.x install on the build venue (Wave 3, J or bilbo/frodo — never hatch for heavy legs). |

### 2.3 Modified files (and only these)

| File | Change | Wave |
|---|---|---|
| `src/vs/session.vs` | Engine-B hooks: after each eval batch, hand changed-form digests to `vs.build-engine`; surface action-log + pending-reload notes in the session's report channel. No change to eval semantics. | 2 |
| `src/vs/host.vs` | Convergence (capability plan §8): add the build-time required-families manifest + `check-world!` startup comparison; `VS_HOST_OPS` value becomes grant-derived at launch (the string format stays — hosts keep working). Per-op failure remains as the backstop. | 6 |
| `toolchain/session-start.vs` | Minimal: expose the session's cache dir + builder image digest to engine B as its tier-1/2 roots (env handoff only — a data handoff, no new logic in the session entry). | 2 |
| `scripts/gate-battery` | Not modified. New gates are `.vs` tools (§4.3); the battery's existing gates run as the tree's own harness. | — |
| `docs/build.md` | Rewritten at Wave 3 (two engines), extended at 5–7. | 3 |
| `docs/testing.md`, `docs/procedure.md` | New sections naming the build gates and the landing shape for build-system changes (records churn note, §6). | 2, 7 |
| `src/cohost/src/cohost/aot.cljc` (cohost repo, main) | Generalize the basis key from boot artifacts to all actions — done as a cohost-side change through cohost's own route, only if Wave 2's measurement says engine B's tier-2 should *be* this cache rather than sit beside it (decision point DP-2, §7). Default: sit beside it; no cohost edit. | 2 (decision) |

**Explicitly not modified:** `src/vs/analyzer.vs` (engine B
consumes the var graph as-is; the one-graph-vs-two fork is DP-1,
§7, decided by Wave-2 measurement — an analyzer edit is authorized
only by that decision), `src/vs/core.vs`, all kernel files, the
records format and `toolchain/records.vs` (the census *reads*
the records tool's rules; nothing changes them), `deps.edn` (stays
deliberately empty — VS is still consumed as toolchain + sources),
sister adapter files in cohost (they become *described* by
`sister_runtime` targets; their code is untouched until a sister's
own lane changes it).

### 2.4 First changes, in order (what a lane touches on day one)

1. `build/census.edn` + the census tool (W0-A) — pure addition.
2. `src/vs/cap.vs` registry freeze (W0-B, from the capability
   plan's §1.1 — registry data only, no protocols yet).
3. `bazel.vs.edn` for VS itself, authored from the census (W1-A).
4. `src/vs/toolchain/build_keys.vs` + its determinism suite (W1-B).
Nothing in the compiler, linker, or session changes before Wave 2.

---

## 3. Data formats and core algorithms

### 3.1 `bazel.vs.edn` schema (v1)

As sketched in the Bazel scope §5, now normative. Keys:

- `:bazel/version` — `1`.
- `:module {:name :version}`.
- `:deps` — per-ecosystem *requests* (unresolved): `:maven`,
  `:pip`, `:go`, `:npm` vectors in each ecosystem's native
  coordinate syntax. Resolvers run at lock time only.
- `:sisters` — map sister-kw → `{:runtime :version …}`; a sister
  named here is a platform in the graph.
- `:targets` — **overrides only** (generated targets live in
  `build/targets.edn`): each `{:label :rule :unit :caps :deps …}`
  with per-sister budget maps `{:caps {:vs #{} :lpy #{…}}}`.
- `:cache {:remote :instance}` — tier-3 endpoint + trust instance.
- `:reload` — per-namespace reload policy defaults (§3.4).

Validation (`build-model/validate`): labels parse; every `:deps`
edge resolves to a generated or override target; `:unit` ∈
`#{:ns :record :lib}`; `:caps` values are sets of registry names
(checked against `vs.cap/capabilities` — unknown name = error,
which is what makes the registry the single vocabulary).

### 3.2 `bazel.lock.edn`

One file, all ecosystems: `{:resolved {<eco> {<coord> {:version
:digest :source}}}` + `{:targets {<label> {:units {<unit-id>
{:digest :records […]}}}}` + `{:caps {<label> {<sister> #{…}}}}`
(the Layer-2 proven sets per leg — this is the file the D2
program-mode gate diffs) + `{:generated-digest}` (the Starlark
tree stamp). Locking is a foreground, user-visible act (REPL dep
adds propose the diff, Bazel scope §7).

### 3.3 Keys, units, CAS

**Native record per sister** (the digest that rolls up):

| Sister | Native record | Digest of |
|---|---|---|
| VS | the record | existing record digest (unchanged) |
| TeaVM/Java | class | canonical class-file bytes (constant-pool sorted? — no: bytes as emitted; determinism is the sister's admission proof, §4.2) |
| Basilisp/Python | module | compiled-form bytes (`.pyc`-equivalent canonical form the wasm-CPython compile emits) |
| Glojure/Go | package | export-data bytes |
| Jank/C++ | object/module | wasm module bytes |

**Unit digest** = `sha256(canonical-edn {:unit :ns|:record|:lib
:sister <kw> :records <sorted native digests> :srcs <sorted
source digests>})`. Record-level pruning inside an ns unit: a
recompiled unit whose *relevant record subset* digests are
unchanged prunes the dependents that only reach those records —
the engine tracks record→unit and unit→dependents as two maps.

**Action key** = `sha256(canonical-edn {:rule <kw+version> :tool
{:id :digest} :cmd <canonical argv> :env <sorted declared env>
:inputs <sorted unit digests> :sister <configuration> :unit
:grant <capability set + facet detail>})`. The grant is in the key
(many-body §5): same inputs under a wider grant is a *different
action* and a different cache entry. Canonical EDN = the
serialization `vs.toolchain.build-keys` defines once (sorted maps,
no whitespace variance); both engines and the Starlark side (via a
checked-in key table the generator emits) use it — key equality
across engines is a Wave-3 gate, not a hope (§5, W3 gate).

**CAS layout.** Tier 1: session memory (installed records /
artifacts). Tier 2: disk, content-addressed:
`~/.cache/vs-build/cas/<sha256>` + `ac/<action-key>` → result
manifest (output digests, log digest, exit). Tier 2 sits *beside*
`~/.cache/vs-session` and `~/.cache/cohost/aot/` (same basis-key
discipline; DP-2 decides merger). Tier 3: bazel-remote (CAS+AC
over REAPI; deployment HELD — §5 Wave 5: until a dedicated
artifact repo exists, tier 3 remains the local-directory stub
and git + tier 2 are the cache story) with **trust-tier instance names**: `team/main`
(writers: CI + no-network actions), `team/fetch` (networked/fetch
actions write here only), `team/local` (untrusted/local-only).
Promotion: an action's result is written to the highest tier its
grant tier may write; reads fall through 1→2→3.

### 3.4 Engine B — the session engine

State: one Eve atom (via `eve.alpha`) holding
`{:targets {label → target} :units {unit-id → {:digest :records}}
:actions {key → {:state :hit|:built|:failed :outputs}} :sources
{path → digest}}`. The graph is data; an edit batch is one
transaction.

Edit flow (per session eval batch):
1. Session hands engine B the changed forms' namespaces +
   new source digests (session.vs hook, §2.3).
2. Dirty-set: reverse-transitive closure over the unit graph,
   seeded by changed units, **change-pruned**: recompute each
   dirty unit's digest as its actions complete; a unit whose
   digest is unchanged removes its dependents from the dirty set.
   The var-graph fixpoint is the analyzer's existing machinery
   reused at unit granularity — engine B keeps a unit graph
   *derived from* the var graph, synced at each batch (DP-1
   measures whether derivation stays cheap; if not, the analyzer
   grows a unit-graph export — the only analyzer change this plan
   ever contemplates, and only on that evidence).
3. Plan: dirty units → actions, topologically ordered, each keyed
   (§3.3). VS-leg actions execute in-process: install records via
   the session's own install path (the fast loop, formalized —
   same code path `session-start.vs` uses at startup).
4. Sister-leg actions: CAS lookup (tiers 1→3) → hit: install
   (§3.4 reload) → miss: dispatch (§3.5 routes) → on completion,
   CAS-put + install.
5. Action log: every action appends `{:label :key :tier
   :hit|:built :ms}` to the session's log — the REPL-time build
   log whose shape Wave 2's gate compares against a Bazel log.

Reload semantics: a rebuilt sister artifact re-links into its
sister runtime in the same thread. Policy per namespace
(`:reload` in `bazel.vs.edn`, default `:wait-crossing`): an eval
that crosses to a namespace with a pending rebuild waits for that
namespace's actions; unrelated evals proceed; `:proceed-stale`
opts a namespace into old-artifact evals with a pending-reload
note in the result. (Default is the scope's working assumption —
§7, open question 8 there; flagged for John's confirmation at
Wave 6, not silently settled.)

Failure shape: ex-info `{:label :key :tier :log-tail}` rendered
like a failed eval. No separate build console.

### 3.5 Engine A — host Bazel

- Bazel 8.x via Bazelisk, Bzlmod only (WORKSPACE is gone in 9;
  nothing here may depend on it). Warm server on the build venue.
- **Generated Starlark:** `build-starlark.vs` emits, per project,
  `bazel/gen/BUILD.bazel` fragments + `MODULE.bazel` extension
  calls, each file headed `;; generated from bazel.vs.edn
  <digest> — do not edit`. The stale-tree gate (§4.3) regenerates
  and diffs in CI.
- **rules_vs** (Starlark, in its own repo): rules per the Bazel
  scope §6. `vs_library`'s action runs a **persistent worker**:
  the VS session process (`session-start.vs serve`) speaking the
  WorkRequest JSON protocol — the fast-loop session *is* the
  worker; multiplexing on, keyed by classpath+input digests
  exactly as rules_clojure's worker does.
- **Resolver bridges** (module extensions): tools.deps over
  `deps.edn` → `@deps` (java_import targets, rules_jvm_external
  naming); pip lockfile → `@pip`; go modules → Gazelle-analog
  generated targets (`@go`). Resolvers never run at build time —
  extensions run at fetch, against `bazel.lock.edn` pins, and a
  pin/digest mismatch is a fetch failure.
- **`sister_runtime` targets:** TeaVM runtime, endive, wasm
  CPython, glojure runtime, jank runtime — each a target with
  `{:version :platform}` configurations, built once, distributed
  through the CAS. A session *downloads its sisters*; "sister
  available in this thread" becomes a lockfile fact.
- **Output-base discipline (fleet lesson, J disk):** one output
  base per venue, `--output_base` pinned to the big disk, a size
  budget + GC policy (bazel `gc` cron + max-age) from Wave 3 day
  one — not after the first 100% page.

### 3.6 The capability projection inside the build

Vocabulary: `vs.cap/capabilities` (frozen W0-B). Mechanisms:

- **Layer 1 taggers** (planning truth): VS/Clojure — the
  capability plan's analyzer tagging (its Phase 3) consumed as a
  library by `build-model` (budgets read the same `:caps`
  metadata). TeaVM — JDK-API→capability table + shim index (the
  index is a `teavm_library` output: which Java surface the
  artifact provides; only crossing calls are analyzed). Basilisp —
  import/call analysis table for the Python stdlib surface;
  `subprocess` → finding. Glojure — package-import table;
  `os/exec` → finding. Jank — declared in `bazel.vs.edn` only.
  Tables live as data: `src/vs/toolchain/build_tags_{java,py,go}.edn`
  (checked-in data files, versioned with the rules).
- **Layer 2 proof** (`build_proof`): imports extracted from the
  built module (pure-VS wasm reader); WASI imports map directly;
  frame-host ops map through the capability plan's convergence
  table; **unknown import = build failure**. Component legs:
  `wac` composition type-checks the join (host-side, transition;
  the `.vs` checker remains the guarantee for core legs).
- **Drift rule:** per target per leg — `proven ⊆ inferred`
  required; `proven ⊄ inferred` = build failure naming the
  capability and the import that proved it; `inferred ⊋ proven`
  is reported as budget headroom in the lock census, not an error.
  The proven set is what ships (lockfile `:caps`, jar manifest).
- **Budgets:** target `:caps` per sister (§3.1), enforced at
  Layer 1 (analysis; D2 hard error for libraries) and re-checked
  at Layer 2 (packaging). Programs: lockfile gate (CI diffs
  `:caps` in `bazel.lock.edn`).
- **Action grants:** every action's grant (§3.3) is computed from
  its rule's declaration: compile actions get read-inputs /
  write-outputs facets only; fetch actions get
  `wasi:http`/`wasi:sockets` and the `team/fetch` trust tier.
  Engine A maps grants to spawn strategies + execution
  properties; engine B maps them to the literal WASI grant of
  the in-guest tool instance. **Tools are targets with caps:** a
  wasm tool's declared world is checked against the session
  grant before in-guest dispatch; on refusal, engine B produces
  the explanation (`this action can't run in-guest: its tool
  needs wasi:sockets, session grant has none — dispatching to
  host Bazel`) and takes the host route (Wave 6 gate).

### 3.7 Packaging & execution

- **`vs_wasm_jar`**: one jar per target containing every leg's
  wasm + VS records + `META-INF/vs/artifact.edn` (label, per-leg
  action keys, per-leg digests, sister+version) +
  `META-INF/vs/caps.edn` (per-namespace per-leg proven sets,
  aggregate world, analyzer versions) + TeaVM shim indexes.
  Identity = tuple of leg action keys. Consumer ingestion: a
  jar's caps enter the consumer's fixpoint as declared leaf
  facts (`build-model/read-jar-manifest`).
- **JIT cache:** key `(module digest, runtime+version, target
  platform, grant shape)` → native artifact, stored in the
  tier-2 basis cache layout. Grant shape is in the key
  (many-body §10.5 — omitting it is the known bug shape).
- **Runners:** endive-on-JVM (JIT), wasmtime (host), endive-in-
  TeaVM inside VS (interpreter-grade, dynamic loading / REPL
  legs). All three instantiate legs with manifest world ∩ local
  policy. Endive JIT performance is *measured* at Wave 7 on a
  real leg before any performance claim (many-body §10.3).

---

## 4. Testing strategy (applies to every wave)

### 4.1 Gate taxonomy

Every lane names its gate before it starts; a lane is done when
its gate is green, not when its code is written. Gate kinds:

- **Suite gates** — `vs test <pattern>` suites under
  `test/vs/build/` (new dir): `build_keys_test.vs`,
  `build_model_test.vs`, `build_gen_test.vs`,
  `build_proof_test.vs`, `build_cas_test.vs`,
  `build_engine_test.vs`, plus per-rule suites as rules land.
- **Determinism proofs** — build twice (different dirs, different
  order), compare digests. Required per sister compiler before
  that sister's outputs may write tier 3 (the Griffin anon-fn
  lesson). Harness: `test-fixtures/build/twice.sh` driven by a
  `.vs` checker.
- **Key-equality proofs** — same target keyed by engine A,
  engine B, and the Starlark generator's key table: three
  computations, one key. The one-model proof; Wave 3 gate.
- **Negative gates** — drift-rule failure on a doctored module;
  budget hard-error on a violating library; unknown-import
  failure; grant-refusal explanation. Each is a fixture + an
  expected ex-info shape, asserted in suite.
- **Cache proofs** — second build/run is all hits, asserted from
  the action log (not wall-clock): every action `:hit` with tier
  named.
- **Standing gates, every landing** — the form's own tests,
  `records.vs check` stale 0 · doubled 0, `scripts/gate-battery`
  green, museum rows for anything perf-adjacent (engine B's
  edit path is perf-adjacent by definition).

### 4.2 Fixtures

`test-fixtures/build/` holds the miniature many-body project —
**the miniature**: one `.cljc` library (`mini.core`) with a Java
dep (a tiny Java class using `java.time` + `java.nio.file`), a
Python dep (a tiny module using `pathlib` + `time`), a Go dep
(a tiny package using `net/http`), and a VS-only namespace —
small enough that every wave's end-to-end gate runs it in
minutes, complete enough that every leg, tagger, and manifest
has something real to chew on. Waves extend it; nobody gates on
a project that exists only in their lane.

### 4.3 New static gates (`.vs` tools, per the pure-VS constraint)

- `check-build-gen-fresh` — generated targets + Starlark tree
  regenerate byte-identical from `bazel.vs.edn` (Wave 1/3).
- `check-action-key-determinism` — key census over the VS tree's
  own targets is stable across two runs (Wave 1).
- `check-caps-drift` — every wasm artifact in the tree has a
  proven set on file and `proven ⊆ inferred` holds (Wave 4).
- `check-build-lock` — `bazel.lock.edn` verifies against sources
  + manifests (Wave 4).

### 4.4 Venue discipline (standing rules, applied)

Local runs ≤10 s stay local; anything heavier is filed to a
venue (J / bilbo / frodo) through the job agent, one big job at
a time. Host-Bazel work (Wave 3+) never runs its server on
hatch. Every gate that needs a venue names the venue in its
lane card.

---

## 5. The waves

Waves are sequential at their gates; lanes inside a wave run in
parallel (each lane = one agent, its own fresh worktree, fast
loop, per procedure.md). A wave starts only when the previous
wave's gate is green **and** its named external dependencies
(reconciliations, the capability plan's registry) are in hand.

### Wave 0 — Ground truth & vocabulary freeze

*Purpose: nobody builds on a shape-level guess. Pure addition;
no behavior changes anywhere.*

| Lane | Work | Gate |
|---|---|---|
| **W0-A Census** | `toolchain/build-census.vs` + run it over VS/cohost/eve: every current build step (toolchain scripts, cohost `build.clj`/`build_jank.clj`, eve builds, landing steps) as a would-be target with declared inputs/outputs/tool; out-of-scope steps named with reasons. Output `build/census.edn` + a human summary in `docs/build.md` (appendix). | Census covers every build step found by an independent grep sweep of the three trees, or names it out of scope. |
| **W0-B Vocabulary** | Freeze `src/vs/cap.vs` registry data (capability plan §1.1, 30 standard + provisionals + `vsx:*`) as a landed file; `build-model`'s name validation reads it from here on. Registry only — no protocols, no carriers (those stay the capability plan's Phase 1). | File landed; a test asserts the 30 standard names + counts; every later doc references this file, no second list exists. |
| **W0-C TeaVM/endive reconciliation** | Against the many-body line's real tree: where TeaVM/endive live, their build steps (fed into W0-A's census), endive interpreter-vs-AOT surface as actually built, the shim index's real shape. Report only — no code. | Report names exact repos/branches/paths for every TeaVM-facing claim in the scopes; any claim that dies is banked as a correction to the scopes. |
| **W0-D Base & cache reconciliation** | Establish the working base: integration-branch checkout state for build work, records state verified (`records.vs check`); cohost `aot.cljc` located on its real branch; DP-2 evidence gathered (tier-2 beside vs merged). | Base checkout named + records clean; aot.cljc's home branch named; DP-2 evidence filed. |

**Wave 0 exit:** census + registry + both reconciliations
landed. Anything TeaVM-shaped is now firsthand or explicitly
still-open.

### Wave 1 — The model in code (pure, additive)

*Purpose: the EDN, the keys, the generator, and the proof
checker exist and are proven — before any engine consumes them.*

| Lane | Work | Gate |
|---|---|---|
| **W1-A Model** | `build_model.vs` (schema §3.1/§3.2, validation incl. registry-name check) + VS's own `bazel.vs.edn` authored from the census + `build-lock.vs` skeleton (write/verify lockfile; resolution stubbed to today's pins). | `build_model_test.vs` green; VS's own EDN validates; lockfile round-trips byte-identical. |
| **W1-B Keys & units** | `build_keys.vs`: canonical EDN, unit digests for all five sister record kinds, action keys (§3.3). | `build_keys_test.vs` green incl. cross-process determinism (same inputs keyed in two sessions = same key); `check-action-key-determinism` gate added and green. |
| **W1-C Generator** | `build_gen.vs` + `build-gen.vs` tool: ns-form walk → targets (per sister from `#?`), overrides merge, `build/targets.edn` emission. | Generated targets for VS's own tree match a hand-checked sample (10 namespaces across `vs/`, `vs.net/*`, `vs.http/*`) exactly; regeneration is byte-stable; `check-build-gen-fresh` (targets half) green. |
| **W1-D Proof checker** | `build_proof.vs` on `vs.toolchain.wasm`: import extraction, WASI + frame-op mapping tables, proven-set output; CLI `build-proof.vs`. Transition cross-check vs `wasm-tools component wit` / import dumps on host. | On every wasm artifact in the current tree: proven set produced; cross-check against wasm-tools agrees on 100% of imports (disagreements are checker bugs or named adapter cases); unknown-import fixture fails the build as specified. |

**Wave 1 exit:** model + keys + generator + proof all green on
VS's own tree. No engine exists yet; nothing about how VS builds
today has changed.

### Wave 2 — CAS tiers 1–2 + engine B, VS leg only

*Purpose: the fast loop, formalized as keyed actions over a real
CAS. This is the first wave that changes how a session behaves —
internally only.*

| Lane | Work | Gate |
|---|---|---|
| **W2-A CAS** | `build_cas.vs`: tier-2 disk layout (§3.3), put/get, result manifests, log storage; tier-3 client stub (reads a local directory as a fake remote until Wave 5). | `build_cas_test.vs` green; put→get round-trip byte-identical; corrupt-entry detection (digest mismatch) proven. |
| **W2-B Engine core** | `build_engine.vs`: graph atom, dirty-set + pruning (§3.4 steps 1–3), action plan + log; DP-1 measurement (unit graph derived from var graph: cost per batch on the real tree). | `build_engine_test.vs` green on synthetic graphs + the miniature's VS leg; pruning proven (edit a leaf form → only its unit + true dependents planned); DP-1 decided on the measurement and recorded. |
| **W2-C Session integration** | `session.vs` hooks + `session-start.vs` env handoff (§2.3): edits flow through engine B; VS-leg actions execute via the session install path; action log visible in the session report. | Scripted REPL session on the miniature: edit → action log shows exactly the expected actions; **second identical session is all tier-1/2 hits** (cache proof from the log); existing session suites unchanged-green; records check clean after harvest of the touched namespaces. |

**Wave 2 exit:** a REPL edit produces a Bazel-shaped action log;
the fast loop's behavior is unchanged for the user (same
sub-second edits, museum rows for the edit path within noise).
DP-1 and DP-2 both decided and recorded.

### Wave 3 — Engine A: host Bazel bootstrap

*Purpose: real Bazel builds the native side; the one-model claim
is proven by key equality.*

| Lane | Work | Gate |
|---|---|---|
| **W3-A Venue Bazel** | Bazelisk + Bazel 8.x on the build venue; output base on the big disk with budget + GC policy; Bzlmod workspace skeleton for the miniature. | `bazel build //mini/...` runs on the venue; output-base size policy in place and documented; nothing Bazel runs on hatch. |
| **W3-B Starlark generator** | `build-starlark.vs` (§3.5) + `check-build-gen-fresh` extended to the Starlark tree. | Generated tree from the miniature's EDN builds; hand-edit to the EDN → gate goes red; regenerate → green. |
| **W3-C rules_vs core** | `vs_library` (persistent worker = VS session over WorkRequest JSON) + `@deps` tools.deps bridge in `~/src/rules_vs`. | Miniature's VS leg builds under Bazel; worker reuse proven (second build = worker hit, no session restart); **key-equality proof: engine A, engine B, and the generator's key table produce identical action keys for every miniature target.** |
| **W3-D Sister runtimes** | `sister_runtime` targets: endive, wasm CPython, glojure runtime (TeaVM runtime added when W0-C's tree is in hand). | Each runtime builds once on the venue, lands in tier 2/3-shaped CAS layout, and is *fetched* by a clean workspace (no local build) — sister-as-artifact proven. |

**Wave 3 exit:** the miniature builds end-to-end under host
Bazel; second build all cache hits; the three-way key-equality
proof is green. `docs/build.md` rewritten.

### Wave 4 — Sister rules + Layer 1 + drift

*Purpose: every leg of the miniature builds, is tagged, is
proven, and ships under budget.*

| Lane | Work | Gate |
|---|---|---|
| **W4-A TeaVM rule** | `teavm_library` + shim index emission + Java Layer-1 tagger (JDK-API table as data). Determinism proof for TeaVM output. | Miniature's Java dep builds to wasm; shim index lists exactly its crossing surface; tagger's inferred set ⊇ proven set; build-twice digests equal. |
| **W4-B Basilisp rule** | `basilisp_library` (compile on wasm CPython) + Python Layer-1 tagger; `subprocess` finding fixture. | Miniature's Python dep compiles; finding fixture reports `subprocess` as a finding, not a tag; determinism proof green. |
| **W4-C Go + jank rules** | `glojure_library` (rules_go + Gazelle-analog generation) + Go tagger; `jank_library` with declared caps (rules_cc/foreign_cc; LLVM as cached toolchain target). | Miniature's Go dep builds; `os/exec` finding fixture fires; jank target builds with declared caps and Layer-2 proof only. |
| **W4-D Drift + budgets** | Drift rule wired into packaging path; per-leg budgets (D2) enforced at analysis + proof; `check-caps-drift` + `check-build-lock` gates live; lockfile `:caps` populated for the miniature. | Doctored-module fixture (extra import) fails the build naming the capability; budget-violating library fixture hard-errors; the miniature's lockfile shows proven sets per leg. |

**Wave 4 exit:** one real multi-sister library — the miniature,
grown-up — builds all legs in parallel under one graph, one
lockfile, budgets enforced, drift enforced.

### Wave 5 — Remote cache + trust tiers — bazel-remote deployment HELD (John, 2026-11-29)

*Hold: W5-A's bazel-remote deployment is HELD per John's
2026-11-29 position. Tier 3 remains the local-directory stub
(a directory read as a fake remote); no remote-cache service,
credentials, or mTLS work is built ahead of a dedicated
artifact repo. Records committed in git + the tier-2 disk CAS
are the cache story until then. The trust-tier instance names
below remain the model, served by the stub.*

| Lane | Work | Gate |
|---|---|---|
| **W5-A bazel-remote — HELD** | Deployment (venue or small host), instance namespaces per trust tier (§3.3), CI writer / dev reader credentials, mTLS. | Cold machine (clean tier 2) builds the Wave-4 project from tier 3 in download-bound time; action log shows tier-3 hits. |
| **W5-B Grants in keys, live** | Action grants (§3.6) computed on both engines; fetch actions confined to `team/fetch`; read-only dev credentials cannot write `team/main` (negative test). | Poison-tier test: a fetch-tier entry cannot be served as a `team/main` hit; grant-widening a rule changes its keys (old entries unreachable). |

**Wave 5 exit:** Griffin's headline reproduced in our terms —
a cold machine builds from cache; trust tiers are enforced, not
documented.

### Wave 6 — Engine B, sister legs at the REPL

*Purpose: John's REPL experience — edit a namespace, watch
exactly the dependent legs across all sisters rebuild + reload.*

| Lane | Work | Gate |
|---|---|---|
| **W6-A Install + reload** | `build_install.vs`: cache-first install into live sisters, `:reload` policy (§3.4), pending-reload notes. | Edit a namespace with a `:lpy` dependent in a live session: exactly that leg rebuilds + reloads; unrelated namespaces untouched (action log proof). |
| **W6-B Host dispatch** | `build_dispatch.vs` Bazel route: session → CLI/BEP → notifications in the session channel (building / cached / failed + log). | A cache-missing TeaVM action dispatched from the REPL completes via host Bazel and installs; BEP events surface as session notifications. |
| **W6-C In-guest actions** | Endive route: Basilisp compile actions execute in-process; tool-world check against session grant; `host.vs` convergence (§2.3) lands here (grant-derived `VS_HOST_OPS`, `check-world!`). | In-guest compile of the miniature's Python leg succeeds under grant; **grant-refusal fixture produces the §3.6 explanation verbatim and falls back to host dispatch**; `check-world!` catches a host/program world mismatch at startup instead of per-op. |

**Wave 6 exit:** the full REPL loop across sisters works on the
miniature; reload default (`:wait-crossing`) confirmed or changed
by John with the working system in front of him.

### Wave 7 — Packaging & execution points

| Lane | Work | Gate |
|---|---|---|
| **W7-A Jars** | `vs_wasm_jar` (both engines emit it — key-identical), manifests (§3.7), consumer ingestion of jar caps as leaf facts. | The Wave-4 project ships as jars; a consumer project's world synthesis includes the jar's caps **without re-analysis**; a dep update widening caps diffs in the consumer's lockfile. |
| **W7-B JIT cache + JVM runner** | Basis-keyed JIT cache (grant shape in key); endive-on-JVM execution path; **JIT vs interpreter bench on a real leg (our measurement)**. | Jar runs on a never-built machine from cache + JIT only; bench numbers filed (reach vs performance stated separately, per the evidence rule). |
| **W7-C In-VS runner** | Endive-in-TeaVM interpreted execution inside VS (depends on W0-C tree); grant-at-instantiation from manifests at all three execution points. | **One jar, three execution points** (JVM+endive JIT, wasmtime, VS+endive-in-TeaVM interpreted): identical results, caps enforced at all three — a manifest-violating instantiation attempt fails at each point. |

**Wave 7 exit:** the many-body pipeline is complete end to end:
resolve → generate → analyze → compile per leg → prove →
package → distribute → execute, one graph, one lockfile, one
capability audit.

---

## 6. Landing mechanics for this work

- Every VS-side lane works the fast loop on its own worktree and
  lands through stream 1 per `docs/procedure.md` §3. Build-system
  namespaces are *new* namespaces — each brings a new `records/`
  directory; landings are sized accordingly (a lane's landing =
  its sources + their records, harvested together, check clean).
- Waves 1–2 land as ordinary VS changes (additive namespaces +
  the two small session edits). Wave 3's `rules_vs` lives as a
  directory inside valuescript — decided by John Nov 29 2026
  (not a separate repo, private or public).
- Host-Bazel artifacts (output bases, remote cache) live on
  venues, never in any repo. The J-disk lesson applies: budgets
  and GC are part of the deliverable, not an afterthought.
- Each wave's exit is a *landing-shaped* report: gates green,
  named artifacts, numbers from logs — not staffing.

## 7. Decision points & open questions (with defaults)

- **DP-1 (Wave 2, by measurement):** engine B's unit graph —
  derived from the analyzer's var graph per batch, or a
  maintained second graph with a sync discipline. Default:
  derived; switch only on measured cost.
- **DP-2 (Wave 0/2, by evidence):** tier-2 CAS — beside
  `~/.cache/cohost/aot/` (default) or a generalization of
  `aot.cljc`. No cohost edit unless the evidence says merge.
- **DP-3 (Wave 6, John's call with the system in front of
  him):** reload default `:wait-crossing` vs `:proceed-stale`.
- **Determinism admissions (Wave 4, per sister):** TeaVM and Go
  outputs must pass build-twice before tier-3 writes; a sister
  that fails is tier-2-only until fixed — stated in its rule,
  not discovered in production.
- **Dynamic-reach deps (Wave 4+):** Python/Go deps needing
  dynamic imports become declared-caps artifacts with signed
  manifests (many-body §10.2). Signing policy — who signs, CI
  acceptance of external signatures — is John's call before the
  first such dep is admitted; the drift rule contains them
  meanwhile (proof wins, build fails on widening).
- **Endive JIT claims (Wave 7):** project reporting until W7-B's
  bench. Reach is claimed at Wave 7; performance only as
  measured.
- **Engine B's own caps (standing):** the session engine holds
  fs-over-workspace + network-to-cache/Bazel-endpoints as a
  session grant — stated in its lockfile entry like any other
  program's, so the engine is not an unexamined hole in its own
  system.

## 8. Wave/lane summary

| Wave | Lanes | Hard gate (one line) |
|---|---|---|
| 0 Ground truth | census · vocabulary · TeaVM reconciliation · base/cache reconciliation | Every build step censused or named out; registry landed; TeaVM claims firsthand |
| 1 Model | model · keys · generator · proof checker | All four green on VS's own tree; keys deterministic across processes |
| 2 Engine B (VS leg) | CAS · engine core · session integration | REPL edit → exact action log; second session all hits; DP-1/DP-2 decided |
| 3 Engine A | venue Bazel · Starlark gen · rules_vs core · sister runtimes | Miniature builds under Bazel; **three-way key equality** |
| 4 Sisters + caps | TeaVM · Basilisp · Go/jank · drift+budgets | All legs build; drift + budget negative fixtures fail as specified |
| 5 Remote cache | bazel-remote (deployment HELD, John 2026-11-29 — tier 3 stays the local-directory stub until a dedicated artifact repo exists) · grants live | Cold machine builds from tier 3; poison-tier negative test green |
| 6 REPL, all sisters | install/reload · host dispatch · in-guest actions | Edit → exactly the dependent legs rebuild + reload, in a live session |
| 7 Packaging | jars · JIT cache/JVM runner · in-VS runner | One jar, three execution points, identical results, caps enforced |

Estimated shape: Waves 0–2 are VS-only work in the current
tree's idioms (the riskiest unknown is DP-1's measurement).
Wave 3 is the first venue-heavy wave. Waves 4 and 6 carry the
TeaVM dependency (W0-C). Nothing in any wave requires the
capability plan's carriers/worlds to exist first — this plan
consumes its *registry* (W0-B) and its *tags* (Wave 4, as a
library) only, so the two plans can run their early waves in
parallel and join at the drift/budget gate.
