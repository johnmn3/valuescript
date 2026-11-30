# W3-C PREP — rules_vs core: design (vs_library, persistent worker, @deps bridge, key-equality harness)

Lane: W3-C PREP (rules_vs core), Bazel build-out in VS. Written 2026-11-28 ~21:50 ET on the box, under the
coordinator's 21:40 ET hold (light local prep only; no Bazel anywhere on this box).

Sources read, all on this box:
- Plan: `plan/docs/bazel-plan/IMPL-PLAN.md` @ toby/bazel-plan 5334ddf6 — §2 (files), §3.1–§3.3 (schema, lock,
  keys), §3.5 (engine A), §3.7 (packaging), §4.1–§4.4 (gates, fixtures, venue), §5 Wave 3 row, §6 (landing).
- Brief: `plan/docs/bazel-plan/briefs/W3-C.md` (read in full); sibling briefs W1-B, W2-B, W3-A, W3-B for the seams.
- Base: valuescript `claude/zealous-lamport-t99phl` @ db4f8f98266c59265d7457b0a956b46f9ab2db7c (ls-remote 21:2x ET;
  README.md on toby/bazel-plan supersedes the briefs' f739af1e). Single-branch clone at `vs/`.
- `claude/bazel-w1-keys`: ABSENT at ls-remote (2026-11-28 ~21:25 ET). Keys below are derived from §3.3 as written.
- W3-B's generator output, read (not modified): `claude/bazel-w3-starlark` @ 350289cf — its fixture's generated
  `BUILD.bazel` files fix vs_library's call-site attrs.
- **The rules_clojure scoping report** (`~/workspace/research_notes/bazel-rules-clojure-scoping-20261128-1740/report.md`)
  **is NOT on toby/bazel-plan** (git ls-tree of 5334ddf6 has no research_notes path) and not on this box. The @deps
  design below is from IMPL-PLAN's own text only (§3.5: "tools.deps over deps.edn → @deps (java_import targets,
  rules_jvm_external naming) … resolvers never run at build time … pin/digest mismatch is a fetch failure"; §3.5
  worker "multiplexing on, keyed by classpath+input digests exactly as rules_clojure's worker does"). Nothing here
  claims what that report says.

Where things live (prep; §6 leaves rules_vs's repo home to John at Wave 3 start): `proto/` (local git, no remote).
Nothing is added to the valuescript tree.

## 1. vs_library — the rule (`proto/rules_vs/vs/defs.bzl`, `providers.bzl`)

Call site (exactly W3-B's emission): `vs_library(name, ns, srcs, deps, sisters, unit)`, loaded from
`@rules_vs//vs:defs.bzl`.

| attr | type | meaning |
|---|---|---|
| `ns` | string, mandatory | the namespace |
| `srcs` | label_list (.vs .cljc .clj) | its source file(s) |
| `deps` | label_list, providers `[VsInfo]` or `[JavaInfo]` | required vs_library targets; `@deps//:<artifact>` java_imports |
| `sisters` | string_list, default `["vs"]` | platforms the generator found; vs_library builds `:vs` only, carries the rest for Wave-4 rules |
| `unit` | `ns`\|`record`\|`lib`, default `ns` | granularity dial (§3.3) |
| `caps` | string_list_dict | §3.1 per-sister budget; carried now, enforced from Wave 4 |
| `_vs`, `_vs_tree` | implicit | `@vs//:tree/bin/vs` launcher + the tree files it reads (`vs.tree(path=…)` extension) |
| `_worker_src`, `_worker_lib` | implicit | `//tools:worker.vs` + `//tools/rvs/*.vs` |

**Inputs of the action (§3.3):** the srcs (→ source digests → the unit digest), each VsInfo dep's `<dep>.vs.unit`
file (→ `:inputs`), the worker source (→ `:tool :digest`), declared env `{"VS_ENGINE" "wasmtime"}` (→ `:env`).
`:cmd` is the LOGICAL argv `["vs_library" "--leg" "vs" "--label" L "--ns" N "--unit" U]`, never the executed one
(see §6 Q5). `:grant` is the compile grant `{:caps #{} :facets {:fs {:read :inputs :write :outputs}}}` (§3.6:
compile actions get read-inputs/write-outputs only).

**Outputs (each declared; jar-shaped tree so Wave 7 is a zip, not a redesign):**

| output | content | §3.7 shape |
|---|---|---|
| `<name>.vsjar/vs/<ns>.vs.leg` | the VS-leg artifact. PREP: a STUB unit record `{:vs/leg-artifact :stub :label :ns :unit :unit-digest :srcs [[path digest]] :records []}`. Real body: the session-installed leg (W2-C install path) | the jar's "every leg's wasm + VS records" slot |
| `<name>.vsjar/META-INF/vs/artifact.edn` | `{:vs/manifest 1 :label :legs {:vs {:action-key :digest <artifact sha256> :unit-digest :sister {:id :vs :version "db4f8f98" :platform :wasm32-wasi}}} :identity [<leg action keys>]}` | label, per-leg action keys, per-leg digests, sister+version; identity = tuple of leg keys |
| `<name>.vsjar/META-INF/vs/caps.edn` | `{:vs/manifest 1 :label :caps/status :pending-w4 :namespaces {"<ns>" {:vs {:proven #{} :inferred #{}}}} :aggregate-world #{} :analyzers {:layer1 nil :layer2 nil}}` | per-ns per-leg proven sets, aggregate world, analyzer versions — **caps leaf facts empty-but-present** |
| `<name>.vs.unit` | the §3.3 unit digest, one hex line | dependents' `:inputs` |
| `<name>.vs.key.edn` | `{:label :leg :vs :key}` | engine A's column of the key-equality table |

`:caps/status :pending-w4` is deliberate: an empty `:proven #{}` alone would read as "proven to need nothing" to a
consumer ingesting it as a leaf fact (`build-model/read-jar-manifest`). Wave 4's taggers flip the status to
`:proven` when Layer 1/Layer 2 fill the sets; a consumer must refuse `:pending-w4` facts in a budget check.
TeaVM shim indexes (§3.7) belong to `teavm_library` outputs; the VS leg has none.

**Provider `VsInfo`:** label (generator form), ns, unit, unit_digest, action_key, artifact, artifact_manifest,
caps_manifest, transitive_vsjars, transitive_caps, java_deps. `OutputGroupInfo(vs_keys, vs_units)` lets the
gate run collect every key file with `--output_groups=vs_keys`.

## 2. The persistent worker (`proto/rules_vs/tools/worker.vs`)

Bazel's JSON worker protocol (`requires-worker-protocol=json`, `supports-workers=1`,
`supports-multiplex-workers=1`):
- Bazel starts `bin/vs run <worker.vs> --persistent_worker` once per worker key (executable + startup args + env +
  mnemonic `VsLibrary`); the per-action args go in a multiline `@flagfile` (`use_param_file(use_always=True)`).
- stdin: one `WorkRequest` JSON object per line — `{"arguments":[…],"inputs":[{"path","digest"}],"requestId":N}`
  (`requestId` absent = 0 = singleplex, proto3 default). stdout: one `WorkResponse` per line —
  `{"exitCode","output","requestId"}`. stdin EOF ends the loop. A thrown action is `exitCode 1` with the message;
  the worker keeps serving.
- Multiplex: ids echoed, answered in arrival order (legal: Bazel matches by id).
- Without `--persistent_worker` it runs ONE action from argv (`@flagfile` expanded) — Bazel's non-worker fallback.
- Every response's `output` carries the process's instance stamp and `req#n`, so reuse shows in the responses and
  in `/proc` (one pid, one starttime).

**Session hosting (the plan's target, not yet the prototype).** §3.5: "the VS session process
(`session-start.vs serve`) speaking the WorkRequest JSON protocol — the fast-loop session *is* the worker". The
prototype is a plain long-lived VS program on the run cache (`vs-embed mesh`), not the dev-image session:
starting THE SESSION needs the dev image (`vs build --dev-image`, a `:redef` link, 618 s MEASURED by the tree) and
the native launcher — heavy, held. Adoption path: worker.vs stays the JSON front in rules_vs; its `run-action` is
replaced by a call over the session's own request seam (`<op> <id> <n>\n` + n bytes, `R`/`E` rows,
docs/procedure.md §1 step 2), with `session-start.vs serve` as the backend W2-C exposes. No session-start.vs edit
is W3-C's (§2.3 assigns that file to Wave 2).

## 3. The @deps bridge (`proto/rules_vs/tools/deps_render.vs`, `proto/rules_vs/vs/deps.bzl`)

Three times, three tools, none of them at build time:
1. **Lock time** (foreground; W1-A's `build-lock.vs` owns the verb): tools.deps resolves `deps.edn` → a basis
   (`clojure -Spath` writes `.cpcache/<h>.basis`). Prep ran this on the fixture (one direct dep).
2. **Render** (VS, `deps_render.vs <basis> <cli-version> <out> <cwd>`): basis `:libs` (`:deps/manifest :mvn`) →
   three checked-in files, byte-stable:
   - `maven.lock.edn` — the §3.2 `{:resolved {:maven {<lib> {:version :digest "sha256:<hex>" :source <url>}}}}`
     slice (W1-A merges it into `bazel.lock.edn`);
   - `deps_lock.json` — the same pins for Starlark `json.decode` (rules_jvm_external `maven_install.json` analog):
     `{artifacts {<rje-name> {coord deps sha256 url}} direct lock_digest version}`;
   - `deps.BUILD.bazel` — the hub's BUILD text: one `java_import` per artifact over `@deps_<name>//jar:file`,
     `maven_coordinates=` tag, resolved deps as deps. Naming: rules_jvm_external's (`org.clojure/data.json` →
     `org_clojure_data_json`).
   Machine-local paths in the basis are used only to hash jars; nothing machine-local is emitted.
3. **Fetch** (`deps.bzl` module extension): `json.decode` the lock; one `http_jar(sha256=…)` per artifact (digest
   mismatch = fetch failure); hub repo `@deps` writes `deps.BUILD.bazel` verbatim (one renderer, in VS — the
   Starlark side has no naming logic to drift). `extension_metadata(reproducible=True)`.

Rule consumption: `vs_library(deps=["@deps//:org_clojure_data_json", …])` (JavaInfo arm) → `VsInfo.java_deps`,
carried for the `:clj` leg and the jar. **Open seam (W3-B):** W3-B's `deps_bridge.bzl` emits
`VS_EXTERNAL_REQUIRES` (ns-level requires like `clojure.string`, `vs.host`); mapping a required ns to an `@deps`
label needs a ns→artifact index (jar entry listing at render time). Not built in prep; named under Next.

## 4. Key-equality harness (`proto/rules_vs/tools/key_harness.vs`)

Three-way proof (§4.1, §5 W3-C gate): for every miniature target, engine A's key = engine B's key = the generator
key table's key.

`key_harness.vs <targets.edn> <src-prefix> <tool-src> [--emit-spec <path>] [<source>=<table> …]`
- `:spec` column: computed in-process from §3.3 (rvs.spec-keys), twice, in two insertion orders (determinism row).
- other columns are READ, never computed: `<source>=<dir>` reads `<dir>/<pkg>/<name>.vs.key.edn` (engine A: the
  worker's own key output, = bazel-bin under Bazel); `<source>=<file.edn>` reads `{:source <kw> :keys {<label> <key>}}`.
- per target verdict: `equal` (all present, one key) · `partial` (present agree, some absent) · `differ` · `missing`.
  Exit 1 on any differ. Summary says `three-way PROVEN` only when `engine-a`, `engine-b` and `generator` are all
  present and every target is `equal`; otherwise `OWED`.

Inputs the proof needs, by owner:
- **W1-B** (`claude/bazel-w1-keys`, `vs.toolchain.build-keys`): the ONE canonical EDN + `unit-digest` +
  `action-key`. On landing: rvs.spec-keys is deleted and worker.vs + key_harness.vs call build-keys; the §6
  questions are answered by its code.
- **W2-B** (`claude/bazel-w2-engine`, `build_engine.vs`): engine B's planned action keys for the miniature, emitted
  as `{:source :engine-b :keys {…}}` (an action-log dump: §3.4 step 5 log entries carry `:label :key`).
- **W3-B** (`claude/bazel-w3-starlark`) with W1-B: the generator's checked-in key table (§3.3 "via a checked-in key
  table the generator emits"), same format, `:source :generator`.
- **W3-A** (venue): `bazel build //src/... --output_groups=+vs_keys` on the venue; engine-A column = that bazel-bin.
- The miniature itself (§4.2, `test-fixtures/build/`): prep uses W3-B's starlark-mini fixture (5 VS targets); the
  gate runs on the plan's miniature once it exists in the tree.

## 5. What runs where

| step | where | why |
|---|---|---|
| worker.vs, emulate_rule.vs, key_harness.vs, deps_render.vs | box, `VS_ENGINE=wasmtime bin/vs run …` | seconds once compiled (first compile 25–40 s; cached run <1 s) |
| tools.deps resolution of the fixture | box, `clojure -Spath` with `:mvn/local-repo` in the lane | 1.8 s, lock-time act |
| any `bazel` command | venue only (W3-A), via JOB-QUEUE | hold + §4.4 |
| THE SESSION as worker backend | after the hold; dev image is a 618 s link | heavy |

## 6. Questions §3.3's text leaves open (for W1-B; the stand-in's choice in brackets)

- **Q1** `:unit` in the action key has no value in §3.3 (`… :sister <configuration> :unit :grant …`).
  [`:unit <kind keyword>`]
- **Q2** `:rule <kw+version>` encoding. [`[:vs_library "0.0.1-prep"]`]
- **Q3** `:inputs <sorted unit digests>` — own unit + direct deps, or transitive? [own + DIRECT deps' units]
- **Q4** a namespace with no records (W0-B: new namespaces carry none): [`:records []`; the unit digest then
  depends on `:srcs` only]
- **Q5** `:cmd` / `:grant` must be path-free (engine A's `bazel-out/…` paths ≠ engine B's) [logical argv;
  symbolic facets `:inputs`/`:outputs`]
- **Q6** `:tool :digest` composition: worker only, or worker + the builder pair digest? A compiler change must
  change the key. [worker.vs sha256 only — UNDER-KEYED; flagged]
- **Q7** label text: Bazel 8 renders the main-repo label `@@//pkg:name`; keys must carry the generator's
  `//pkg:name` [defs.bzl builds `//pkg:name` itself]
- **Q8** `:sister <configuration>` content [`{:id :vs :platform :wasm32-wasi}`]

### 6a. Reconciliation with W1-B's real vs.toolchain.build-keys (2026-11-29 ~05:45 ET)

Read at `claude/bazel-w1-keys` @ fa9ac42491cf (`src/vs/toolchain/build_keys.vs`, blob 45b08ef4;
`toolchain/check-action-key-determinism.vs`; `test/vs/build_keys_test.vs`). Engine A (worker.vs) now hashes with
that file, copied verbatim (not ported) into `proto/rules_vs/tools/vs/toolchain/`. rvs.spec-keys stays as the
`:spec` column and supplies the input maps both columns hash.

Measured (`evidence/encoding-probe-w1keys.log`): spec canon = real canonical-edn on 6/7 probes, including the
vs_library key-input shape. The one DIFF: a control character below U+0020 (other than \n \r \t). The spec copies
it raw; build-keys writes `\u0001`. Harness: spec = real engine-a on 5/5 fixture targets; unit digests unchanged
from the spec-only run (5/5).

| Gap | What build-keys fixes | What it leaves to the caller (W1-B gate fixture's convention vs this lane's) |
|---|---|---|
| Q1 `:unit` value | slot exists, any value (`:unit <unit>`) | fixture: a MAP `{:unit :ns :sister :vs :name 'mini.core}`; lane: keyword `:ns` — **differs; must match engine B** |
| Q2 `:rule` | opaque | fixture: `{:name :vs/compile :version 1}`; lane: `[:vs_library "0.0.1-prep"]` — **differs** |
| Q3 `:inputs` direct vs transitive | sorted, no rule | still open |
| Q4 no records | `:records []` sorts fine | same result (unit digests equal) |
| Q5 path-free `:cmd`/`:grant` | caller's job | fixture cmd `["vs" "compile" "src/mini/core.vs"]` (repo-relative path); grant caps are **vs.cap registry strings**, facets keyed by them; lane: `{:caps #{} :facets {:fs {…}}}` — **differs** |
| Q6 tool digest | keeps `{:id :digest}` only (extra fields dropped) | fixture: `{:id :vs/session :digest "f7a16406d0478f27"}`, the session builder image digest (that's the prefix of this box's `~/.cache/vs-session/images/f7a16406…cwasm`); lane: worker.vs sha256 — **differs; lane under-keys the compiler** |
| Q7 label text | no labels in the key | n/a (labels key the table, not the hash) |
| Q8 `:sister` | opaque | fixture `:vs`; lane `{:id :vs :platform :wasm32-wasi}` — **differs** |
| encoding | defined once (§ docstring) | spec lacks the `\uXXXX` escape (measured); env given as `[k v]` pairs becomes a map (spec would encode a vector) |

So the library matches §3.3 and the lane's encoding on everything the fixture exercises. The remaining risk to
three-way equality is the input-map CONVENTION (Q1, Q2, Q5, Q6, Q8). build-keys doesn't fix it, and engine A,
engine B and the generator table all have to build the same map. Proposal: a shared `vs-library-key-input` fn
owned by one lane (W1-B or W2-B), called by all three.

check-action-key-determinism (§4.3) was read, not run. Its gate mode spawns two `bin/vs run … emit` processes
through `vs.host`'s :proc family (native host, `vs-aot --host`), which this box's lane setup doesn't serve.
