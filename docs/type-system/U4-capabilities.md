# Unit 4 — Capabilities and constraints, through `eval`

Skeleton written 2026-12-11, afternoon ET, from valuescript main `73cc31ba0f2` (branch `claude/brave-babbage-fnyrq0`).
Every file, line and name below was read in this tree. "NOT VERIFIED" marks what was not. No time estimate is given
(rule 19). The tests are `test/xfail/type-system/u4/*_test.vs`.

**Status (branch `ts/unit-4`, 2026-12-11 evening ET).** Step 1 (the table) and step 2 (the ceiling algebra) are
implemented; §2.1, §2.2 and §3 below say what was built and where it differs from this skeleton. Steps 3–12 wait for
units 1 and 3 on main.

**Status (2026-12-17, by C): steps 3 (its lines) through 11 WRITTEN, NOT BUILT, NOT TESTED; step 12 (the landing) not
run.** §3.3 names what each step's code is and what is not written.

## 0. The unit

Unit 4 makes the capability registry part of the type system. Every capability name in `vs.cap/capabilities` becomes a
label in the effect row that unit 3 infers. A host-bound Var gets its label from one table that covers every host
export of the kernel. The row of every definition is written into its record, inside the digest that dependents'
stamps name. A definition, a namespace, a library or a program can declare a **ceiling**: a set of capabilities, with
optional refinements (a path prefix, a host set) and performance constraints (`^:no-alloc`). The compiler refuses a
body whose row is outside its ceiling, and names the capability and the call path. At run time the ceiling in force is
the dynamic Var `vs.cap/*ceiling*`. It is narrowed by every frame that declares one, and is conveyed into futures. The
runtime compiler (`eval`, `load-string`, `load-file`) infers the row of each form and refuses an over-ceiling form
before it runs. The by-name resolvers answer a Var only when its published row is within the ceiling. Redefinitions are
held to the Var's published row. The grant check at startup is emitted into every program as the image's own `.vs`
code.

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 4 | **Capabilities and constraints, through `eval`** (§4.1). The registry's names as effect labels. Rows in record summaries. Declared ceilings. The ceiling passed with `eval`, `load-string` and the by-name resolvers, and checked by the runtime compiler. Redefinitions and deltas held to the published row. The startup grant check made the image's own | the release-model gap list's G1, G2, G4, G5, G6, G8 and G9 (`docs/release-model-PLAN.md` §11.2) each closed by a test that refuses the case by name; `docs/examples/caps` refused at compile time, not only at startup | none: a security property. Measure the runtime compiler's added cost per `eval` |

Design sources: PLAN.md §4.1 (all of it), §6 theorem 5, §9 open points 6 and 7; `docs/release-model-PLAN.md` §11.

## 1. What exists today

### 1.1 The registry and the runtime grant

- `src/vs/cap.vs:14` `capabilities`. MEASURED: 36 entries (30 WASI 0.2 standard, 3 provisional, 3 `vsx:` extensions:
  `vsx:eval`, `vsx:threads`, `vsx:host`), counted as the lines of `cap.vs:18–51` that carry a `{:package` or `{:status`
  descriptor. PLAN.md §1 and release-model §11.1 say 35.
- `src/vs/cap.vs:315` `protocols`: protocol → `{:capability … :methods …}`, 29 protocols (`test/vs/cap_test.vs` pins
  the count). Each method name is a Var in `vs.cap` (`cap.vs:62–73` explains why method names are unique).
- `src/vs/cap.vs:462` `(def ^:dynamic ^:vs/host-bound *roots* …)`. Its docstring says guest code must not rebind or
  `alter-var-root` it, and "analyzer enforcement is Phase 3". VERIFIED by grep: nothing in `src/vs/analyzer.vs`,
  `analyzer_scope.vs` or `macros.vs` reads `host-bound`.
- `src/vs/host/roots.vs:54` `roots-from-grant` (grant map → Roots record; it mints carriers through `ns-resolve`,
  `roots.vs:12–16` `mint`/`mint1`), `:124` `bind-roots!` (`alter-var-root` of `cap/*roots*`), `:131` `field-caps`,
  `:153` `family-aliases`, `:184` `granted-caps`, `:204` `check-world!` (required ⊆ granted, else
  `"program requires … — host serves …"` with `:code "missing-grant"`).
- `src/vs/host.vs:160` `cap->host-family` (private), `:197` `check-world!` (it reaches `vs.host.roots` through
  `ns-resolve`, `host.vs:211` and `:219–221`), `:243` `startup!` (build and bind Roots, then one check). Nothing calls
  `startup!` unless the program does (G9).
- `cap.vs`, `host/roots.vs` and `host.vs` are rows of `src/vs/main/front.sources` (lines 7, 12, 13). An edit to them
  moves the front's source key, so it reaches main only with its engine packs and a current front seed (CLAUDE.md,
  "Main moves only with its packs and a current front seed").

### 1.2 The host-bound Vars, enumerated from the tree

A record reaches a host only by naming a host-bound name that the pair binds at load (release-model §11.2 G2). The
kernel serves them as `prog:<name>/<arity>` exports of `src/vs/kernel/wasm/program_runtime.vs`. MEASURED this session
(grep of `{:export "prog:` outside `vs.` and `clojure.`):

| prefix | exports | lines (examples) |
| --- | --- | --- |
| `System/` | `getenv`/1, `currentTimeMillis`/0, `nanoTime`/0, `exit`/1 | `:24956`, `:24943`, `:24923`, `:24941` |
| `Thread/` | `sleep`/1 | `:24751` |
| `wasi/` | 16: `close fd-filestat fd-filetype fd-read fd-ready? file-size open path-create-directory path-filestat path-read path-readdir path-remove-directory path-rename path-unlink-file path-write pread!` | `:25152` (`path-read`), `:25029` (`pread!`), `:25072` (`fd-ready?`) |
| `mmap/` | 25 (`reserve!`, loads, stores, `cas-*`, `wait-i32`, `notify!` …) | `:25269` (`reserve!`), `:25291` (`i32`) |
| `js/` | 6: `Number isNaN kr.atom_peek parseFloat parseInt process.exit` | `:24939` (`process.exit`) |
| bare | `slurp`/1, `spit`/2, `sleep`/1, plus computation rows (`hash`, `ex-data`, `parse-long` …) | `:24862`, `:24880`, `:24669` |

Above the kernel, host reach also comes from:
- the `vs.cap` protocol methods (`cap.vs:315`), whose implementations are extended elsewhere, so no name-based closure
  reaches them;
- the `vs.host` frame ops: `op!` (`host.vs:300`), `request!` (`:439`), `value!` (`:485`) take a vector whose first
  element is the family keyword, usually a literal (`host.vs:566`, `:614`, `:773`). `src/vs/toolchain/build_proof.vs:85`
  `frame-caps` maps each family to its registry names;
- the `js/` arms, mapped by `src/vs/toolchain/release.vs:244` `js-effects`.

The phase 0 census `docs/receipts/2026-12-11-type-system-phase0/census-host-names.txt` counts how often records name
each host name (`System/getenv` 81, `System/currentTimeMillis` 57, `Thread/sleep` 18, …).

### 1.3 The record cap proof that already exists (release time, by name)

`src/vs/toolchain/release.vs:222–422` implements release-model §11.3's "record cap proof" over names. It is in the
tree at this plan's base commit, which PLAN.md §1 does not say:
- `:226` `host-names` (host-bound name → caps), `:242` `host-prefixes ["System/" "wasi/"]`, `:244` `js-effects`,
  `:264` `dynamic-names`, `:290` `direct-caps` (a record's leaves, deps and module imports through the tables; an
  unmapped `System/` or `wasi/` name is refused), `:358` `reach` (worklist fixed point over `deps`), `:392`
  `reverse-closure`, `:402` `verdict` (`CAP REFUSED: record … (library …) reaches … outside its caps; path …`),
  `:481` `delta-touches` (owner grants), `:508` `cut-delta`, `:645` `verify-release` (re-proof at hydrate).
- 175 per-library caps files under `release/caps/` (`release/caps/vs.core.caps.edn`: `:dynamic true`, seven caps,
  "Bootstrapped from the records' census … grandfathered"). Checked by `release.vs:328` `check-bundle!`.
- Tests: `test/vs/release_test.vs:88` `cap-refused-at-cut`, `:133` `hydrate-reverifies`, with the fixture bundle
  `test/fixtures/release/caps/bundle.edn`.

Where it falls short, VERIFIED by reading (not by running the tool):
- **The table misses kernel exports, and they pass silently.** `host-names` has no `slurp`, `spit`, `sleep`,
  `Thread/sleep`, `wasi/fd-ready?`, `wasi/pread!` or any `mmap/` name. `Thread/` and `mmap/` are not in
  `host-prefixes`, so they are neither mapped nor refused. A bare `slurp` is resolved by `resolve-callee`
  (`release.vs:342`) as `slurp` or `vs.core/slurp`. Neither is a record: the core's record is
  `records/vs.core/prog--slurp--1`. So the closure stops there. Example: `records/vs.wasm.encode/emit%21/record` has the
  leaf `"slurp"` (`src/vs/wasm/encode.vs:1760`). Its library's caps hold the filesystem anyway, so no wrong verdict was
  observed. The table also lists names the kernel does not export (`wasi/fd-write`, `wasi/ensure-dir`,
  `wasi/walk-entries`, `wasi/update-tree`, `wasi/path-remove`, `wasi/pread`, `System/getProperty`).
- **Leaves are not only names.** `leaf fn` rows also carry string constants: `records/vs.macros/-agg-splice-of/record`
  lists `"VS_F5_SPLICE"`, `"0"` and `"pure"` beside `"System/getenv"`. A string literal spelled like a host name reads
  as a reach.
- It runs only at `release cut`, hydrate and upgrade. `vs build`, the records check and `scripts/check-tier1` have no
  cap check (release-model §11.1 "Where it runs today"; `grep caps scripts/check-tier1` finds nothing).
  `toolchain/check-caps-drift.vs:59` and `toolchain/check-build-lock.vs:49` still skip `records` (G1).
- Calls through fn values, protocol dispatch and by-name reach are invisible to a closure over names.

### 1.4 The VS leg's inferred set, the dependency leaf facts

- `toolchain/vs-lib.vs:78–84` `vs-baseline`: 12 names, "the Layer-1 set until a VS analyzer tagger is on integration"
  (G4). `vs-lib new` writes it into `bazel.vs.edn` (`:112`) and `caps.inferred.edn` (`:117`).
- `src/vs/toolchain/build_model.vs:465` `jar-leaf` and `:483` `consumer-world` take a jar's `META-INF/vs/caps.edn`
  (`src/vs/toolchain/build_jar.vs:403` `jar-caps`) as leaf facts (G8; `test/vs/jar_consumer_caps_test.vs:3–6`).

### 1.5 The eval path and dynamic reach

- `src/vs/core.vs:17508` `prog-h-repl`: reads the var-registry key `" vs-repl"`. A static artifact has no engine, so
  each name raises `UnsupportedOperationException`. `:17520–17524`: `prog--eval--1`, `prog--load-string--1`,
  `prog--load-file--1` and the macroexpand rows call it as `(rt-call2 h op x)`.
- `src/vs/repl/session.vs:433` `install!` sets `" vs-repl"` to `runtime-compiler` (`:441`). `:1148`
  `runtime-compiler [op x]` dispatches `:eval` → `eval-value` (`:998`), `:load-string` → `load-text` (`:1004`),
  `:load-file` → `load-path` (`:1015`). Each form goes through `eval1` (`:950`): macro expansion and a top-level `do`
  split into forms one at a time (`:966–979`), then `vs.analyzer/vs-analyze` (`:982`), then `ev/ev` (`:985`). The
  same analyze-then-run pair is in `eval-form` (`:738`, `:741`).
- The REPL's own overrides (`session.vs:445` `-overrides`): `"resolve"` → `r-resolve` (`:366`, `:453`), `"intern"`
  (`:460`), `"alter-var-root"` (`:499`).
- Core's by-name rows: `resolve`/`ns-resolve` → `prog-h-ns-resolve` (`core.vs:13443`, rows `:13448–13451`);
  `find-var` (`:13434`); `requiring-resolve` (`:20365`, which calls `resolve`); `intern` → `prog-h-intern`
  (`:13426`) → `prog-h-var-intern` (`:13415`); `alter-var-root` → `prog-h-var-swap!` (`:12727`, rows `:10715–10719`);
  `var-set` (`:10702`); `prog-h-var-root!` (`:12712`).
- The analyzer already knows the dynamic names, for other purposes: `src/vs/analyzer.vs:10476` `rd-dyn-name?` (eval,
  resolve, ns-resolve, requiring-resolve, find-var, intern, ns-interns, ns-map, ns-publics, ns-refers, load-string,
  load-file, load-reader, load) and `:13887` `h8-refused-head?`. `macros.vs:8837` `purity-infer` reads head names
  (unit 3 replaces it).
- Bindings are per thread (kernel `bnd.vs`). A future's thunk and the mesh's spawns get the creating thread's bindings
  through `prog-h-convey` (`core.vs:10747`; `core.vs:6671–6676` for pmap). `binding` is
  `push-thread-bindings` of a name → value map (`core.vs:11921–11928`).

### 1.6 docs/examples/caps

`docs/examples/caps/src/caps/main.vs` builds Roots from a literal grant `{:clock :system :random :system :stdio true}`
(`:7–11`). It calls `roots/check-world!` once for clocks and randomness (granted) and once for
`#{"wasi:http/outgoing-handler"}` (refused at run time, exit 3, `:26–28`). The compiler sees none of this: the refusal
is a run-time check the program chose to make.

## 2. Interfaces

Owner of everything in this section: unit 4, unless marked.

### 2.1 Where the code lives

- `src/vs/toolchain/caps.vs`, namespace `vs.toolchain.caps` (step 1, built): the one host-name table, its derivation
  from the kernel ports and the declared lists the derivation re-checks. Pure data and text. It is a toolchain
  namespace beside its first consumer, `vs.toolchain.release`; it is not corpus and not a front source.
- `src/vs/analyzer.vs`, functions under a `caps-` prefix (steps 3–7): the rows (`caps-row`, `caps-ns-row`,
  `caps-form-row`), the static check (`caps-check-def!`, `caps-compile-check`, `caps-entry-prelude`) and the eval
  check (`caps-admit-form!`, `caps-checks`). `U1-types-as-facts.md` §6 settles this: "Unit 4's functions go in
  `analyzer.vs` with a `caps-` prefix". They read unit 1's `(ty-summary name)` and run in `ty-close!`'s SCC order.
  **No `vs.types.caps` namespace exists**, and neither this document nor the `test/xfail` files name one.
- The record-side checks and the record text (steps 3, 9, 10) are toolchain code in `vs.toolchain.caps`, beside the
  table they read: `record-lines`, `check-rows!` and `check-jar!`. They read records and jars, never the compiler,
  and their callers are the toolchain (`vs.toolchain.records`, `vs.toolchain.release`, `build_model.vs`).
- The runtime admit checks that `core.vs` rows call (`admit-var!` in the resolvers, `admit-store!` in the stores, step
  6) cannot be `analyzer.vs` functions. The analyzer calls core, and `core.vs` calls nothing in `vs.analyzer`
  (MEASURED 2026-12-11 on `a3891e614`: no `vs.analyzer/` call in `core.vs`, two mentions in comments). Step 6 writes
  them in `core.vs`, beside the resolvers and stores they guard (§7 Q12, decided).
- `src/vs/cap.vs` (step 2, built): the ceiling Var and pure ceiling algebra (no host access, as the namespace's
  docstring requires).
- `src/vs/host/roots.vs`: the startup entry.
- `src/vs/repl/session.vs`: the runtime compiler's admit check.
- `src/vs/core.vs`: the resolver and redefinition checks.
- `src/vs/toolchain/release.vs`, `toolchain/vs-lib.vs`, `src/vs/toolchain/build_model.vs`: their consumers.

### 2.2 Labels: the one host-Var table

The kernel is where every WASI call is made. MEASURED: `wasi_snapshot_preview1` is imported by `boot.vs` (14 imports)
and `program_runtime.vs` (21), and by no other port under `src/vs/kernel/wasm` (`test/vs/u4_labels_test.vs`
`only-the-declared-ports-import-wasi-or-call-back` reads every port). So the kernel's labels are **derived**, not
hand-listed. Hand-listing misses more than the host-prefixed names: `println`'s path to stdout runs through
`prog:vs.core/rt-write` and `rt-write-line`, which no name table covered.

Built, in `vs.toolchain.caps` (`src/vs/toolchain/caps.vs`):

```clojure
(defn derive-kernel [runtime-src boot-src] …)
;; -> {:labels {name #{labels}}          every prog: export and ground-row name that reaches a label
;;     :names {name #{labels}}           by-name arms: the NAME carries the label ("*command-line-args*")
;;     :prefixes {prefix #{labels}}      by-name arms under a prefix ("js/process.env.")
;;     :by-name-rows #{export names}     the rows that can read a name as a value (lookup-value, rt-ptc-*)
;;     :exports #{…} :ground #{…}}       every prog: export name, every ground-row name
(defn derive-kernel-labels [runtime-src boot-src] …)   ;; (:labels (derive-kernel …))
(def kernel-labels …) (def kernel-name-labels …) (def kernel-prefix-name-labels …) (def kernel-by-name-rows …)
;;   the committed result: the BEGIN/END KERNEL-TABLE block of caps.vs, written by `table-text`
(defn table-problems [derived] …)  ;; [] when the committed tables and every declared list hold against a derivation
(def host-vars …)                  ;; kernel-labels with the overrides applied + kernel-name-labels: THE table
(def js-effects …) (defn js-caps [nm] …)       ;; moved unchanged from release.vs
(def pure-exports {name why})                  ;; host-prefixed rows that reach no host
(def kernel-label-overrides {name [#{dropped labels} why]})
(def constraint-labels #{:alloc :vs/raw-memory :vs/by-name})
(def host-prefixes ["System/" "Thread/" "wasi/" "js/" "mmap/"])
(def open-prefixes {"js/" why})                ;; a js/ name in no table is not refused (see below)
(defn unknown-host-name? [nm] …)   ;; under a strict prefix and in no table
(defn label-of [nm] …)             ;; -> #{labels} | nil; throws :caps/unknown-host-name for an unknown strict name
(defn protocol-labels [] …)        ;; {"vs.cap/get-environment" #{"wasi:cli/environment"} …} from vs.cap/protocols
(defn frame-labels [family] …)     ;; build-proof frame-caps; nil (not a literal) -> the union of every family's caps
```

**The derivation.** It reads `program_runtime.vs`'s module region as text, comments cut (exact while the region
holds no backslash and no string runs past its line: both are checked, and a port that breaks either is refused,
`:caps/unread-port`). The call graph is every symbol in head position of a `wasm/defn` body that names another
`wasm/defn`; an import is called by its `module/fn` spelling or its `:as` alias. The label of a WASI call is
`build_proof.vs` `preview1-caps` of its import, refined when its first argument is a known constant (`refined-calls`:
fd 1 → stdout, fd 2 → stderr, fd 0 → stdin, clock id 0 → the wall clock, 1 → the monotonic clock). A local is a known
constant when exactly one `wasm/let` declares it, it is no parameter, and every `wasm/set!` of it stores an integer
literal; its initial value counts unless the let's body assigns it, as a statement of its own, before any other
statement names it (`const-values`). A row is the union over the functions its `prog:` exports name, plus the targets
of its ground rows (`ground-rows`, the second surface a name is served on: `["u.f1" "slurp" "slurp1" …]`). MEASURED
2026-12-11: 3,249 defns, 766 export names, 405 ground-row names; 30 names reach a registry label, 25 `mmap/` names
carry `:vs/raw-memory`; 12.9 s for the derivation in a compiled program.

**What the call graph cannot see is declared**, each entry with its reason and a shape the derivation re-checks. An
entry the port no longer matches throws `:caps/stale`, so no list outlives its evidence (CLAUDE.md, "Gates are plain
checks"):

| list | entries | what is re-checked |
| --- | --- | --- |
| `kernel-own` — host calls that are the image's own, cut from every row | `slab_full`, `deref_wedged` (fatal reports), `eek_issue` (the slab key ring's `random_get`) | it returns nothing (`{:return :none}`); a fatal report's only host call is `fd_write` on the literal 2 and it ends in `wasm/unreachable`; `eek_issue` calls only the imports named; none of their other callees reaches a label |
| `kernel-own-edges` | `pscr_promote_core → getenv` (the switch `VS_STAB_VEC`) | the call exists, and its arguments hold no name but the literal builders |
| `kernel-unwinds` — a throw the driver answers with a host call | `exit_unwind` → `leg!trip` → `proc_exit` | the function throws; the answerer returns nothing and calls the import |
| `kernel-by-name` — arms of the by-name value read | `var_or_fnval`: `js/process.env.` → `getenv`, `*command-line-args*` → `pargv` | the calls exist; with them cut the function reaches no host, so an undeclared arm fails the derivation |
| `kernel-modules` — what a call into each imported module can reach | `kernel`, `runtime`, `closures`, `env` (nothing), `vars` (its three callbacks), `bake` (a call of a value) | every imported module is classified and every classified module is imported; the test reads each port's `program/` imports |
| `kernel-prefix-labels` | `mmap/` → `:vs/raw-memory` | the kernel exports something under the prefix |
| `kernel-label-overrides` — labels a row derives through a shared helper but cannot use | `slurp`, `wasi/path-read`, `vs.analyzer/rt-slurp` (no stdin), `spit`, `wasi/path-write` (no stdio), `sleep`, `Thread/sleep` (no wall clock) | the row still derives every dropped label |
| `pure-exports` | `js/Number`, `js/isNaN`, `js/parseFloat`, `js/parseInt`, `js/kr.atom_peek`, `wasi/close` | the kernel exports the name and it derives no label |

Three of these are judgment calls the coordinator should see (§7 Q9–Q11): the image's own host use is not a program's
reach; `rand` derives the monotonic clock (its seed), not a randomness capability; and the rows that read a name as a
value (`kernel-by-name-rows`) carry no label of their own.

**Freshness.** `test/vs/u4_labels_test.vs` `the-kernel-table-is-derived` holds the committed block equal to the
derivation and `table-problems` empty. A kernel port reaches an artifact only through a landing, and the suite is the
landing's check (tier 3), so that is where a stale table is caught. `bin/vs run toolchain/caps-table.vs write`
regenerates the block in place (`check` and `print` are its other verbs). This skeleton wired the check "next to
`scripts/dsl-port-gate`"; that gate is bash, and none is added (CLAUDE.md, "No bash or Python in the pipeline").

**The prefixes.** `System/`, `Thread/`, `wasi/` and `mmap/` are strict: a name under one that no table holds is
refused. `js/` is open, and stays as `release.vs` had it: a `js/` name reaches a host only through a kernel row (derived)
or an arm the analyzer lowers (`js-effects`), the analyzer refuses a `js/` name outside its JS-ARMS roster in a user
namespace, and the records' leaf tables hold `js/` string constants beside names (`"js/"`, `"js/$"`, vs.analyzer's
own), which a strict rule would refuse. It becomes strict at step 3, when `caps-direct` lines tell a name from a
string constant.

- `mmap/*` (25 exports) are loads and stores into a window that the embedder maps. They reach no WASI interface. They
  carry the constraint label `:vs/raw-memory` (§7 Q3), not a registry name, and `pure-exports` does not list them.
  The release verdict does not read constraint labels today (no library caps file can exclude one until step 4).
- Protocol methods: a call of `vs.cap/<method>` carries its protocol's `:capability` (`vs.cap/protocols`), and a
  facet's `:facet-methods` carry the facet's capability beside it. The method's implementations are not consulted.
- `vs.host` frame ops: `(op! [:fetch …])` carries `frame-caps["fetch"]`. When the first element is not a literal
  keyword, the call carries every family's caps (`vsx:host` included).
- Pinned by `test/vs/u4_labels_test.vs`: the set of host-prefixed `prog:` exports read from `program_runtime.vs`
  equals `(set (keys host-vars))` ∪ the prefixed names in `pure-exports`, with neither table holding a name the kernel
  does not export.

### 2.3 Rows

A row is `{:caps #{registry names} :path {cap [qname … host-name]} :cons #{constraint labels}}`. `:cons` holds unit
3's allocation label (written `:alloc` here; NOT VERIFIED against unit 3's spec, which was not present), `:vs/raw-memory`
and `:vs/by-name` (the definition names a by-name resolver).

```clojure
;; vs.analyzer
(defn caps-row [nsc qname] …)       ;; the row of a definition compiled in this NsContext (beside (ty-summary qname))
(defn caps-ns-row [nsc ns-name] …)  ;; the union of a namespace's definitions' rows
(defn caps-form-row [nsc node] …)   ;; the row of one analyzed node: its direct labels ∪ its callees' PUBLISHED rows
```

Inference is unit 3's effect inference. Its label sources are §2.2's tables, the callees' published rows (§2.6), and
`vsx:eval` for `eval`/`load-string`/`load-file`. A row is a fixed point per strongly connected group, as unit 1 runs
every summary. The path kept for each capability is the first one found, as `release.vs:358` `reach` keeps it.

**Record lines.** They go in the record file after unit 1's `type` line. `U1-types-as-facts.md` §2.6: "Units 3, 4
and 7 add their own lines … after this one. Each unit owns its line." `vs.toolchain.caps/record-lines` [row] answers
the text, and `record-text` writes it:

```
caps wasi:cli/environment wasi:clocks/wall-clock
caps-direct wasi:clocks/wall-clock System/currentTimeMillis
caps-path wasi:cli/environment fixture.pure/f fixture.pure/g System/getenv
caps-path wasi:clocks/wall-clock fixture.pure/f System/currentTimeMillis
cons alloc
ceiling {"wasi:cli/environment" true}
```

`caps` is always written, empty when the row is empty (`caps`). `caps-direct <label> <host-name>` names each label
the definition's own code reaches by a call, so not through a callee. The compiler writes it because the record
cannot tell it apart: the leaf table mixes names with string constants (§1.3; `records.vs:275` `leaf-table` groups
leaves by module role, and MEASURED over `records/vs.core` and `records/vs.analyzer` every role is `fn`, `fn.1`,
`value` or a `clo-` module). `ceiling` is written only for a declared ceiling.
These lines **must not** be provenance lines: `src/vs/toolchain/records.vs:197` `provenance ["layout " "minter "
"order "]` lists what `record-digest` (`:216`) leaves out. They stay inside the digest, so a changed row moves every
dependent's stamp even when the code bytes did not change. Without that, a cutoff (`docs/procedure.md` §1.3: "A
recompiled record whose output digest is unchanged stops the propagation") would stop a widening two callers up, since
a caller that calls through a Var does not change its own bytes.

### 2.4 Ceilings: syntax and value

A ceiling value is a map from a registry name to `true` (unrestricted) or a refinement, plus constraint keys:

```clojure
{"wasi:filesystem/types" {:under ["/tmp/app"]}     ;; path-prefix attenuation
 "wasi:filesystem/preopens" true
 "wasi:http/outgoing-handler" {:hosts #{"api.example.com"}}
 "wasi:cli/stdout" true
 :vs/no-alloc true}                                 ;; a perf constraint (unit 7's claim, read as a ceiling)
```

A set literal `#{"a" "b"}` is shorthand for `{"a" true "b" true}`. Every key must be a `vs.cap/capabilities` name or
a known constraint key; anything else is a compile error.

| level | syntax | read by |
| --- | --- | --- |
| definition | `(defn ^{:vs/caps #{…}} f …)`, also on `def` and on a `fn` literal; `^:no-alloc` (unit 7) | the analyzer's defn/fn analysis |
| namespace | `(ns ^{:vs/caps #{…}} a.b …)` | the ns form (`analyzer_scope` NsContext) |
| library | `release/caps/<lib>.caps.edn` `:caps` (shape of `release.vs:328` `check-bundle!`), plus an optional `:constraints {cap refinement}` | the compile, through the library owning the ns (`release.vs` `library-of`) |
| program grant | `(ns ^{:vs/grant {:clock :system :stdio true :dirs {…}}} main.ns …)`: a grant map in `roots-from-grant`'s shape (`roots.vs:54`) | the entry namespace's compile; the startup check |

```clojure
;; vs.cap (pure: no host access) — built at step 2
(def constraint-keys {:vs/no-alloc :alloc})    ;; ceiling keys that are not capabilities -> the row label each forbids
(def ^:dynamic ^:vs/host-bound *ceiling* nil)  ;; the ceiling in force; its root is set once by start! (§2.7)
(def top …)                    ;; every registry name -> true: the ceiling of code under no declared ceiling
(defn ceiling [x] …)           ;; a set or map literal -> the normal map; throws, naming it, on an unknown key or a value that is no refinement
(defn narrow [a b] …)          ;; the meet: keys in both; :under = the prefixes of one that lie under a prefix of the other; :hosts ∩; constraints ∪
(defn within? [row c] …)       ;; every cap of row is a key of c, and row carries no label a constraint of c forbids
(defn grant->ceiling [grant] [grant family] …)  ;; pure; its keys equal (granted-caps (roots-from-grant grant family)); :dirs -> {:under [guest paths]}
(defn normal-path [p] …)       ;; an absolute path with `.`, `..` and empty segments resolved (text only)
(defn path-admitted? [c p] …)  ;; c holds the filesystem and p lies under one of its :under prefixes, when it has any
(defn admit-path! [p mode] [p mode call] …)     ;; §2.8's guard: p, or a refusal, against *ceiling*
```

The normal form: a capability's value is `true` or a map of `:under` (a vector of normal paths, none under another,
sorted) and `:hosts` (a set of names); a constraint key is present only when set. `narrow`, `within?` and the guards
read normal forms only, so two ceilings that admit the same things are `=`.

**No ceiling is not the widest ceiling.** `*ceiling*` is `nil` until the startup check sets it (§2.9). `narrow` with a
`nil` side throws `CAP REFUSED: no ceiling in force (the startup check did not run)`, `within?` answers false for it,
and `admit-path!` refuses under it. Code under no declared ceiling passes `top`, never `nil`. This skeleton left the
case unsaid; treating `nil` as `top` would make "the check did not run" read as "everything is granted" (G9's shape).

`grant->ceiling` repeats `roots-from-grant`'s rule for which fields a grant mints (`roots.vs:54`), since `vs.cap`
cannot require `vs.host.roots` (the require runs the other way). `test/vs/u4_constraints_test.vs`
`every-grant-field-gives-what-its-roots-hold` holds the two equal for each grant field alone, all together and none,
in both carrier families: a field added to one and not the other fails there. The families differ, and the ceiling
follows the Roots: under `:frame` a grant's `:env` mints nothing, `:random` gives `wasi:random/random` only, and
`:stdio` gives the three streams without `wasi:cli/exit` or the terminal interfaces.

The **lexical ceiling** of a site is `narrow` of every declaration that encloses it: fn literal, definition, namespace,
library, program grant. An absent level does not narrow (§9 point 7: code with no declared ceiling runs under the grant).

### 2.5 The compile-time check and its refusal message

`vs.analyzer/caps-check-def!` runs after unit 3 has inferred a definition's row and before its record is written. It
refuses when `(not (vs.cap/within? row lexical-ceiling))`:

```
CAP REFUSED: fixture.pure/f reaches wasi:cli/environment outside its ceiling (library fixture/pure,
release/caps/fixture.pure.caps.edn); path fixture.pure/f -> fixture.pure/g -> System/getenv
```

The ceiling source names the narrowest level that excludes the capability: `^{:vs/caps …} on <qname>`, `ns <name>`,
`library <lib> (<file>)` or `grant of <entry ns>`. A constraint refusal reads `CONSTRAINT REFUSED: <qname> <what>
under <constraint> (<source>); at <form>`. Each is thrown as `ex-info` with data `{:vs/refused :capability |
:constraint, :capability c, :path [...], :where qname, :ceiling c}`. It is a compile error: `vs compile` and THE
SESSION report it as they report any analysis failure.

Further compile-time rules:
- `binding`, `set!`, `alter-var-root`, `with-redefs`, `intern` or `def` of a `^:vs/host-bound` Var (`*ceiling*`,
  `*roots*`) outside `vs.cap`/`vs.host.roots` is refused: `CAP REFUSED: <qname> rebinds vs.cap/*ceiling*, a host-bound
  Var`. This is `cap.vs:462`'s "Phase 3".
- A literal path given to a constrained filesystem call is checked at compile time against `:under`. A non-literal
  path compiles a guard (§2.8).

### 2.6 Published rows at run time

- The analyzer's `def` emits the definition's row as Var metadata, `:vs/caps` (a sorted set of strings), and its
  declared ceiling as `:vs/ceiling`. It writes the metadata before the root (`rt-var-meta!` is how `prog-h-intern`
  sets metadata, `core.vs:13429`). The metadata is emitted only for a non-empty row or a declared ceiling. An absent
  `:vs/caps` means the empty row. This holds only once every record has been re-minted by this unit's landing.
  A set in a def's metadata trapped the compiler at pair `f4717ea8c7e38ecb` (`vs.ir/vs-emit-meta-val` had no set
  arm); `c1e86d07f` and its records `7ae4e394f` fix it, measured on probe pair `eacc848840fd7819`
  (`docs/receipts/2026-12-11-ir-meta-set/`). The shipped pair keeps the trap until a landing links those records.
- **The published row** of a Var is the `:vs/caps` of its first definition in the running image, or its declared
  `:vs/ceiling` when it has one. It does not change at run time, so concurrent redefiners never race on it.

### 2.7 The runtime ceiling: a conveyed dynamic binding (recommended over an argument)

- `vs.cap/*ceiling*`, `^:dynamic ^:vs/host-bound`. `vs.host.roots/start!` sets its root once, before the first
  top-level form. A **nil** root means the startup check did not run, and every check below refuses
  (`CAP REFUSED: no ceiling in force (the startup check did not run)`).
- **A narrowing frame.** A definition or `fn` whose lexical ceiling is narrower than the grant, and whose row carries
  `vsx:eval` or `:vs/by-name`, is compiled with `(binding [vs.cap/*ceiling* (vs.cap/narrow vs.cap/*ceiling* C)] body)`
  around its body. `C` is its lexical ceiling, a constant. A definition with no dynamic reach gets no frame, so most
  code pays nothing.
- **The `eval` site.** `(eval x)` in a site with lexical ceiling `C` compiles to the same narrowing around the call
  when `C` is narrower than the grant. The ceiling then holds where the site is written, even for a closure that
  escapes and is called from wider code.
- **Thread safety (rule 11).** The ceiling is never call-site state another thread reads. Bindings are per thread
  (kernel `bnd.vs`), and `future`, `pmap` and the mesh spawns convey the creating thread's bindings
  (`core.vs:10747` `prog-h-convey`, `:6671–6676`). A spawned body runs under its creator's ceiling, never the root.
  The root is written once, by the startup code, before any thread exists. Narrowing is a meet with a constant, so it
  only ever narrows.
- **Why not an argument.** A hidden ceiling argument on every function would change the calling convention that
  the records, the `u.d<n>` direct calls and redefinition depend on (CLAUDE.md, "Host capabilities"; THE LINK writes
  the `u.d0`–`u.d8` members). Passing it only to `eval` would lose effect polymorphism: a library function that evals
  would always run under the grant, and every narrow caller of it would be refused. The binding keeps
  `Form → ⟨ceiling⟩ Any` (PLAN §4.1) with no ABI change.
- **Reading it from core.** `core.vs` cannot require `vs.cap`, so it reads the Var by name through the var registry,
  as it reads `" vs-repl"` (`core.vs:17509`): `(rt-var-find "vs.cap/*ceiling*")`, which returns the binding in force
  on this thread (`core.vs:11922–11924`).

### 2.8 The runtime checks

```clojure
;; vs.analyzer
(defn caps-admit-form! [nsc node where] …) ;; (caps-form-row nsc node) within *ceiling* (and its constraints), else
                                           ;; throws
(def caps-checks (atom {:n 0 :ns 0}))      ;; caps-admit-form! runs and their summed nanoseconds (the cost instrument,
                                           ;; §5); an atom in the slab, updated by swap! from any thread (rule 11)
;; core.vs, beside the rows that call them (§2.1, §7 Q12, decided), step 6
(defn admit-var! [v where] …)           ;; a Var's published row within *ceiling*, else throws
(defn admit-store! [v row where] …)     ;; row within v's published row, else throws (redefinition / delta rule)
```

- **The runtime compiler.** In `session.vs` `eval1` (`:950`), between `vs-analyze` (`:982`) and `ev/ev` (`:985`),
  and in `eval-form` between `:738` and `:741`: `(an/caps-admit-form! (nsc-for ns) node "eval")`. Refused before the
  node runs, raised through `raise! :analyze` (`session.vs:929`) as a `clojure.lang.Compiler$CompilerException` whose
  message is the `CAP REFUSED: eval …` text. A text given to `load-string` or `load-file` is checked form by form,
  each before it runs, as Clojure's `load` evaluates forms (§7 Q2). `eval1` splits a top-level `do` or a user
  macro's expansion into forms and runs them one at a time (`session.vs:966–979`). So when the ceiling in force is
  narrower than `vs.cap/top`, `eval-value` (`:998`) first analyses the whole form and admits it before `eval1` runs
  any part. A whole-form analysis that fails or meets an unknown callee is treated as `top` and refused under a
  narrowed ceiling (§7 Q2). Under `top` there is no whole-form step. `runtime-compiler`'s arity does not change:
  it reads `*ceiling*`.
- **The test entry.** `(vs.analyzer/caps-compile-check src opts)` analyses every form of the text `src` as `vs compile`
  does, runs the row inference and the ceiling checks, and returns `{:rows {qname row} :ns-row row :prelude form}`.
  On a refusal it throws the §2.5 text. `opts` is `{:bundle <caps bundle as release.vs reads it> :entry? bool}`. The
  static tests call it, so they do not depend on how unit 1 sequences the pass.
- **The by-name resolvers.** `prog-h-ns-resolve` (`core.vs:13443`), `prog--find-var--1` (`:13434`) and, through
  `resolve`, `requiring-resolve` (`:20365`) call the admit check on the Var they found. So does the REPL's `r-resolve`
  (`session.vs:366`). When the ceiling in force is `vs.cap/top`, the check is one comparison and no metadata read.
  The refusal throws, and does not answer nil: `CAP REFUSED: resolve of caps.t/reads-env (row
  #{"wasi:cli/environment"}) under the ceiling in force #{}`.
- **Stores into Vars.** `alter-var-root` (`prog-h-var-swap!`, `core.vs:12727`), `var-set` (`:10702`), `intern` with a
  root (`prog-h-var-intern`, `:13415`), `with-redefs`, and a `def` or `defn` that redefines an existing Var in the
  runtime compiler must store a value whose row is within the Var's published row. The analyzer passes the stored
  value's static row as a constant at the store site (`(vs.core/alter-var-root* v f '#{…row of f's result…})`; unit 3's
  latent effect of a fn type). An unknown row (`Any`) is `top`, so it is refused unless the published row is `top`.
  This needs no table from fn values to rows. A Var with no published row (a fresh `intern`) publishes the stored row,
  which must be within the ceiling in force.
- **Constraint guards.** A host call of a constrained family (filesystem paths, http hosts) compiles to
  `(vs.cap/admit-path! p :read)` before the call when its path is not a literal. The guard normalises `.` and `..` and
  refuses a path that leaves every `:under` prefix: `CONSTRAINT REFUSED: wasi/path-read of "/etc/passwd" is outside
  :under ["/tmp/u4"] (ceiling of u4c/rd)`. It reads `*ceiling*`; with no refinement in force it does nothing further.
  It cannot see symlinks (§7 Q5).
- **`^:no-alloc` through eval.** Under a ceiling carrying `:vs/no-alloc`, `caps-admit-form!` refuses a form whose row
  carries unit 3's allocation label: `CONSTRAINT REFUSED: eval in u4c/f allocates under ^:no-alloc; at (vector 1 2)`.
  The runtime compiler's own work (read, analyze) is outside the claim (§7 Q4).

### 2.9 The mandatory startup check (G9)

`vs.host.roots/check-start` [row grant served-ops] → the ceiling `c`, pure, steps 1–3 below.
`vs.host.roots/start!` [row grant] reads the announcement (`VS_HOST_OPS`), calls `check-start`, then does step 4. Both
are `.vs`, in `roots.vs` (which requires only `vs.cap`):
1. `c` = `(vs.cap/grant->ceiling grant)`, or `vs.cap/top` when the program declares no grant.
2. When a grant is declared and the row is not within it, throw `"program requires <family> (<cap>) — grant holds …"`
   with `:code "missing-grant"`, the `check-world!` shape (`roots.vs:204`). The compile has already refused this case
   statically. This repeats it for an artifact built by another compiler.
3. When the host announced `VS_HOST_OPS`, every family the row needs must be announced, else `:code
   "missing-family"` (the `check-announced!` rule, `host.vs:223`, with `cap->host-family` moved from `host.vs:160`
   into `roots.vs`).
4. `(alter-var-root #'vs.cap/*ceiling* (constantly c))`, once, before any thread exists.

The compile of the entry namespace emits `(vs.host.roots/start! '<row> '<grant-or-nil>)` as its first top-level form.
`vs.analyzer/caps-entry-prelude [nsc entry-ns]` returns that form, so a test can read it. The REPL's `install!`
(`session.vs:433`) calls `start!` with the REPL program's own row and grant. Roots and carriers are still minted only
when the program asks for them. `start!` builds none, so a program with no grant adds one `System/getenv` and one
`alter-var-root` at startup. CLAUDE.md's first-`vs -e` gate (≤ 50 ms, no build) must hold (§5).

### 2.10 Libraries, deltas, dependencies

- **Per-library ceiling (G4).** `vs-lib new` (`toolchain/vs-lib.vs:112`, `:117`) writes the library's inferred row
  (`vs.analyzer/caps-ns-row`), not `vs-baseline`. `vs-baseline` (`:81`) is deleted in the same commit. The library's caps file is
  its ceiling at compile time (§2.4).
- **Records (G1, G2).** `vs.toolchain.caps/check-rows!` [recs bundle] → `{:ok true :checked n}` recomputes every
  record's row as the union of its `caps-direct` labels and its callees' `caps` lines (callees from `deps`, as
  `release.vs` `resolve-callee` reads them) over the image. It refuses: a record with no `caps` line
  (`STALE: record … has no caps line`); a `caps-direct` line whose host name is not among the record's leaves (a
  claim the code does not import); a `caps` line that differs from the recomputation (`CAP REFUSED: record … claims
  caps #{…} but reaches …; path …`); a row outside its library's `:caps` (`release.vs:402`'s message). In this
  trusted-tree mode a leaf that spells a host name with no `caps-direct` line is read as a string constant. That
  holds because the tree's records are minted by the tree's builder of record (`docs/procedure.md` §1.3). The records check (`vs.toolchain.records` check, run by `vs
  build`) and `release.vs` `verdict` (`:402`) call it. `check-caps-drift`'s records mode calls it in place of
  skipping `records` (`toolchain/check-caps-drift.vs:59`).
- **Deltas (G6).** `cut-delta` (`release.vs:508`) checks each touched record's new row against that Var's published
  row, the base image's `caps` line. If it is within, only the touched records are checked. If it is wider, the cut
  is refused unless the delta carries a `:cap-change` row naming the Var: `cut-delta`'s argument map gains
  `:cap-changes #{record-name …}`, written into the delta's `:image` beside `:owner-grants`. Then the whole
  `reverse-closure` is re-checked, as today. Refusal: `CAP REFUSED: the delta for <lib> redefines <record>, widening
  its published row #{…} by <cap>; a :cap-change row is required`. A session `:redef` in the dev image follows the same rule, with the re-check (§7 Q1).
- **Dependencies (G8).** `vs.toolchain.caps/check-jar!` [jar-bytes budget] → `{:reach {record #{…}} :caps #{…}}`
  recomputes each record's row from the jar's record modules, in the **untrusted** mode. It takes the direct labels
  from every host-named leaf (a string constant spelled like a host name counts: over-approximate, never under). Any
  import outside the record ABI's modules goes through `build_proof.vs:138` `classify-import`. It takes the calls from
  the `deps`/leaves, never from the jar's own `caps` lines or `META-INF/vs/caps.edn`. It refuses a jar whose
  `caps.edn` or `caps` lines disagree with the recomputation, naming the record and capability. It also refuses a row
  outside the consumer's budget. `build_model.vs:465` `jar-leaf` calls it and stops trusting `:caps` as a leaf fact.

## 3. The work, in dependency order

Steps marked **PROBE** change the corpus (`analyzer.vs`, `core.vs`, or a new corpus file). They reach the compiler
only through a probe pair (`docs/procedure.md` §1, step 7; THE SESSION does not reach the analyzer's own compile,
`docs/escape-analysis-ARCHAEOLOGY.md` "Notes from building on it"). Steps marked **FRONT** edit a `front.sources`
row (`cap.vs`, `host/roots.vs`, `host.vs`). They go to a branch and land with their packs. Following rule 22, every
PROBE step's edit is written and unit-tested on the fast path first, and one probe pair carries steps 3–7 together.

1. **The table (BUILT).** `vs.toolchain.caps` (`src/vs/toolchain/caps.vs`): `derive-kernel` and its committed
   result (the KERNEL-TABLE block of the same file, not a separate `.edn`: one file to read, and the test holds the
   two equal), the declared lists of §2.2, `host-vars`, `js-effects`, `pure-exports`, `constraint-labels`,
   `host-prefixes`, `label-of`, `unknown-host-name?`, `protocol-labels` and `frame-labels`. `release.vs`
   `direct-caps` reads `label-of`; its own `host-names`, `host-prefixes`, `js-effects` and `js-caps` are deleted, and
   a name under a strict prefix that no table holds is refused at the cut (`:release/cap-unknown`), where it passed.
   Green, in `test/vs/u4_labels_test.vs`: `every-kernel-host-export-has-a-label`, `the-kernel-table-is-derived`,
   `labels-come-from-the-registry`, and three this step added (`a-constant-is-refined-only-when-it-is-known`,
   `a-port-the-derivation-cannot-read-whole-is-refused`, `only-the-declared-ports-import-wasi-or-call-back`); in
   `test/vs/release_test.vs` `cap-refused-at-cut`: each name the old table missed is refused by name and path, an
   unmapped strict name is refused, a pure row is cut. Not corpus, not a front source.
   The table reads more than the caps files say. Measured over this tree's records, 96 libraries reach standard
   output, standard error, `wasi:io/poll` or the monotonic clock outside their caps file
   (`docs/receipts/2026-12-11-type-system-u4-step1/`), so with this step's check a cut and a fresh hydrate refuse
   the tree's own records: the step lands together with a caps move, never alone. The move's writer is this step's
   too. `release caps-edit <tree> <edits.edn> <by> <why>` (`toolchain/release.vs`; `rel/edit-bundle`,
   `rel/with-cap-changes`) rewrites the named caps files and appends the `:cap-changes` rows a hydrate asks for;
   no verb wrote those rows before. `rel/cap-change-refusals` now follows a chain of rows, so a machine several
   moves behind is led through each one. An edit naming `:namespaces` creates a library. The four namespaces no
   library owns need one (eve.crypto-io, eve.xxh3, java.util.zip.CRC32, vs.base.bin), since the cut refuses an
   unowned namespace. Green: `release_test.vs` `a-caps-change-is-an-edit-and-its-rows`.
   The whole move is measured on a scratch copy: `widenings.edn`, then `new-libraries.edn`. `release check` is OK
   with 179 libraries, and the census finds 0 namespaces over their caps and 0 owned by no library (the receipt,
   "The whole move, on a scratch copy"). It is a release change, so it waits for John's authorization.
2. **Ceiling algebra (FRONT; BUILT on the branch).** In `cap.vs`: `constraint-keys`, `*ceiling*`, `top`, `ceiling`,
   `narrow`, `within?`, `grant->ceiling`, `normal-path`, `path-admitted?`, `admit-path!` (§2.4). `cap.vs` is a row of
   `src/vs/main/front.sources`, so this step reaches main only with a front seed and packs (the coordinator's). Green,
   in `test/vs/u4_constraints_test.vs`: `narrow-only-narrows`, `grant-ceiling-matches-the-minted-roots`, and four
   this step added (`every-grant-field-gives-what-its-roots-hold`, `the-ceiling-normal-form`,
   `the-meet-on-refinements`, `the-path-guard`).
   The step also fixes `*roots*`' own root value. Its `def` had a docstring and no init, and a three-element `def`
   takes its third element as the value (`analyzer.vs` reads a docstring only from a four-element form), so the root
   was the docstring: measured 2026-12-11 6:52 PM ET on `9c8e2c1ce`,
   `bin/vs -e "(require 'vs.cap) (prn [:roots-is-string (string? vs.cap/*roots*) :roots-nil (nil? vs.cap/*roots*)])"`
   printed `[:roots-is-string true :roots-nil false]`. `vs.host/startup!` with no grant takes `(or r cap/*roots*)` as
   Roots when it is not nil, so it ran `check-world!` over a string where it was written to run `check-announced!`;
   the tests that read `*roots*` call `(roots/bind-roots! nil)` first, which hid it. The def now ends in `nil`, and
   `nothing-is-in-force-until-the-host-says-so` pins both Vars' values at load.
3. **Rows in the compile (PROBE; needs unit 3's effect inference and unit 1's `ty-summary` and `ty-close!`).** Label
   sources feed unit 3's row. `caps-row`/`caps-ns-row`/`caps-form-row`. The `caps`/`caps-direct`/`caps-path`/`cons`/
   `ceiling` record lines (`vs.toolchain.caps/record-lines`). The Var metadata
   `:vs/caps`/`:vs/ceiling` at `def`. Green: `u4_labels_test.vs` `rows-are-in-records`,
   `a-protocol-method-and-a-frame-op-carry-their-labels`, `slurp-and-thread-sleep-are-reach`.
   **Comparators, equality and hash.** The coordinator ruled this at 2:19 AM ET on 2026-12-12 (`ts/mailbox` out/u4.md,
   from unit 3's rule in out/u3.md). Unit 3's roster reads a sorted root's lookup as a read, so a comparator's effects
   are in no row; the core table's verdicts rest on Clojure's contract that a comparator and a key's `-equiv`/`-hash`
   are pure.
   - A comparator's capabilities are charged where the fn value is handed to the root, not at the later lookup, as
     any fn stored in data escapes: `sorted-map-by`, `sorted-set-by`, and `rt-sorted-by`, which calls it then.
   - The same holds for a deftype's `-equiv`/`-hash` reached through map keys. They are charged where a key of that
     type is handed to the map or set (`assoc`, `conj`, `hash-map`, `hash-set`), not at each `get` or `contains?`.
   Step 3's row inference adds these call sites to its label sources. The test that pins it is written with the
   step.

   **The record lines and the records check (BUILT on the branch, 2026-12-12; toolchain, no compile).** This half of
   steps 3 and 9 reads records, never the compiler, so it waits on neither unit 3 nor unit 1. In `vs.toolchain.caps`:
   - `record-lines [row]` writes §2.3's lines from a row `{:caps :direct {cap host-name} :path :cons :ceiling}`
     (`:direct` is the row's own-code reach, which `caps-direct` writes); `record-row [text]` reads them back, nil
     for a record with no `caps` line.
   - `check-rows! [recs bundle]` refuses a record with no `caps` line (stale), a `caps-direct` whose host name is no
     leaf of the record or does not reach that cap, a `caps` line that is not its own `caps-direct` caps joined with
     its callees' over the deps closure (naming the first path to each cap it leaves out), and a cap outside its
     library's caps. `caps-path` lines are not compared: a path is the first one found.
   - `record-ns` and `library-of` moved here from `release.vs`, whose names now call these, so the cut and the
     records check share one rule.
   Green, moved from `test/xfail/type-system/u4/u4_labels_test.vs` to `test/vs/u4_labels_test.vs`:
   `an-honest-records-tree-checks`, `a-record-whose-caps-line-lies-is-refused`, `a-record-without-a-caps-line-is-stale`,
   and a new pin `a-row-is-written-as-its-lines`. `rows-are-in-records` stays red: its rows come from
   `caps-compile-check`. Measured 8:24:44–8:39:37 PM ET on the box (`bin/vs test -v test/vs/u4_labels_test.vs
   test/vs/release_test.vs`, a fresh worktree, so its wall includes a one-time 507 s install step):
   `VS-TEST: files=2 pass=2 fail=0 walled=0`, u4_labels 396/0, release 107/0. What step 9 still owes: the records
   check and `release.vs` `verdict` calling `check-rows!`, which waits for records that carry the lines (step 12).

   **The ceiling algebra as linked code.** From step 3 the analyzer's `caps-…` functions call step 2's algebra in
   `vs.cap`, so it runs as member code of the linked compiler for the first time. Until now, only tests and the
   session have run it, compiled from source: nothing outside `cap.vs` calls it (grep over `src/` and `toolchain/` at
   f74215640, 2026-12-12 between 6:48 and 6:50 AM ET). The coordinator measured on unit 5's pair (6:39 AM ET,
   `ts/mailbox` out/u3.md) that, as member code, `(hash-set)`, `(vector)`, an assoc onto a vector and an assoc onto
   a hash map past eight entries each trap (`host.construct-0`). The first two are fixed in core.vs by the re-stamp
   landing; the map assoc waits on the coordinator's `-c2-assoc3` fix.
   - The algebra builds maps that can pass eight entries, up to the registry's 34 (cap.vs at f74215640).
     - `top` builds its map with `(into {} …)` over every capability. It is a `def`, so it runs when the namespace
       loads, not at a call.
     - `ceiling`, `refine-meet`, `narrow` and `grant->ceiling` build theirs with `into {}` or `assoc`.
   - `cap.vs` is also a front source (`src/vs/main/front.sources`). The front does not need the fix. The
     coordinator measured on the shipped pair at 7:02 AM ET (`ts/mailbox` out/u4.md): an ordinary program that
     builds a 34-entry map by assoc prints 34, and `(assoc [1 2 3] 1 :x)` prints `[1 :x 3]`. The trap is only in
     code linked into the builder as members, and the front is a program.
   - `-c2-assoc3` is unit 7's (out/all.md 8:29 AM ET), in the landing after the re-stamp landing (8:52 AM ET).
   - So step 3's change list starts from a tree that carries `-c2-assoc3`. If that fix has not landed when units 1
     and 3 do, step 3 rebuilds those maps another way first.
   - Step 3's probe pair runs the step 2 tests as member code. That is the check that closes this.
4. **Declared ceilings and the static check (PROBE).** `:vs/caps` on defn/def/fn/ns, library caps files and
   `:vs/grant` read by the compile. `caps-check-def!` and the refusal text. Refuse rebinding of host-bound Vars. Check
   literal paths. Green: `u4_static_test.vs` (all), `u4_constraints_test.vs` `a-literal-path-outside-is-a-compile-error`.
5. **Narrowing frames and eval sites (PROBE).** §2.7's emitted `binding`. Green: in `u4_eval_test.vs`,
   `a-narrower-ceiling-narrows`, `nested-eval-narrows-again`, `a-future-carries-its-ceiling`,
   `an-escaping-closure-keeps-its-ceiling`.
6. **Resolver and store checks (PROBE: core.vs).** `admit-var!` in the resolvers, `admit-store!` in the store rows,
   and the store-site row constants from the analyzer. Green: `u4_eval_test.vs` `by-name-reach-is-held-to-the-ceiling`,
   `u4_redef_test.vs` `alter-var-root-cannot-widen`, `intern-cannot-widen`.
   - **A store through `eval`.** On pair 95a011ef an `alter-var-root` inside `eval` did not store into a Var the file
     defined, not even for a deref in the same `eval` form (`docs/receipts/2026-12-12-eval-alter-var-root`, 7:56–8:02
     AM ET). The coordinator gave it to this unit at 8:07 AM ET, and it is fixed in 20414fa9d (§3.1).
     - `a-redefinition-within-the-row-is-accepted` turned green with that fix: 7 of 7 in a scratch run of the deftest
       alone, 9:01:47–9:02:38 AM ET. It moved to `test/vs/u4_redef_test.vs`, as the positive pin step 6's store check
       must leave green.
     - Refusals never depended on it: a refused store throws first.
     - The checks read through the Var (`((deref #'v))`), because a call compiled in the file before the store keeps
       its old body. That is the direct link, unit 7's to fix.
7. **The startup prelude (PROBE for the emit; FRONT for `start!`).** `vs.host.roots/start!`, `caps-entry-prelude` and its
   emission, `cap->host-family` moved. Green: `u4_static_test.vs` `every-program-starts-with-the-grant-check`,
   `start-refuses-before-the-first-form`.
   **The roots.vs half (BUILT on the branch, 2026-12-12; FRONT).** `vs.host.roots/check-start [row grant served-ops]`
   (pure: the grant's ceiling or `top`; `missing-grant` when a grant is declared and the row is not within it;
   `missing-family` when the host announced ops and a family the row needs is not among them) and `start! [row grant]`
   (reads `VS_HOST_OPS` once, calls `check-start`, then sets `vs.cap/*ceiling*`'s root; a refusal leaves it unchanged).
   No `cap->host-family` exists in `host.vs` at this tree; the family of a cap is read from `family-aliases`. Pinned by a
   new deftest, `test/vs/u4_constraints_test.vs` `the-startup-check-holds-the-row-to-the-grant`:
   `bin/vs test -v test/vs/u4_constraints_test.vs` 92 passed, 0 failed (11:12:56–11:21:12 PM ET, under bigjob.lock,
   its front rebuilt). `start-refuses-before-the-first-form` stays in xfail: it also checks that the program's emitted
   prelude ran, which is the analyzer half. `roots.vs` is a front source, so this lands with a front seed and packs.
8. **The runtime compiler (`session.vs`).** `caps-admit-form!` in `eval1` and `eval-form`. `install!` calls `start!`.
   Constraint checks (`:vs/no-alloc`). Green: `u4_eval_test.vs` `an-eval-within-its-ceiling-runs`,
   `an-eval-over-its-ceiling-is-refused-before-it-runs`, `load-string-and-load-file-are-checked-per-form`,
   `the-check-reads-summaries-once-per-eval`; `u4_redef_test.vs` `a-session-redefinition-is-held-to-the-published-row`;
   `u4_constraints_test.vs` `no-alloc-eval`, `a-path-outside-the-prefix-is-refused-at-the-call`.
9. **Records, release and the tree gates.** `check-rows!`; the records check and `release.vs` `verdict` call it; the
   published-row rule in `cut-delta`; `check-caps-drift` records mode. Green: `u4_labels_test.vs`
   `a-record-whose-caps-line-lies-is-refused`, `a-record-without-a-caps-line-is-stale`; `u4_redef_test.vs`
   `a-delta-within-the-published-row-checks-only-itself`, `a-widening-delta-is-refused-without-a-cap-change`.
10. **Libraries and dependencies.** `vs-lib` writes the inferred row and `vs-baseline` is deleted. `check-jar!`, and
    `jar-leaf` stops trusting. Green: `u4_static_test.vs` `a-pure-library-is-pure`; `u4_dependency_test.vs` (all).
    **`check-jar!` (BUILT on the branch, 2026-12-12; toolchain, no compile).** `vs.toolchain.caps/check-jar! [jar budget]`
    reads the jar's records and recomputes their reach untrusted: every leaf or deps name that `label-of` maps counts
    as a call, so it over-approximates. It refuses a record with no `caps` line, a record whose `caps` line leaves
    out what its own leaves reach and then what its callees reach, a `META-INF/vs/caps.edn` `:vs` set that leaves out
    a reached cap, and a reach outside the consumer's budget. The fixed point is shared with `check-rows!`
    (`close-paths`). `u4_dependency_test.vs` moved whole to `test/vs/`. Measured 8:44:21–9:00:17 PM ET:
    `bin/vs test -v test/vs/u4_dependency_test.vs test/vs/u4_labels_test.vs test/vs/release_test.vs
    test/vs/jar_consumer_caps_test.vs` printed `VS-TEST: files=4 pass=4 fail=0 walled=0` (12/0, 396/0, 107/0, 22/0).
    **`jar-leaf-checked` (BUILT on the branch, 2026-12-13; toolchain, no compile).** `vs.toolchain.caps/jar-leaf-checked [jar-bytes budget]`
    runs `check-jar!` and then `build-model/jar-leaf`, so a jar the check refuses never becomes a leaf; it returns jar-leaf's
    leaf with the recomputed reach beside it as `:reach`. `build_model.vs` cannot require `vs.toolchain.caps` (caps requires
    build-jar, which requires build-model), so the check sits in caps.vs, in front of jar-leaf. `jar-leaf` has no production
    caller (only `jar_consumer_caps_test.vs` calls it), so this function is the entry a consumer ingest uses; `jar-leaf`
    itself still takes a manifest as given, and is kept for that test. Only the `:vs` leg is recomputed. Measured:
    `bin/vs test -v test/vs/u4_dependency_test.vs test/vs/jar_consumer_caps_test.vs` printed `files=2 pass=2 fail=0` (17/0, 22/0;
    `a-checked-leaf-is-the-jars-leaf-and-a-lying-jar-is-never-a-leaf` is the new deftest). Not done: `vs-lib`'s inferred row needs step 3.
11. **The example.** `docs/examples/caps/src/caps/main.vs` declares its grant as `^{:vs/grant …}`, and its README
    shows `vs compile` refusing a variant that names the HTTP client. `toolchain/check-examples.vs` runs it. Green:
    `u4_static_test.vs` `the-caps-example-is-refused-at-compile-time`.
12. **The landing** of the probe pair from steps 3–7 (the by-form build over the merged tree). It re-mints every
    record, so every record gains its `caps` line. Then the tests move from `test/xfail/type-system/u4/` to
    `test/vs/`, each in the commit that turns it green.

### 3.2 Step 3's analyzer half: the change list, frozen before the edit (2026-12-12, 11:45 PM ET)

On `ts/unit-4` after the merge of `ts/unit-3` @ `4333e2cc0` (081969460; the coordinator's yes, `ts/mailbox`
out/u4.md 11:20 PM ET). Read in the source first:
- `analyzer.vs` is `(ns vs.analyzer {:vs/lang true})` with no `:require`, so it cannot call `vs.toolchain.caps`.
  The compile needs the label table in its own dialect.
- Unit 3's row keeps labels as bits (`eo-lab`, `eo-label-bit`): one `io` bit (16), into which `eo-labels-bits` folds any
  name it does not know, a unit-4 capability included. An arity entry is `[q n rest? labels cells latent modes result]`
  (`eo-table`, analyzer.vs:7690).
- Where a host name is met today: `clojure.core/slurp` and the other impure core names go through `eo-core-call`
  (verdict "impure" → `(eo-label! 16)`); `System/getenv`, `Thread/sleep`, `wasi/…` have no `f1-qname` and go to
  `eo-unknown-call` (`any`); a `vs.cap/<method>` or `vs.host/op!` call is `eo-user-call` with no summary.

The list:
1. **The label block.** `analyzer.vs` gains a generated block between `;; BEGIN CAPS-LABELS` and `;; END CAPS-LABELS`:
   `(def caps-label-rows [[name "cap,cap"] …])` for every name of `vs.toolchain.caps/host-vars` and
   `protocol-labels` with a registry label, `(def caps-label-prefixes [[prefix "cap,…"] …])` for
   `kernel-prefix-name-labels` and `js-effects`, and `(def caps-frame-rows [[family "cap,…"] …])` for `frame-labels`.
   Constraint labels are written with a leading `:`. `toolchain/caps-table.vs` writes it (`write`) and checks it
   (`check`), as it does the KERNEL-TABLE block; `u4_labels_test.vs` gains `the-compile-label-block-is-the-table`.
   A corpus edit: it reaches the compiler only through a probe pair.
2. **The capability set of a row.** Beside `eo-lab`, an atom `eo-capv`: a vector of `[cap path]`, a path being
   `[qname … host-name]`, the first one found kept (§2.3). It is reset where `eo-lab` is reset for an arity, and the
   arity entry gains a ninth field, its `eo-capv` at the end. Nothing of unit 3's eight fields changes.
3. **The label sources** (a hook at the top of `eo-call`, before its dispatch, so unit 3's answer for the call is
   unchanged): the call's spelling (`f1-qname` with `clojure.core/` cut, or `sn/nm` when `f1-qname` is nil) looked
   up in `caps-label-rows`, then `caps-label-prefixes`; a `vs.host/op!` or `vs.host/value!` call reads its first
   argument's first element: a literal keyword gives that family's row, anything else every family's (`vsx:host`
   included); `eval`, `load-string` and `load-file` give `vsx:eval`. Each hit adds `[cap [self host-name]]`.
4. **Callees.** `eo-apply-sum` adds the callee entry's ninth field with the caller's name in front of each path. A
   self call reads the iterate as unit 3's fixed point does; an unknown callee adds no capability: it is `any`, which
   step 4's check refuses under any ceiling narrower than `top`.
5. **Comparators and `-equiv`/`-hash`** (the coordinator's 2:19 AM ET ruling): a fn value handed to
   `sorted-map-by`, `sorted-set-by` or `rt-sorted-by` adds the fn's row there (a fn literal's body row, a var's
   entry). A deftype key handed to `assoc`/`conj`/`hash-map`/`hash-set`: NOT in this list; it needs the key's type
   (unit 1), and stays an open item of step 3.
6. **The surface.** `caps-row [nsc qname]`, `caps-ns-row [nsc ns-name]`, `caps-form-row [nsc node]` and
   `caps-compile-check [src opts]` → `{:rows {qname {:caps :direct :path :cons}}}` over `eo-infer-source`'s fresh
   compile. `:direct` holds the caps whose path has length 2. `:cons` holds `:vs/raw-memory` (an `mmap/` name),
   `:vs/by-name` (a by-name resolver with a non-literal name) and `:alloc` (unit 3's alloc bit).
7. **Not in this list:** the record lines through unit 1's channel (unit 1's `type`-line placement, not on this tree),
   `ty-summary`/`ty-close!` (unit 1's; this list reads `eo-table` instead), and the `:vs/caps`/`:vs/ceiling` Var
   metadata at `def` (it goes with step 4's check).

**The checks, one session run at a time under `flock /workspace/bigjob.lock` (VS_AOT_JOBS=1):** the xfail
`u4_labels_test.vs` deftests `slurp-and-thread-sleep-are-reach`, `a-string-constant-is-not-a-reach` and
`a-protocol-method-and-a-frame-op-carry-their-labels` (rows through the compile), unit 3's three test files as its
receipt runs them (their counts must not move), and `u4_labels_test.vs` with the new block check. `rows-are-in-records`
stays red until unit 1's record channel exists.


**Status (2026-12-13, 1:35 AM ET): WRITTEN, NOT RUN IN THE COMPILE.** The list above is built as frozen, with these differences.
- The compile's copy of the table is the generated CAPS-LABELS block (analyzer.vs requires nothing). `toolchain/caps-table.vs
  write` fills it, and `check` and the deftest `the-compile-label-block-is-the-table` (u4_labels 400/0, 1:33 AM ET, bin/vs test)
  hold it to `vs.toolchain.caps/compile-label-text`. The block's rows are sorted, and a constraint keyword is written as text.
- The 9th entry field (`eo-capv`) is set where `eo-frame-run` and `eo-form-entry` build an entry. `eo-top-entry` (the fuel-out path) carries `[]`: an unread callee adds no capability, it is `any` (item 4). An entry read back from a record's lines has eight fields; both readers of the ninth treat a short entry as `[]`.
- Comparators (item 5): WRITTEN 2026-12-14, for probe pair 6. Measured first on probe pair 5 (132b1695e106da80,
  VS_SOURCEMAP=0, the xfail file's src-proto written with qualified names): a fn literal handed to `sorted-map-by` is
  charged by its body's walk (`m1` green), a var comparator is not (`m2` `(sorted-map-by rd-cmp 1 2)` and `s1`
  `(sorted-set-by rd-cmp 1)` red; 18 passed, 2 failed). So the charge is written: `caps-cmp-charge!`, called by `eo-call`
  after `caps-call-charge!`, takes the comparator argument of `clojure.core/sorted-map-by`, `clojure.core/sorted-set-by`
  (the first) and `vs.core/rt-sorted-by` (the second); a symbol that is not a local and names a definition with an
  entry serving two arguments adds that entry's capabilities through `caps-entry-add!`, the caller's name in front of
  each path, the same block `eo-apply-sum` now calls. A local, an unknown name, a `^:dynamic`/`^:redef` var and the
  definition's own name add nothing (item 4). The `-equiv`/`-hash` charge (written 2026-12-17 by C, NOT BUILT, NOT
  TESTED): `eo-note-type-source!`, called from `auto-walk-eligible?`'s noting block beside `f1-note-def!` so every
  root form reaches it, notes a `deftype`'s or `defrecord`'s `-equiv`/`-hash`/`equiv`/`hasheq`/`equals`/`hashCode`
  method as the definition `<ns>/<Type>.<method>`; `caps-key-charge!`, called in `eo-call` after
  `caps-cmp-charge!`, reads the key arguments of `clojure.core/assoc` (2, 4, …), `hash-map` (1, 3, …), `conj` (2 on,
  a map entry `[k v]` by its first item) and `hash-set` (1 on), and for a key written as its type's constructor call
  — `(->T …)`, `(map->T …)`, `(T. …)`, `(new T …)` — adds each noted method's entry through `caps-entry-add!`. It
  does not need unit 1's types for that case; a key held in a local or built elsewhere adds nothing (item 4's rule).
- The section's new maps use `vs.core/rt-passoc` and a `(keyword "alloc")`, the member-code trap's cure, as U3's change did.
- A core callee (println, slurp as a core fn) gets no caps from its summary until unit 1's corpus table exists; the direct
  host-named leaf does. The deftype `-equiv` / `-hash` charge is written for a constructor-call key (2026-12-17, NOT BUILT, NOT TESTED); the comparator charge is (item 5 above).
- Tested so far, 2026-12-13 (probe pair byform.wasm 11577c2b3b9f, linked 3:51 AM ET from bd607737c + records acf7cebad, under bigjob.lock):
  the analyzer.vs with these edits HARVESTED with 0 E rows and RECORDS-CHECK stale 0; the pair starts as a session builder (fresh 2831,
  stale 0) and compiled u4_labels' and unit 3's test forms with E=0 (session-start exec: it compiles, it does not run). NOT MEASURED:
  any answer. The rows (u4_labels' three xfail deftests, a-comparator-is-a-reach) and unit 3's three files' counts have not run, because
  a form can run only in the exec-load session (procedure.md section 1 step 2), which needs the :redef dev image: on the :direct pair the loader answers
  E rows for core names (vs.core/rt-var-of, prog-h-ns-load!) at the first ns form. A private redef link is the decommissioned per-change relink.

**The merge of the base (2026-12-14, C's order of 10:56 AM ET): claude/brave-babbage-fnyrq0 @ `9fdefce30cc`, then `8e785842e8b`.**
- Conflicts: `records/` took the base's side (C: "records: either side"; the probe pair's harvest re-mints every
  stale one). `src/vs/toolchain/release.vs` keeps the base's `cap-change-refusals` (the chain-following walk, C's
  2:39 AM ET 12-13 ruling) and unit 4's table (`vs.toolchain.caps`) in `direct-caps`, with the base's dynamic-name
  fields. `toolchain/release.vs` is the base's: unit 4's `caps-edit` verb wrote the flat `release/caps/<lib>.caps.edn`
  layout, which the base's G4/G5 `<group>/<lib>` layout and `check-bundle!` refuse, and `caps-change` replaces it
  (procedure.md §1a step 8). `release/` is the base's, `RELEASE.edn` included: unit 4 moves no caps file.
- **Tier 1 was red on the merge, and the producer was this list's item 1.** `bin/vs release check --caps` (the pinned
  tool, the base's hand table), 11:18:44 AM ET: `RELEASE-CHECK-CAPS: FAILED 735 finding(s) over 22719 records ·
  proven · 225172 ms`. Every one went through the CAPS-LABELS rows: 732 reaches of library vs/analyzer ending
  `vs.analyzer/caps-label-prefixes -> js/queueMicrotask | js/fetch | js/console | js/Math.random` (6 caps × 121
  records, plus the 6 of the record itself, through `eo-call -> caps-call-charge! -> caps-label-of`), one unknown
  name (`caps-label-rows` names `wasi/fd-ready?`, which the base's table does not map) and two dynamic reaches
  (`caps-call-charge!` and `caps-frame-rows` name `eval`). A record's string constants are leaves, and the proof
  reads every leaf as a name (release.vs `record-leaves` → `direct-caps`): a row that spells a host name bare makes
  the analyzer reach what the row only describes.
- **The fix, at the producer:** every row's name is keyed with a leading newline (`vs.toolchain.caps/compile-key`,
  written by `rows-def`), and every reader keys the spelling it looks up the same way (`vs.analyzer/caps-key`, in
  `caps-label-of`, `caps-frame-csv` and `caps-call-charge!`'s eval comparison). No host name, host prefix or dynamic
  name begins with a newline, under the base's table or unit 4's. The block is regenerated (`bin/vs run
  toolchain/caps-table.vs write`), so `the-compile-label-block-is-the-table` holds.
- **Tier 1 was red a second time, in the merge commit's own hook at `9fdefce30cc`:** `RELEASE-CHECK-CAPS: FAILED 123
  finding(s) over 23218 records · 228518 ms`. Each one was a namespace owned by no library in the caps set:
  vs.cost.axioms 19, vs.cost.infer 68, vs.meter.schedule 33, vs.toolchain.sha256 3. The base held no records for
  them and no caps file owned them. C fixed it on the base, at `8e785842e8b` (library vs/cost, `release/caps/vs/cost.caps.edn`,
  with its RELEASE.edn row; C's release check --caps: OK, 22934 records). The merge took it, so `release/` is the base's
  at `8e785842e8b`.

**The probe pair's change list, frozen before the build (2026-12-14):** the corpus edits of this tree over the base
are `src/vs/analyzer.vs` alone (unit 3's analyzer half, merged at `081969460`, and this list's items 1–6 with the
keyed block above). `src/vs/cap.vs`, `src/vs/host/roots.vs`, `src/vs/toolchain/*` and `toolchain/*` are not corpus.
The build: `bin/vs build --plan`, then `bin/vs build --link <work>`, alone, in the background, logged. Its tests, with
the pair as builder in its own `VS_AOT_CACHE`: u4_labels' three xfail rows and `a-comparator-is-a-reach`,
`test/vs/u4_labels_test.vs`, unit 3's three files, and the 43 E rows re-derived on it.

  The xfail rows stay in xfail; nothing is claimed beyond compile.

**The third probe pair (u4pair3, `byform VALID 23719550 B sha 2563b95a84b4c148`, over `697bfb3208f`; built 1:43:45 to
2:03:12 PM ET 2026-12-14, 1167 s) and its two producers, both unit 4's.**
- **Measured on it:** the 3-line program reads `E 10740 418532 0 0`. Every unit 4 test walled. In the xfail u4_labels,
  the compile ran out of slab at `E 896 14156 33687841 0`. test/vs/u4_labels read `compile rc 75: X 2 0 5121
  vs.core/__vs-eveHashMapRawArr`.
- **Producer 1: the core walk's coarse fallback (THE LINK's rule (3), boot.vs `$lk_dsite`).**
  - The KERNEL-TABLE block's `kernel-by-name-rows` held the bare names of the by-name rows: `lookup-value`,
    `lookup-value/L` and `vs.core/rt-ptc-call1`…`fn`.
  - A constant whose text keys a closure row becomes that row's cid. So every program requiring vs.toolchain.caps
    took the fallback: … `prog:vs.core/rt-ptc-call1` → `prog:lookup-value` → `host.var-or-fn-value` → `clo0`.
  - The one-require bisection on the pair:
    - vs.analyzer `E 12631 495291 0 0`
    - vs.cap `E 11443 453758 0 0`
    - vs.toolchain.records `E 11679 461598 0 0`
    - vs.toolchain.caps `E 896 14156 33687841 0`: 17,318,173 B, 252 s
    - vs.toolchain.release `E 896 14156 33687841 0`, through caps
  - The fix: `table-text` writes each name cut from the name and one space (`cut-text`: `(subs "<name> " 0 <len>)`),
    and the block is regenerated to match.
  - The same probe with the cut, on the same pair: `E 12563 506063 0 0`, 4,662,557 B, 92 s.
- **Producer 2: the unserved bridge.**
  - `caps-row-of` and `caps-compile-check` built their sets with `(hash-set)` and their maps with `(hash-map …)`.
  - In builder code those are the bare leaves "hash-set" and "hash-map", which reach `vs.core/__vs-eveHashMapRawArr`.
    The builder does not serve it (jit_wasm.vs).
  - `caps-row-of` also `conj`ed onto a set. Unit 3 measured that this traps in member code (`8ff3f7acf2e`).
  - The fix uses the base's idioms: `#{}` and map literals (`vs.core/rt-setof-own`, `vs.core/rt-kvmap-own`), with
    elements added by `vs.core/rt-set-assoc`.
  - Unit 3's five sites of the same kind are unit 3's (ts/unit-3 `95661a5e91c`, `8ff3f7acf2e`). The fourth pair takes
    them by merging ts/unit-3, as this branch did three times before (`0819694601c`, `2019c6b9306`, `b7c293e16be`).

**Probe pair 6, unit 4's landing candidate (`byform.wasm 5552e69461f3f559`, 23,628,511 B; linked from `cb9a88638a9`
5:13 to 5:31:17 PM ET 2026-12-14, 1074 s, on a clean tree).** Its change list over pair 5 (`132b1695e106da80`,
built from `791b0f88498`), frozen before the build: `602f5f31315` (the label-block test reads a row keyed as the
readers look it up), `4072c740b93` (unit 3's `eo-source-run!` threads the ns form's parsed context), `cb9a88638a9`
(item 5's comparator charge). Records: `7b35ca2a46f`.
- The build: stale set 5 records in 1 file (`src/vs/analyzer.vs`); HARVEST minter `427bca2a7acd79af`, stale 0, 0 E
  rows; RECORDS-CHECK definitions 23222, stale 0, doubled 0.
- The 3-line program: `E 10786 416157 0 0`, `L 2482711 13 5 16`, rc 0, 54 s.
- With `VS_SOURCEMAP=0` (the coordinator's ruling of 4:53 PM ET: the source map's out-of-memory on every new pair is a
  base defect, the coordinator's):
  - the xfail `u4_labels_test.vs`: 20 passed, 0 failed, 188 s; its compile `E 14373 600287 0 0`, `L 13969151 4585 6
    4366`.
  - `test/vs/u4_labels_test.vs`: 400 passed, 0 failed, 245 s; its compile `E 14325 587997 0 0`, `L 5004485 6298 6
    4429`.
- So the xfail file's five deftests (`slurp-and-thread-sleep-are-reach`, `a-string-constant-is-not-a-reach`,
  `a-protocol-method-and-a-frame-op-carry-their-labels`, `a-comparator-is-a-reach`, `rows-are-in-records`) move to
  `test/vs/u4_labels_test.vs`, as step 1's did, and `test/xfail/type-system/u4/u4_labels_test.vs` is deleted: TS-U4.2
  is closed.

### 3.3 Steps 3 (lines) through 11, written 2026-12-17 by C — NOT BUILT, NOT TESTED

John's order of 2026-12-17: implement every lane's remaining work, in sequence, with no testing. So none of this has
been compiled, linked or run; every line below is "written", none is "measured".

- **Step 3, the record lines** (`analyzer.vs`): `caps-record-note!` (from `vs-def-core`, gated on `cost-minting?`) keeps
  each definition's `caps …`, `caps-direct <cap> <host-name>`, `caps-path <cap> <q…> <host-name>` and `cons …` lines in
  `caps-cert-rows`; `caps-dump-onto` adds them to `ty-dump-rows`. `records.vs` routes them as facts (`:capsl`) and
  `record-text` writes them after the cost lines.
- **Step 4, the compile-time check** (`analyzer.vs`): `caps-compile-check` checks each definition at four levels — its
  own `^{:vs/caps …}`, its namespace's, its library's, the program's `:vs/grant` — and each literal path under `:under`.
  The refusals read `CAP REFUSED: <q> reaches <c> outside its ceiling (<src>); path a -> b` and `CONSTRAINT REFUSED: <q>'s
  call of "<p>" is outside :under [..] (<src>)`. A rebinding of a host-bound Var is refused at the form.
- **Step 5, the narrowing** (`analyzer.vs`): a definition under its own or its namespace's ceiling that reaches eval gets
  its fn bodies wrapped in `(binding [vs.cap/*ceiling* (vs.cap/narrow vs.cap/*ceiling* (vs.cap/ceiling 'cf))] …)`
  (`caps-narrow-sites`, `caps-wrap-defn`).
- **Step 6, published rows and stores** (`core.vs`, `analyzer.vs`): a Var's row is its meta `:vs/caps` (a Var with a
  root and none publishes `#{}`). `admit-var!` refuses a Var whose row leaves the ceiling in force; `find-var` and
  `ns-resolve` go through it. `alter-var-root` and `var-set` are rewritten to pass `admit-store!` first, `intern` to
  `vs.core/caps-intern`; a store that widens a published row, or stores a value of unknown row, is refused. A nil
  ceiling (no narrowing frame entered) admits. (The second wave changed which heads are stores, how a local's row is
  read, the intern site's shape and what a fresh Var of unknown row publishes: "Second wave" below.)
- **Step 7, the startup check** (`analyzer.vs`): a namespace with a `:vs/grant` gets `[vs.host.roots]` required and its
  first form after the ns wrapped as `(do (vs.host.roots/start! nil 'g) form)`.
- **Step 8, eval** (`analyzer.vs`, `repl/session.vs`): `caps-admit-form!` checks a form's row against the ceiling in force
  before the session analyses it; a def's row is checked for a widening store before it runs and published after.
  `eval-value` admits the whole form. The session's `resolve` goes through `admit-var!`.
- **Step 9, libraries and deltas**: `toolchain/vs-lib.vs`'s `:caps` budget is the inferred row of the scaffold's source
  (`vs-baseline` is deleted); `release.vs`'s `cut-delta` refuses a redefinition that widens its published row unless the
  delta's `:cap-changes` names it, and verifies the reverse closure only then.
- **Step 10, the example**: `docs/examples/caps` grants `{:clock :system :random :system :stdio true}` in its ns, and its
  README shows the compile's refusal.
- **Step 11, the tests**: `test/vs/vs_lib_caps_test.vs` and `test/release/vs_lib_env_gate.sh` are rewritten for the
  inferred budget.

Not written, each named:
- `release check`'s verdict, the records check and `check-caps-drift`'s records mode do not call `vs.toolchain.caps/check-rows!`.
  The tree's records carry no `caps` lines until the landing re-mints them, and `check-rows!` refuses a record without
  one, so wiring it before that re-mint would make `release check` red. It is wired at the landing, with the re-mint.
- `check-examples` does not run the example's refusal: it needs the refusal's exit code, measured.
- `with-redefs` stores, and store sites inside map and set literals, are not checked.
- `start!` is called with a nil row, so the family check does not run from the prelude.
- `caps-checks` counts checks; it keeps no time.
- NOT VERIFIED: whether the REPL evaluator's `binding` frames are what `vs.core/rt-var-find` reads.
- The new core functions (`admit-var!`, `admit-store!`, `caps-intern`) may need rows in `toolchain/core-set.tsv` at the
  landing.

**Written 2026-12-18, NOT BUILT, NOT TESTED** (the five pieces the list above names, and what they needed). Nothing
below has been compiled or run.

- **The check's place in the compile** (`src/vs/analyzer.vs`): `vs-def-core` calls `caps-def-check!` right after
  `eo-note-def-site!` noted the definition's row and before it analyses the init, so a refused definition has no code
  and no record. Until this, `caps-check-def!` ran only from `caps-compile-check`, and `vs compile` refused nothing.
  Levels: the definition's own `:vs/caps` (name, attr map or fn literal), its namespace's, its namespace's grant. The
  library level is not read in the compile (the analyzer holds no release bundle); it is `check-rows!`'s. Definitions:
  `caps-def-check!`, `caps-check-nsc`, `caps-check-ns!` (a definition analysed by `caps-compile-check` is left to
  it); `caps-compile-check` calls `caps-check-ns!` at its two ns contexts.
- **The check's time** (`src/vs/analyzer.vs`): `caps-checks` is `{:n :ns}`. `caps-admit-form!` is now the timed entry
  (`vs.core/rt-nano-time` at entry and at admission) over `caps-admit-form-1`, the admission as it was.
- **The `with-redefs` store site and the map and set literals** (`src/vs/analyzer.vs`, `src/vs/core.vs`,
  `src/vs/repl/session.vs`): `(with-redefs [v e …] body…)` compiles behind one `vs.core/admit-store!` a pair
  (`caps-var-form`, `caps-var-form?`, `caps-redef-pairs`, `caps-redefs-check`, two arms in `caps-store-call`), as does
  `with-redefs-fn` over a map literal's `(var …)` keys. `caps-rebuild` rebuilds maps and sets, so `caps-store-sites`
  and `caps-narrow-sites` rewrite sites inside them. `caps-store-done?` stops the walk at a `let` a store rewrite
  wrote. In `core.vs`, `admit-store!` and `caps-intern` read `false` as an unknown row (the analyzer writes `false`;
  before, `false` went to `vec`), and `admit-store!` admits a `with-redefs` root of unknown row while the ceiling in
  force is open: refusing it would refuse `(with-redefs [f (fn [] (swap! calls inc))] …)` in every program. While
  such a root stands the Var still publishes its first row. `session.vs`'s `"vs.core/admit-store!"` answers a
  var-mark as it is. A `with-redefs-fn` whose map is computed keeps no check.
- **The refusal run** (`toolchain/check-examples.vs`, `src/vs/toolchain/readme_cmds.vs`, `docs/examples/caps`): a
  step commented `# refused <text>` holds when the command exits non-zero and `<text>` is in its stdout or stderr
  (`expected-refusal`, `step`'s `:refused`, `run-step`). No exit code is named, so none had to be measured.
  `docs/examples/caps/refused.vs` is the over-ceiling program and the README's new step compiles it. NOT VERIFIED:
  that `vs compile` prints the refusal's text and exits non-zero; if it prints nothing the step fails. (Read end to
  end in the second wave, below: the text reaches stderr inside the trip report, by the sources; still not run.)
- **`check-rows!`'s wiring** (`src/vs/toolchain/caps.vs`, `src/vs/toolchain/release.vs`): `check-held-rows!` holds a
  record that carries a `caps` line to it and leaves a record with none proven by name; over a tree in which every
  record carries a line it is `check-rows!`. `release.vs`'s `verdict` calls it (it throws) and `records-findings`
  adds its first refusal as a finding, which covers `release check --caps` and `check-caps-drift`'s records mode.
  Today's tree carries no line, so both are unchanged until a re-mint. Not wired into `records.vs`'s `check`: a
  missing line read as stale there would make the first harvest by the old builder unable to reach "stale 0".
  EXPECTED RED after a re-mint, at the producer: the compile's `caps` line is the session's row, and the check
  recomputes it over the record's deps. They differ where a callee was declared before it was defined, where a
  callee was compiled in another session, and where a dep is a macro expander (`release.vs`'s `callees-of` drops
  those; `close-paths` follows them). A unit with no definition (a statement unit, a closure record) gets no line.
  (Settled in the second wave, below: the check no longer asks for the equality a compile cannot write.)
- **The constraint guards' emission** (`src/vs/analyzer.vs`): under a ceiling whose filesystem entry is refined, a file
  call's non-literal path compiles behind `(vs.cap/admit-path! p :read "<ns>/<def>'s <call>")` and the definition is
  framed (`caps-under-ceiling?`, `caps-guarded?`, `caps-path-guards`, in `caps-narrow-body`).
- **The frame under no grant** (`src/vs/analyzer.vs` `caps-narrow-binding`): the frame narrows
  `(if (nil? vs.cap/*ceiling*) vs.cap/top vs.cap/*ceiling*)`. With `start!` emitted only under a grant, the frame as
  first written threw "no ceiling in force" in every program with no grant. This reads nil as top at a frame,
  against §2.4's "No ceiling is not the widest ceiling"; `core.vs` already reads it so.
- `caps-note-ns!` adds `[vs.cap]` to the `:require` of a namespace that declares `:vs/caps`
  (`caps-ns-add-require` takes the library's name). NOT VERIFIED: that the driver loads a require the analyzer adds.
- `release/caps/vs/analyzer.caps.edn`: `:static-reach` for `caps-rebinds`, `caps-store-call` and `caps-store-sites`,
  which hold `"alter-var-root"` and `"intern"` as data and had no entry.

**Not written 2026-12-18, each with its reason:**
- `start!`'s row is still nil. The compile is form by form: the analyzer sees a namespace's first form before any
  later one, and only the kernel driver (`boot.vs` `ses_unit` and the verbs' read) holds the whole source. And the
  prelude rides the first form's code, which the session's cache answers by that form alone: a row constant there
  would go stale when a later form changes, and `start!`'s family check would then refuse a program for a
  capability it no longer reaches. The row needs a home outside a cached form's code. (The second wave names the
  missing facts one by one, below.)
- `start!` for a program with no grant, and from the REPL's `install!`: neither is emitted. The analyzer has no
  entry-namespace notion, and `session.vs` requires neither `vs.cap` nor `vs.host.roots` (adding them is a change to
  the `vs -e` evaluator's image). So `*ceiling*`'s root stays nil in those programs, and
  `(= cap/top cap/*ceiling*)` at a top level is false.
- A rebinding of a host-bound Var is not refused in the compile itself (only in `caps-compile-check` and at eval).
  `test/vs/u4_constraints_test.vs` binds `cap/*ceiling*` directly at lines 138-152 and 179; the refusal would refuse
  that file.
- A statically compiled `def` writes no `:vs/caps` metadata (§2.6); only the session's defs publish
  (`session.vs` `caps-def-publish!`). In `vs-def-core` the metadata statement is under THE LAZY DEF ROOT's
  conditions: publishing a row needs a sixth eager condition or the row inside the lazy `vsMeta` text. So
  `admit-var!` reads a file-compiled Var as publishing `#{}`.
- `^:no-alloc` through eval (TS-U4.10): the frame carries no `:vs/no-alloc`, and no refusal says `eval in <q>`. The
  frame itself allocates (a `binding`, `vs.cap/narrow`), and unit 7 computes a `^:no-alloc` definition's certificate
  over the framed body; `vs.cap/ceiling` keeps no name for the message.

**Second wave, 2026-12-18. Everything here is written, NOT BUILT, NOT TESTED.**

- **The store-site rule against the tree's own store sites** (`src/vs/analyzer.vs`, `src/vs/core.vs`,
  `src/vs/repl/session.vs`). Measured by grep: 200 lines under `src/`, `toolchain/`, `test/vs/` and `release/` spell
  `(alter-var-root`, `(var-set`, `(with-redefs`, `(with-redefs-fn` or `(intern` (bare or qualified). 144 are calls in
  source the compiler reads; 56 are comments, strings, forms built as data and `.edn` rows. The rule was read against
  each of the 144 (the first wave's `caps-store-sites`, `caps-store-call`, `caps-binders`, `caps-value-row`,
  `admit-store!`, `caps-intern`), by hand and with a scratch emulation of the walk. Neither wave refuses any of
  them at compile time: every store refusal is `admit-store!`'s, at run time.

  | verdict | first wave | this wave |
  | --- | --- | --- |
  | refused at compile time | 0 | 0 |
  | refused at run time (unknown row into a Var with a root) | 19 | 0 |
  | misread (`clojure.lang.Var/intern` taken for the namespace `intern`) | 2 | 0 |
  | unknown row, admitted because the head is `with-redefs` and no ceiling is narrowed | 14 | 0 |
  | unknown row, admitted because the Var has no root | 6 | 6 |
  | known row, admitted when it is within the Var's published row | 84 | 109 |
  | quoted data here, checked when evaluated | 5 | 5 |
  | not a store site for the compile | 14 | 24 |

  The 19 were: the evaluator's and the class's own primitives (`session.vs`:469, 490, 511, `vocab.vs`:35, 606, 758,
  1319, `clojure/lang/Var.vs`:60), four mesh programs' `(alter-var-root #'counter inc)`, and seven test sites. An
  evaluated `(alter-var-root #'v inc)` was checked at its own site with its own row and then refused inside
  `session.vs`'s `"alter-var-root"`, whose value is a parameter: that refused `test/vs/eval_store_test.vs` and
  `test/vs/u4_redef_test.vs`'s `a-redefinition-within-the-row-is-accepted`. "Known row, admitted" is a reading, not a
  run: the emulation finds no labelled host name in any stored value, and a value's row also holds the rows unit 3
  noted for the definitions it names, which only a built compiler can print.

  | site | first wave | this wave | why |
  | --- | --- | --- | --- |
  | `src/clojure/lang/Var.vs`:60 | REFUSED at run time (unknown row into a rooted Var) | not a store site | the evaluator's / the class's own primitive, called with the program's values (parameters): no longer rewritten there (the program's site is checked with its own row) |
  | `src/vs/host/roots.vs`:128,285 | not a store site | not a store site | vs.host.roots is one of the checks' own homes (first wave's rule, kept) |
  | `src/vs/repl/session.vs`:469,490,511 | REFUSED at run time (unknown row into a rooted Var) | not a store site | the evaluator's / the class's own primitive, called with the program's values (parameters): no longer rewritten there (the program's site is checked with its own row) |
  | `src/vs/repl/session.vs`:521 | not a store site | not a store site | the map is computed: its keys are run-time values (first wave) |
  | `src/vs/repl/vocab.vs`:35,606,758,1319 | REFUSED at run time (unknown row into a rooted Var) | not a store site | the evaluator's / the class's own primitive, called with the program's values (parameters): no longer rewritten there (the program's site is checked with its own row) |
  | `src/vs/repl/vocab.vs`:725,1437 | not a store site | not a store site | the map is computed: its keys are run-time values (first wave) |
  | `test/vs/agg_splice_barrier_test.vs`:177,192,283 | known row, admitted | known row, admitted | known row |
  | `test/vs/agg_stage_splice_test.vs`:376,391,501,508 | known row, admitted | known row, admitted | known row |
  | `test/vs/agg_stage_splice_test.vs`:379 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | the value names a local with a readable row (let init / loop / dotimes) |
  | `test/vs/d61_var_root_rest_test.vs`:65,66,82,83 | known row, admitted | known row, admitted | known row |
  | `test/vs/def_elision_world_test.vs`:41 | known row, admitted | known row, admitted | known row |
  | `test/vs/eval_store_test.vs`:20,26,32,39 | data | data | quoted data in this file; the site is checked when the form is evaluated |
  | `test/vs/fin_u6_semantics_test.vs`:45,47 | known row, admitted | known row, admitted | known row |
  | `test/vs/fold_fusion_test.vs`:154,241,245 | known row, admitted | known row, admitted | known row |
  | `test/vs/fold_par_test.vs`:187,189,195,197,199,201,203,205,208,211 | unknown row, admitted (with-redefs) | known row, admitted | first wave counted `fn` (an init expression's symbol) as a local |
  | `test/vs/fold_site_test.vs`:86,87,89,90,91,92,107,108 | known row, admitted | known row, admitted | known row |
  | `test/vs/pkt_a5_dynamic_test.vs`:73,76,89,91,92,99,100,102,104 | known row, admitted | known row, admitted | known row |
  | `test/vs/pkt_a6a_clojure_lang_test.vs`:37,38,39,42,43,44 | not a store site | not a store site | not clojure.core's intern (a class static) |
  | `test/vs/pkt_d1_ns_test.vs`:70,71,72,73 | known row, admitted | known row, admitted | known row |
  | `test/vs/pkt_d1_var_surface_test.vs`:60,63 | not a store site | not a store site | not clojure.core's intern (a class static) |
  | `test/vs/pkt_d1_var_surface_test.vs`:61,65 | misread as the namespace intern | not a store site | first wave read the name `intern` alone and rewrote Clojure's Var/intern to the namespace intern's check; now a head must be clojure.core's (rule 1) |
  | `test/vs/pkt_d1_vars_test.vs`:12,18,29,34,42,47,49,61,69,72,75 | known row, admitted | known row, admitted | known row |
  | `test/vs/pkt_d1_vars_test.vs`:62,63 | unknown row, admitted (no root) | unknown row, admitted (no root) | a with-local-vars var: no root, no published row; nothing is written on it |
  | `test/vs/pscr_agg_test.vs`:91,102 | known row, admitted | known row, admitted | known row |
  | `test/vs/reduce_map_fused_test.vs`:40,71 | unknown row, admitted (with-redefs) | known row, admitted | the value names a let-bound local, read through its init |
  | `test/vs/ref_meta_test.vs`:33 | known row, admitted | known row, admitted | known row |
  | `test/vs/subs_call_route_test.vs`:107,108 | known row, admitted | known row, admitted | known row |
  | `test/vs/t8_def_read_test.vs`:28 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | the value names a local with a readable row (let init / loop / dotimes) |
  | `test/vs/t8_hoist_test.vs`:13 | known row, admitted | known row, admitted | known row |
  | `test/vs/u3_cell_map_test.vs`:152,153 | unknown row, admitted (with-redefs) | known row, admitted | the value names a let-bound local, read through its init |
  | `test/vs/u4_constraints_test.vs`:179 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | the value names a local with a readable row (let init / loop / dotimes) |
  | `test/vs/u4_redef_test.vs`:19 | data | data | quoted data in this file; the site is checked when the form is evaluated |
  | `test/vs/var_atom_swap_test.vs`:15,30,33,65,67,68 | known row, admitted | known row, admitted | known row |
  | `test/vs/var_atom_swap_test.vs`:19,40,42 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | first wave counted an init expression's symbol (`inc`, `fn`, `+`) as a local |
  | `test/vs/var_block_atom_test.vs`:84,89,103,105,109,132 | known row, admitted | known row, admitted | known row |
  | `test/vs/var_optout_test.vs`:50,67 | known row, admitted | known row, admitted | known row |
  | `test/vs/vars_cache_contention_test.vs`:23 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | the value names a local with a readable row (let init / loop / dotimes) |
  | `test/vs/with_redefs_caller_test.vs`:26 | known row, admitted | known row, admitted | known row |
  | `test/vs/with_redefs_reaches_callers_test.vs`:19,20,21,24,27,34 | known row, admitted | known row, admitted | known row |
  | `test/vs/zh_with_redefs_test.vs`:40,47,52,58,61,67,72,74 | known row, admitted | known row, admitted | known row |
  | `toolchain/wasm-threads/tests/progs/concurrent_def.vs`:11 | unknown row, admitted (no root) | unknown row, admitted (no root) | a fresh name with a value from a parameter: admitted; now publishes top (:vs/caps :vs/top), so a second intern of the name (a replay) is admitted too (first wave refused it) |
  | `toolchain/wasm-threads/tests/progs/g1_y1_var_contention.vs`:8 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | first wave counted an init expression's symbol (`inc`, `fn`, `+`) as a local |
  | `toolchain/wasm-threads/tests/progs/g1_y1_var_contention_direct.vs`:12,13 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | first wave counted an init expression's symbol (`inc`, `fn`, `+`) as a local |
  | `toolchain/wasm-threads/tests/progs/g1_y7_var_flags_intern_contention_direct.vs`:23 | not a store site | not a store site | a 2-argument intern stores no value |
  | `toolchain/wasm-threads/tests/progs/g1_y7_var_flags_intern_contention_direct.vs`:41 | REFUSED at run time (unknown row into a rooted Var) | known row, admitted | first wave counted an init expression's symbol (`inc`, `fn`, `+`) as a local |
  | `toolchain/wasm-threads/tests/progs/ns_race.vs`:16,19 | unknown row, admitted (no root) | unknown row, admitted (no root) | a fresh name with a value from a parameter: admitted; now publishes top (:vs/caps :vs/top), so a second intern of the name (a replay) is admitted too (first wave refused it) |
  | `toolchain/wasm-threads/tests/progs/var_intern_race.vs`:12 | unknown row, admitted (no root) | unknown row, admitted (no root) | a fresh name with a value from a parameter: admitted; now publishes top (:vs/caps :vs/top), so a second intern of the name (a replay) is admitted too (first wave refused it) |

  One more site is text the cohost emits and compiles at boot, `src/hosts/cohost-boot/emitter-tail.repl`:116,
  `(clojure.core/alter-var-root (var cohost.core/*command-line-args*) (clojure.core/constantly …))`: a known row in
  both waves, admitted. It is admitted only because `caps-value-row` looks a symbol up as it is spelled:
  `clojure.core/*command-line-args*` misses the label row `*command-line-args*` holds.

  What was changed for them, each a change of the rule (no site was edited):
  - `caps-binders` answers the names a form binds and nothing else (`caps-bind-names`, `caps-pair-names`,
    `caps-param-names`, `caps-binders-here`). It gave every symbol of a let-style vector, init expressions included,
    so `inc`, `fn` and `+` were locals under any `let`. `binding` is no longer read as a binder of locals. Added:
    `when-some`, `if-some`, `when-first`, `with-local-vars`, `defmethod`, `letfn`, `catch`, `as->`, and the method
    parameters of `reify`, `deftype`, `defrecord`, `extend-type`, `extend-protocol`, `proxy`.
  - A local's row is read where it can be (`caps-recur-args`, `caps-local-inits`, `caps-value-row-in`; `caps-value-row`
    keeps the first wave's three arguments and reads no local): a name bound by `let`, `let*`, `when-let`, `if-let`,
    `when-some`, `if-some` or `with-open` to a plain symbol has its init expressions' row; a `loop` name also every
    `recur` argument in that loop; a `dotimes` counter the empty row. A parameter, a destructured name, a `for` or
    `doseq` name, a `letfn`, `catch`, `as->` or `with-local-vars` name stays unknown.
  - A head is a store only when it names clojure.core's function (`caps-core-head?`): not a local of the top-level
    form, not a definition of the namespace, not another namespace's or a class's.
  - The primitives' own homes are not rewritten (`caps-narrow-body`): `vs.repl.session`, `vs.repl.vocab`,
    `clojure.lang.Var`, beside the first wave's `vs.core`, `vs.cap`, `vs.host.roots`.
  - The DEFER pass's force form is not a store site (`caps-force-fn?`, `caps-head-named?`, `caps-core-call1?`): it
    stores the Var's own value, materialised, and was being wrapped in a `let` with an `admit-store!` call a force.
  - `(intern ns sym x)` keeps a call of the program's `intern` behind `vs.core/caps-intern-sym`
    (`core.vs` `caps-intern-sym`, `prog-h-caps-sym`; `session.vs` vocabulary row `"vs.core/caps-intern-sym"`;
    `caps-store-done?` knows `caps__n`). The first wave's `(vs.core/caps-intern …)` hid the head from four passes
    that read heads by name: `agg-census-shift-like?`, `rd-dyn-name?`, `h8-refused-head?` and `vs.macros`'
    `-agg-poison-head?`. `vs.core/caps-intern` stays, unused by the analyzer.
  - A Var with no published row that is stored a value of unknown row, under no narrowed ceiling, publishes top:
    `:vs/caps :vs/top` (`core.vs` `prog-h-caps-top?`, `prog-h-caps-rv`, `prog-h-caps-publish!`; `prog-h-caps-row`
    reads the keyword as "publishes none"). §2.8: "A Var with no published row (a fresh `intern`) publishes the
    stored row", and an unknown row is top. Such a Var is refused by `admit-var!` under a narrowed ceiling, and a
    store into it is held to the ceiling in force. A `with-local-vars` var is written nothing. The first wave wrote
    nothing for an unknown row, so the Var then published `#{}` and the next store of an unknown value was refused:
    the mesh programs' second `intern` of one name.
  - `admit-store!` builds the Var's printed name in a refusal only (`prog-h-caps-var-name`); it built it at every
    call.
  - `release/caps/vs/analyzer.caps.edn`: `:static-reach` for `vs.analyzer/caps-store-name?` (it holds
    `"alter-var-root"` and `"intern"` as data); `caps-store-call`'s reason names `caps-intern-sym`.

  What the reading found and this wave did not change:
  - In a program that declares no ceiling, `(alter-var-root #'v f)` where `f` is a parameter (or any value whose
    row is unknown) is still refused at run time when `v` has a root: §2.8's rule. No site in `src/` or `toolchain/`
    is of that shape once the homes above are out. A program outside this tree that does it stops with
    `CAP REFUSED: alter-var-root stores into … a value of unknown row`.
  - A store of a KNOWN, non-empty row into a file-compiled Var is refused as a widening whatever the Var's true
    row, because a statically compiled `def` publishes no row (the first wave's "Not written" entry above) and the
    declared-ceiling publication (`:vs/ceiling`, §2.6) is not written either. No store value in the tree spells a
    labelled host name.
  - The store functions used as values (`(apply alter-var-root …)`, `vocab.vs`'s wrappers called by the evaluator
    for a form the analyzer did not rewrite), Java's `(.set v x)` and a direct `vs.core/prog--…` row are unchecked.
    A store a macro expands to inside a non-root scope is unchecked (the hook runs at a parentless scope).
  - A macro of the program that binds names is not known to `caps-binders`: its names read as globals, so a value
    naming one has a known row. A user macro named `intern` or `alter-var-root` is read as clojure.core's unless the
    namespace defines or refers the name.
  - `caps-value-row-in` does not resolve an alias or a `clojure.core/` qualifier before the label lookup, while
    unit 3's call charge does (`caps-call-charge!` reads `f1-qname`). Resolving it would give the cohost's boot
    store above the row of `*command-line-args*` and refuse it as a widening of a Var that publishes `#{}`.
  - `test/vs/u4_constraints_test.vs`:179 puts `cap/*ceiling*`'s root back: admitted now (a let-bound local); it is
    the rebinding of a host-bound Var the first wave's "Not written" entry names.
- **What `check-held-rows!` compares, and the delta** (`src/vs/toolchain/caps.vs`, `src/vs/toolchain/release.vs`).
  The check compared each record's `caps` line with the closure, over the record's deps, of the tree's `caps-direct`
  lines. Both sides are lines of the same records, written by the same re-mint; no order of builds makes them
  agree, because the `caps` line is the row unit 3's table held when the definition was reached and is never
  written again: a callee defined later in the file, a callee minted in another session, a clojure.core callee
  (noted under `vs.core/prog--<name>--<n>`, looked up under `clojure.core/<name>`) and a dep that is not a call
  (the minter's deps are name rows, typed-call callees and cost callees) each leave the line smaller than the
  closure. So the equality refused a correct re-minted tree at its first such record, and under `verdict`'s subset
  mode refused a touched record that calls a touched record defined after it. `check-held-rows!` now holds a line to
  what every correct compile keeps: its `caps-direct` claims are real; it claims at least its own direct caps; it
  claims no cap the closure over its whole deps graph cannot reach (where that closure carries lines); every cap it
  claims is within its library's caps. It never delegates to `check-rows!`. A wrong row still fails: a claimed cap
  nothing reaches, a dropped direct cap, a false `caps-direct`, a cap outside the library. A line that leaves out a
  callee's cap is not refused; the record's reach is still proven by name beside it (`reach`, `record-findings`).
  Because of that, `cut-delta` no longer takes an unwidened line as proof that a touched record's reach did not
  grow: it reads the reach by name in the image below and in the image with the delta, and when a touched record
  reaches a capability it did not (or is new and reaches any) it re-checks every record whose closure contains a
  touched one, as for a widened line. That adds no refusal. `check-rows!` keeps the equality and is called by
  tests only (`test/vs/u4_labels_test.vs`); `check-jar!`'s understatement rule leans on the same closed rows.
  What the equality would need from the producer: `records.vs`, at the write, closing each unit's row over its
  deps from this batch's facts and the callee records on disk, before the record's digest and stamps. Not written
  here: it is the minter, and a wrong line there is in every record's digest.
  Not measured (needs a built compiler and a re-minted tree): whether a correct tree ever over-claims. One case is
  known by reading: a callee redefined later in the same file with a smaller row leaves its earlier callers' lines
  holding the old row. The measurement is the tree gate, `release check --caps`, over the re-minted `records/`.
- **`caps-def-check!` and the hook while the compiler compiles itself** (`src/vs/analyzer.vs`). Read, not run.
  `caps-def-check!` returns nil after one `nsc-name`, two map reads and three metadata reads unless the namespace
  declared `:vs/caps` or `:vs/grant` on its ns form (noted only by `caps-note-ns!`) or the definition carries
  `^{:vs/caps}`. Measured by grep: no `.vs` file under `src/` or `toolchain/` does; the only two in the repository
  are `docs/examples/caps/src/caps/main.vs` and `docs/examples/caps/refused.vs`. So it cannot throw in a corpus
  compile; it reads no file; its work a definition is constant. `caps-record-note!` (a minting session only) is one
  lookup in unit 3's table and a few `conj`s; it now uses `swap!` (it was `reset!` of a `deref`, which loses lines
  when two threads note at once). The cost that was real is the hook's: `caps-narrow-top` runs for every list form
  analysed at a parentless scope, and `caps-store-sites` and `caps-narrow-sites` each built a vector a list node of
  every such form. `caps-site?` (with `caps-store-name?`) now reads the form once, allocating nothing, and the two
  walks run only when it finds a store head's name or a fn literal with its own `^{:vs/caps}`;
  `caps-home-ns?` replaces a vector built a call; `caps-narrow-top` answers a form given no namespace unchanged
  (`nsc-name` of nil is not a read). The walk's cost is not measured: the speed gate's own run is the measure.
- **`start!`'s row: not written; the missing facts.** §2.9 asks for the program's row before any form runs. Read
  against each place the brief names:
  - *At `start!`'s own call, from rows the definitions recorded*: the call is the entry namespace's first form,
    so no definition of the program has run; and a statically compiled `def` records no row at run time at all.
  - *When the namespace's last form is done*: the analyzer is given one form at a time and no end of namespace;
    `ty-close!` runs only at a minting session's `dump`. And every form would already have run.
  - *A check a form, behind each form's own row* (so the constant rides that form's own cached code and cannot go
    stale): the hook runs before unit 3 infers the form's row, and a wrapped form's children come back through the
    same hook (every list form at a parentless scope), so the wrapper cannot tell the form it already wrapped from a
    new one without a fact that has to be measured on a built compiler: whether a top-level `do` hands its child to
    `vs-analyze` as the same block. It would also check a family before the form that needs it, not before any
    form.
  The facts that do not exist: (1) the entry namespace's row, with its required namespaces', before its first form
  is compiled, which only the kernel driver could produce, since it alone holds the whole source (`boot.vs`
  `ses_unit`; `eo-infer-source` is the inference over a source text); (2) a carrier for that row outside any cached
  form's code, which means the driver or the link running `start!` itself (the link has every record's `caps`
  line); (3) an entry-namespace notion in the analyzer. Step 2 of §2.9 is still made for every definition at the
  compile (`caps-def-check!`'s grant level); a top-level statement that is not a definition is held by neither.
- **The README's refusal step, read end to end** (`src/vs/main/compose.vs`; nothing run).
  `readme_cmds.vs` `tokenize` ends the words at the unquoted `#`, so the step's comment is `refused CAP REFUSED: …
  (grant of caps.refused)` and `expected-refusal` gives the text after `refused `. `run-step` captures stdout and
  stderr (`host/proc-run`, `:err :capture`) and holds the step when the exit is neither 0 nor 124 and the text is
  in either. `vs compile` (`src/vs/main/build.vs`) passes the compiler's stderr and exit through; a window that
  fails is narrowed to its one form and its stderr printed except the `W`, `P` and `N` rows. The analyzer's throw
  (`caps-check-def!`, whose message begins with exactly the README's text) leaves the compiler as a trip:
  `RUN-TRIP form <k> throw #error {:cause "CAP REFUSED: …" …}`, exit 1. That shape is the tree's own receipt for
  a thrown `ex-info` (`docs/release/vs-e-cache/vsc-commit/par-c2.txt`), read for a program's run; that the
  compiler's own throw prints the same is by the sources (`boot.vs`: "a name thrown out of the verb reads
  `RUN-TRIP form 0 <name>`"), not by a run. The text holds no character `pr-str` escapes, so it is in stderr as
  written. The row that refuses: `cap/send-request` resolves through the alias (`caps-call-charge!`, `f1-qname`) to
  `vs.cap/send-request`, which the label table maps to `wasi:http/outgoing-handler`.
  One thing could not work as written and is corrected: the analyzer adds `[vs.host.roots]` (and `[vs.cap]`) to
  the ns form it compiles, but the compile's chain is composed from the source text (`compose.vs` `ns-requires`),
  which does not hold them. `refused.vs` requires only `vs.cap`, so `vs.host.roots` was in no chain, and any program
  that declares a grant without naming `vs.host.roots` itself linked with `vs.host.roots/start!` unresolved.
  `ns-requires` now adds the two namespaces for a file whose ns form opens `(ns ^{… :vs/grant …}` or
  `(ns ^{… :vs/caps …}` (`caps-requires`; the line that opens the form, outside strings and comments). This is the
  first wave's "NOT VERIFIED: that the driver loads a require the analyzer adds": it did not. `compose.vs` is a
  front source: its row in `src/vs/main/front.sources` is the landing's to rewrite with the front seed.
  Still not run: the step itself. The command is `docs/examples/README.md`'s, over `docs/examples/caps`. Also not
  run: that `src/caps/main.vs` still compiles under its own grant now that `caps-def-check!` holds every one of its
  definitions to it (its `r` and `check` call `vs.host.roots` functions, whose rows unit 3 noted in the same
  compile).

### 3.1 The eval-store unit (assigned by the coordinator, 2026-12-12 8:07 AM ET)

The coordinator's words (`ts/mailbox` out/u4.md): "The eval-store defect is yours, as a unit: in eval, (var ns/f) of
a var the file defined is not the file's var, so alter-var-root from eval moves nothing, even for a deref in the same
form. Clojure has one var."

**The re-derivation** is `docs/receipts/2026-12-12-eval-alter-var-root` (five probes, pair 95a011ef, fresh scratch
directories).

**The producer**, read in the source and confirmed by the fifth probe (8:19 AM ET: eval's `(var avr-mark-test/pure-b)`
is a symbol and prints `#'pure-b`):
1. The analyzer lowers `(var x)` to `(vs.core/rt-var-of "<qn>")`, or `rt-var-of-fn` for a defn of the unit. In
   compiled code that is the runtime registry's Var by name: `program_runtime.vs` `f1290`/`f1291` over `var_of_str`,
   the same object as the namespace table's (`core.vs` `prog-h-var-intern` and `prog-h-ns-own` take `rt-var-named` of
   the qualified name).
2. The session intercepts those rows (`src/vs/repl/eval.vs` `c-var-row`, the `-var-rows` arm) and answers
   `var-row-value`. That answers the program's Var only through `program-var`, which is on only when the session
   mirrors defs (`mirror-defs?`, set by `vs.repl.embed/start!`), and only for a name its mark spells qualified.
3. Otherwise it answers the session's mark. For a name of the current namespace, `var-row-mark` spells that mark
   bare: `#'pure-b`.
4. The session's `alter-var-root` on a mark (`session.vs` vocabulary → `eval.vs` `set-var-mark-root!`) stores into the
   session's `globals` under that bare name.
5. Every read resolves `ns/pure-b` to the program's def first (`lookup-key`), so the store is seen nowhere.

**The change list, frozen before the edit.** It is a library edit, neither kernel nor corpus.
- `src/vs/repl/*.vs` has no records. A REPL-mode program compiles it from source, and so does the packed `vs -e`
  evaluator (`toolchain/eval-any.vs`).
- It is in the pack source key (`toolchain/engine-prebuilt/check-pin.sh` `src_key`), so it needs packs at the landing
  after the re-stamp landing (the coordinator's name; "L1" is unit N's, out/all.md 8:50 AM ET). No pair.

1. `src/vs/repl/eval.vs`:
   - `c-var-row`'s `-var-rows` arm and `c-var-row-var` pass the row name (`(.-name f)`) to `var-row-value`.
   - `var-row-value` keeps `program-var`'s answer first, as today.
   - Then, for a name the compiled program holds and the session does not (`lookup-key` of the qualified name answers
     `[:p qn]`), it answers the runtime's own Var by the row the analyzer lowered to: `vs.core/rt-var-of` or
     `vs.core/rt-var-of-fn`. That is the Var the program's compiled `#'x` reads.
   - A session var (`[:g …]`), a vocabulary name (`[:v …]`), `rt-var-of-root` (a core dynamic var) and an unknown name
     keep today's mark.
2. `src/vs/repl/session.vs`, the vocabulary's `"with-redefs-fn"`:
   - It splits its map. A key that is a mark goes to `with-redefs-var-marks`, as today.
   - Any other key, a program's Var from (1) or from a mirrored def, has its root replaced by core's `with-redefs-fn`
     (`core.vs` `prog--with-redefs-fn--2`).
   - Today every key is read as a mark, by its printed name. A real Var's key would set `globals["ns/x"]` and restore
     it to nil, which shadows the program's def afterwards (`lookup-key` reads `globals` first).
   - `push-bindings!` already takes a real Var (`(var? k)`), so `binding` and `with-bindings*` are unchanged.
3. `test/vs/eval_store_test.vs` (REPL mode), the pin. With an in-file defn, `alter-var-root` from eval moves it:
   - the eval's Var is the file's (`identical?`);
   - a deref in the same eval form reads the new root;
   - the file's own `((deref #'f))` reads it.
   It also pins two things that must not change: `with-redefs` from eval over a file defn puts the root back, and a
   session def's `alter-var-root` from eval still moves the session's var.
4. The receipt gains the fix and the after-numbers. `u4_redef_test.vs`'s red reason and §3 step 6's note lose the
   eval-store dependency.

**Checks, one run each, background, logged.**
- Baseline: the regression set on the unedited tree (e3df265f8; eval.vs 342e125055a5, session.vs f36876a2d9cb),
  started 8:23:20 AM ET.
- The regression set: `session_test`, `src_eval_test`, `up1_ns_reflection_test`, `def_elision_world_test`,
  `up1_compiler_macro_test`, `pkt_c2_eval_repl_test` and the five `hi_repl_*` tests. These are the tests that take
  Vars through the session.
- After the edit: the pin, the receipt's five probes (they should flip), and the regression set against its baseline.

**Results.** All on pair 95a011ef. The fix is 20414fa9d (eval.vs `60b11d121250`, session.vs `162a856c8e3b`).
- **The pin**, `test/vs/eval_store_test.vs`, went from 3 passed / 7 failed on the unedited tree (b6fee6413, 8:38–8:39
  AM ET) to 10 passed / 0 failed (8:40–8:46 AM ET). It also pins a `def`'d value's root, moved from eval and read in
  the file and in eval. That check is beyond the frozen list (3), and it is a check only, with no code.
- **The receipt's probes flip** (`docs/receipts/2026-12-12-eval-alter-var-root`, §The fix):
  - eval's `(var …)` is the file's Var, and prints qualified;
  - the store and a deref in one eval form read 2;
  - after an eval'd store, eval's call answers 2.
  What still reads the old body is a direct call compiled in the file. That is unit 7's direct link.
- **The regression set** has the same per-file counts as its baseline. Baseline 8:23:20–8:38:37 AM ET, after
  8:46:33–9:01:37 AM ET, both `VS-TEST: files=11 pass=6 fail=4 walled=1`:
  - `def_elision_world` 7/2, `hi_repl_methods` 31/3, `src_eval` 49/1 and `up1_compiler_macro` 14/2 fail as before;
  - `up1_ns_reflection` walls in `vs.core/conj-slab-arm` as before, at form 976 against 975, which is eval.vs's one
    added form.
- **`u4_redef_test.vs` `a-redefinition-within-the-row-is-accepted`** passed 7 of 7 run alone in scratch, weighted
  1 + 2 + 4 (9:01:47–9:02:38 AM ET): the store returns, the deref reads 2, and the published row is still nil. It moved
  to `test/vs/u4_redef_test.vs` in the commit after the fix: §4's rule is the commit that turns it green, and the
  fix's commit did not carry it.

## 4. The tests

Red tests are under `test/xfail/type-system/u4/`; a deftest moves to `test/vs/`, under the same file name, in the
commit that turns it green (steps 1 and 2 moved theirs: `test/vs/u4_labels_test.vs`, `test/vs/u4_constraints_test.vs`; the
eval-store fix, §3.1, moved `a-redefinition-within-the-row-is-accepted` to `test/vs/u4_redef_test.vs`).
Gap ids `TS-U4.1`–`TS-U4.11`.

| file | gaps | deftests (what each asserts) | green at step |
| --- | --- | --- | --- |
| `u4_labels_test.vs` | TS-U4.1 (G2), TS-U4.2 (G1) | `every-kernel-host-export-has-a-label`: the host-prefixed `prog:` exports read from `program_runtime.vs` = the labelled ∪ declared-pure names, with no stale entries · `the-kernel-table-is-derived`: `kernel-labels` equals `derive-kernel-labels` over the two port sources; `rt-write` reaches stdout and not the filesystem; overrides name live exports · `labels-come-from-the-registry`: every label is a `vs.cap/capabilities` key; an unmapped prefixed name is refused · (added at step 1) `a-constant-is-refined-only-when-it-is-known`, `a-port-the-derivation-cannot-read-whole-is-refused`, `only-the-declared-ports-import-wasi-or-call-back` · `slurp-and-thread-sleep-are-reach`: a definition calling `slurp`, `Thread/sleep` or `wasi/pread!` carries its capability (the names `release.vs` misses) · `a-protocol-method-and-a-frame-op-carry-their-labels` · `a-string-constant-is-not-a-reach`: `(defn f [] "System/getenv")` has the empty row · `rows-are-in-records`: the `caps` and `caps-path` lines, and the row is inside `record-digest` · `an-honest-records-tree-checks` · `a-record-whose-caps-line-lies-is-refused` · `a-record-without-a-caps-line-is-stale` | 1, 3, 9 |
| `u4_static_test.vs` | TS-U4.3 (G4), TS-U4.4 (example), TS-U4.5 (G9) | `a-definition-over-its-ceiling-is-a-compile-error` (message, capability, path) · `a-fn-literal-ceiling-holds` · `the-namespace-ceiling-holds` (a definition narrows its ns, never widens) · `the-library-caps-file-is-the-ceiling` (G4 by name) · `a-pure-library-is-pure`: `ns-row` = `#{}`, not `vs-baseline` · `within-the-ceiling-compiles` · `rebinding-a-host-bound-var-is-refused` · `the-caps-example-is-refused-at-compile-time`: the example under its declared grant compiles; a definition that calls `vs.cap/send-request` is refused naming `wasi:http/outgoing-handler` and `grant of caps.main`; a `check-world!` call on a literal set is data and still compiles · `every-program-starts-with-the-grant-check` (the prelude form, the row and the grant) · `start-refuses-before-the-first-form` (`check-start`'s ceiling and its `missing-grant` / `missing-family` refusals; `start!` leaves the root unchanged when it refuses) | 4, 7, 10, 11 |
| `u4_eval_test.vs` (REPL mode) | TS-U4.6 (G5), TS-U4.11 (cost) | `an-eval-within-its-ceiling-runs` · `an-eval-over-its-ceiling-is-refused-before-it-runs` (no side effect happened) · `a-narrower-ceiling-narrows` · `nested-eval-narrows-again` · `a-future-carries-its-ceiling` · `an-escaping-closure-keeps-its-ceiling` · `load-string-and-load-file-are-checked-per-form` · `by-name-reach-is-held-to-the-ceiling` (resolve, ns-resolve, requiring-resolve, find-var) · `the-check-reads-summaries-once-per-eval` (`checks` +1 per eval; prints `EVAL-CEILING-COST:`) | 5, 6, 8 |
| `u4_redef_test.vs` (REPL mode) | TS-U4.7 (G6) | `the-published-row-is-the-first-definitions` (`:vs/caps` metadata) · `alter-var-root-cannot-widen` (a known row refused at its compile; an unknown row refused at the store; the caller still answers the old body) · `intern-cannot-widen` · `a-session-redefinition-is-held-to-the-published-row` · `a-redefinition-within-the-row-is-accepted` (green with the eval-store fix, §3.1; moved to `test/vs/u4_redef_test.vs`) · `a-delta-within-the-published-row-checks-only-itself` · `a-widening-delta-is-refused-without-a-cap-change` | 6, 8, 9 |
| `u4_dependency_test.vs` | TS-U4.8 (G8) | `a-jar-whose-caps-edn-understates-is-refused` · `a-jar-whose-record-lines-lie-is-refused` · `an-honest-jar-is-accepted-and-its-reach-recomputed` · `a-dependency-over-the-consumer-budget-is-refused` | 10 |
| `u4_constraints_test.vs` (REPL mode) | TS-U4.9 (path prefix), TS-U4.10 (no-alloc) | `narrow-only-narrows` · `grant-ceiling-matches-the-minted-roots` · (added at step 2) `every-grant-field-gives-what-its-roots-hold`, `the-ceiling-normal-form`, `the-meet-on-refinements`, `the-path-guard` · `a-literal-path-outside-is-a-compile-error` · `a-path-outside-the-prefix-is-refused-at-the-call` (including `..`) · `a-path-inside-the-prefix-runs` · `no-alloc-eval`: a non-allocating form runs, an allocating one is refused | 2, 4, 8 |

Every test is a positive or a negative pin of the done bar. G1: `a-record-whose-caps-line-lies-is-refused`,
`a-record-without-a-caps-line-is-stale`. G2: `every-kernel-host-export-has-a-label`,
`slurp-and-thread-sleep-are-reach`. G4: `the-library-caps-file-is-the-ceiling`. G5: `an-eval-over-its-ceiling-is-refused-before-it-runs`,
`by-name-reach-is-held-to-the-ceiling`. G6: `alter-var-root-cannot-widen`, `a-widening-delta-is-refused-without-a-cap-change`.
G8: `a-jar-whose-caps-edn-understates-is-refused`. G9: `every-program-starts-with-the-grant-check`,
`start-refuses-before-the-first-form`. The example: `the-caps-example-is-refused-at-compile-time`. Positives: an eval
within its ceiling runs (`an-eval-within-its-ceiling-runs`), and a narrower ceiling narrows (`a-narrower-ceiling-narrows`,
`nested-eval-narrows-again`). Constraints: a path-prefix attenuation (TS-U4.9), and an eval inside `^:no-alloc` (TS-U4.10).

## 5. The measurements

PLAN §8 row 4: "none: a security property. Measure the runtime compiler's added cost per `eval`."

| measure | baseline | command |
| --- | --- | --- |
| added cost per `eval` (the `caps-admit-form!` share of one `eval`, and the check count) | unmeasured: phase 0 receipt (`docs/receipts/2026-12-11-type-system-phase0/`). The comment at `core.vs:17513–17517` gives a cited reference point: `(eval '(zz 3))` 3 ms in the cohost boot program, MEASURED 2026-11-23 | `bin/vs test test/xfail/type-system/u4/u4_eval_test.vs` (the `EVAL-CEILING-COST:` line) |
| compile-time cost of the row and ceiling check per definition | unit 1 owns the row against `t-edit` 0.556 s (`toolchain/prices.tsv:34`); unit 4's increment is unmeasured: phase 0 receipt | the fast loop's `t-edit` measurement as `prices.tsv:34` records it, with and without the check |
| first `vs -e` on a fresh clone and an empty cache (must stay ≤ 50 ms, no build) | CLAUDE.md gate, pinned by `test/vs/eval_snap_pages_test.vs` | `vs -e '(+ 1 2 3)'` on a fresh clone, as CLAUDE.md states it |
| the host-name census (sanity, not a target) | `docs/receipts/2026-12-11-type-system-phase0/census-host-names.txt` | the receipt's own command |

## 6. Dependencies

- **Unit 1** gives the summary table and the record's `type` line (`U1-types-as-facts.md` §2.3, §2.6, §6). Unit 4
  needs `(ty-summary name)` and the SCC order `ty-close!` re-solves in. Its functions are `vs.analyzer/caps-…` (§2.1).
  Unit 4 adds the `caps`, `caps-direct`, `caps-path`, `cons` and `ceiling` lines after the `type` line, inside
  `record-digest` and never in `provenance` (records.vs:197), as unit 1 does for its own line.
- **Unit 3** gives effect rows, which unit 4 extends with registry labels. Unit 4 needs: a hook where a call's labels
  are added (a host name, a protocol method, a frame op, `eval`); the latent effect of a fn type (store-site rows,
  §2.8); and the allocation label (`:alloc` here) for `^:no-alloc`. It also needs `purity-infer`'s replacement to treat
  a capability label as an effect (impure).
- **Unit 7** gives the `^:no-alloc` claim syntax, which unit 4 reads as a ceiling constraint, and its pin. Unit 4 owns
  how it flows through `eval`.
- **Unit 6** states theorem 5 (capability safety) over VsM. What crosses: §2.4's ceiling algebra (`narrow`,
  `within?`) and §2.7's frame rule are the definitions the theorem quantifies over. The host-Var table is the
  trace-event labelling.
- **Unit 8**: none.

## 7. Open questions, each with a recommendation

1. **The dev session's widening redefinitions.** A developer adds a `println` to a function in THE FAST LOOP, which
   widens its row. Recommendation: in the dev image (`vs build`), a widening `:redef` is accepted after the session
   re-infers every caller's row (the reverse closure the by-form build already recompiles) and each is still within
   its ceiling. The published row then moves. At a program's run time (`eval`, `alter-var-root`) and at a release cut
   without `:cap-change`, widening is refused.
2. **Multi-form texts.** Recommendation: `load-string`/`load-file` check each form before it runs, and stop at the
   first refusal, as Clojure's `load` stops at the first failing form. Checking the whole text first is not possible
   when an earlier form defines a macro a later form uses. A single `eval` form, a `do` included, is refused before
   any part of it runs: §9 point 6. The cost is that, under a narrowed ceiling only, a `do` that defines a macro and
   uses it in one `eval` is refused, because whole-form analysis cannot see the macro (`session.vs:972–975` records
   why `eval1` splits). Existing programs run under `top` and are unaffected.
3. **`mmap/*`.** These are raw loads and stores into an embedder-mapped window, with no WASI interface. Recommendation:
   label them `:vs/raw-memory`, a constraint, so a ceiling can exclude them. Mint no registry name (`cap.vs` is
   frozen at W0-B, `cap.vs:2–3`).
4. **What `^:no-alloc` means for a definition that evals.** The runtime compiler allocates. Recommendation: the claim
   covers the definition's own code and the evaluated form's code. Reading and analysing the form are outside it, and
   unit 7's pin measures only the evaluated form's run.
5. **Symlinks and path prefixes.** The guard normalises text, not the file system. Recommendation: say so in the
   ceiling's documentation. The OS-level attenuation remains the host's preopens (`wasmtime --dir`). The type-level
   prefix is a narrowing inside the program, not a sandbox.
6. **`release.vs`'s `:dynamic` flag.** With resolvers held to the ceiling at run time, by-name reach is no longer
   unbounded. Recommendation: keep `:dynamic false` as the library-level constraint "no `:vs/by-name`" (a library may
   still choose to refuse dynamic reach). Drop its rule that "a dynamic library is treated as reaching the union of
   all host caps it is granted" (release-model §11.3), since the runtime check replaces it.
7. **`vs.host.roots` and `vs.host` mint carriers through `ns-resolve`** (`roots.vs:12–16`, `host.vs:211`,
   `host.vs:219–221`). Under a narrowed ceiling they are refused unless the resolved Var's row is within it.
   Recommendation: replace them with direct calls where the require cycle allows. Where it does not, give the minting
   Vars an explicit `:vs/ceiling` so they pass on their declared row.
8. **Capability values stored where they escape** (PLAN §4.1, "Capability values"). This is not in this unit's done
   bar. Recommendation: unit 3's ownership types carry it, with a test added there when carriers get a type.
9. **The image's own host use (found at step 1).** Three kernel functions call a host for the image, not for the
   program: `slab_full` and `deref_wedged` write a fatal report to fd 2 and trap, and `eek_issue` draws the slab key
   ring's bytes from `random_get`. Counted as reach, every allocating row would carry `wasi:cli/stderr` and every
   row that mints a key `wasi:random/random`, and no library could declare less. Built: `kernel-own` cuts them from
   every row, each entry with its reason and a shape the derivation re-checks (§2.2). The same rule cuts
   `pscr_promote_core`'s read of the switch `VS_STAB_VEC`. Recommendation: keep; a ruling that a fault report is
   reach would be one deleted entry per function, and the table and every caps file would then be regenerated.
10. **`rand` reaches a clock, not randomness (found at step 1).** `vs.core/num-rand` derives
    `wasi:clocks/monotonic-clock`: its generator is seeded from `clock_time_get` and never calls `random_get`. The
    table says what the kernel does, so a library that calls `rand` needs the monotonic clock in its caps and no
    `wasi:random/*` name. Recommendation: keep the derived label (the table is a measurement). Whether `rand`
    should draw from `wasi:random/insecure` instead is a kernel change, outside this unit.
11. **The rows that read a name as a value (found at step 1).** `lookup-value`, `lookup-value/L` and
    `vs.core/rt-ptc-call1`–`3`/`rt-ptc-fn` reach `var_or_fnval`, whose by-name arms answer `*command-line-args*` and
    `js/process.env.<NAME>` from the host. The label belongs to the NAME (`kernel-name-labels`,
    `kernel-prefix-name-labels`), since a record that names `*command-line-args*` carries it as a leaf, and those rows
    carry none. MEASURED: 3,983 records name one of the six rows, so labelling the rows, or counting them as dynamic
    reach at release, would mark most of the tree. The hole this leaves until step 6: a name BUILT at run time and
    read through one of these rows (`(resolve (symbol (str "*command-line" "-args*")))`) is seen by no name table.
    Recommendation: step 6's `admit-var!` covers the by-name value read as it covers the resolvers (the six rows are
    `kernel-by-name-rows`, so the step has its list), and step 3 gives a definition that calls one with a non-literal
    name the `:vs/by-name` constraint label.
12. **Where the runtime admit checks live (found writing against U1 §6, 2026-12-11; DECIDED).** U1 §6 puts unit 4's functions
    in `analyzer.vs` under `caps-`. That holds for the compile-side ones and for `caps-admit-form!`, which
    `session.vs` calls and which sits above the analyzer. It cannot hold for `admit-var!` and `admit-store!`: the rows
    that call them (the resolvers, `prog-h-var-swap!`, `var-set`, `prog-h-var-intern`) are `core.vs`'s, and
    `core.vs` calls nothing in `vs.analyzer` (MEASURED on `a3891e614`: no `vs.analyzer/` call in `core.vs`). An
    analyzer function called from core would be an edge against the corpus order. Recommendation: both are `core.vs`
    functions beside the rows they guard. They read `vs.cap/*ceiling*` through the Var table directly, never
    through a resolver, since a resolver would re-enter the check. NOT VERIFIED: how a `core.vs` row reads the root
    of a Var in a front-source namespace. Step 6 measures that first, before it writes either check.
    DECIDED, the coordinator, 2026-12-11 10:45 PM ET (`ts/mailbox` out/u4.md): "agreed — write them there", in
    `core.vs` beside the resolvers, not in the analyzer.
