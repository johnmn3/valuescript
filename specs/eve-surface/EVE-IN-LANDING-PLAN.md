# eve compiled once with VS — implementation plan

Written 2026-11-18, ~6:30 AM ET, for a fresh agent. Repo `johnmn3/valuescript`, branch `claude/optimistic-cray-i901zo`
(merge its latest first; push only there). eve-side changes: `SeniorCareMarket/eve`, branch
`claude/optimistic-cray-i901zo` (it holds S2's `types/vs` change, `aac940b`). Conduct: `CLAUDE.md` here and the
parent's (times in US Eastern; estimates measured or cited, never invented; re-derive a defect at the current commit
before fixing it; a red gate is fixed at its producer, never by weakening the gate). Read, in order, before any
command: this file; `specs/eve-surface/IMPL-PLAN.md` (the spike: §0 the operator's ruling, §4 its results and S7's
report); `docs/procedure.md` §1 and §3; `docs/build.md` (the corpus).

## 0. Why (the spike's deciding measurement)

The spike (IMPL-PLAN §4, S7) found that eve, used as a library, is compiled **per program**, and that this decides the
architecture:

- `scripts/vs-wasm-leg` `macro_source` (line ~2318) sends a program through THE SESSION when any file in its require
  chain holds a `(defmacro`. Ten of eve's source files do, so one `eve.*` require puts eve's whole tree (~2,900 forms by
  the session's `V` rows) in front of every compile.
- Measured on the pair `957a9f002edca167` (wasmtime 45.0.1, 4-core box): eve `flat1` ~24 min end to end (the macro
  image already linked); each S1 matrix probe 17–25 min; `eve_disk_test` / `net_remote_atom_test` WALL on their
  60 s / 180 s compile bounds before and after S0 (reconciled). A plain program compiles in ~45 s.
- `lib_chain` already skips any namespace the artifact carries (`art_has_ns`, line ~464): such a namespace links by
  name and is never recompiled in front of a program — how `vs.core` and the compiler's namespaces work.

**The goal:** eve's vendored namespaces (and the VS libraries they require) compiled ONCE, at a landing, into the
records the pair is linked from — so a program requiring eve takes the plain route and links eve by name. That is the
operator's "compiled with VS" (IMPL-PLAN §0), and S7's named first post-spike unit.

**The scoreboard** (each unit names its delta against these, measured in E0):

1. compile time of a program requiring eve (`flat1`, `probes/mxf.vs`): ~24 min / ~25 min → target: the plain-program
   class (~45 s), with the number reported whatever it is;
2. compile time of a program NOT requiring eve (`probes/ct.vs`, the speed probe): must not regress past the speed
   gate's tolerance (1.034);
3. the S1 / S3 probes that never reached a row (`mxp.vs`, `mxp2.vs`, `at.vs`): 0 rows → rows printed (any verdict);
4. the user surface stays closed: a user program's `(:require [eve.map])` still refused (rc 75).

## 1. What is known going in (re-derive each before relying on it)

- **Defect D1 (blocks everything below; it will hit the mint too).** THE SESSION faults compiling eve's prelude at the
  form after `eve.vec/conj!-owned` — `vendor/eve/src/eve/vec.cljc:672–693`, the `do` holding
  `(eve/host-deftype TransientEveVector [^:volatile-mutable v sio] …)` with `set!` bodies. Under
  `VS_EMBED_NO_SIGNALS=1 VS_EMBED_TRAP_TRACE=1`: `out of bounds memory access` after a deep recursion of two functions;
  without it, wasmtime's `assertion failed: fault.is_none()` (`store.rs:2556`). A compile-error row precedes it:
  `E 5 2931 2 … vs.core/set-disj-arm` on `eve.vec/collect-retire-diff-offsets`. Deterministic: `mxp.vs` twice,
  `at.vs` once (logs were `/home/user/w/s1b/{mxp,at}.log` on the spike's box — gone with it; re-run to see them).
  The records mint compiles through the same session, so it would fault at the same form, once.
- **Defect D2.** eve `flat1` / the flat matrix: `deref: not an atom or volatile` inside a flat handle's
  count / seq / assoc / dissoc. Cause unknown. Hypothesis (UNVERIFIED): `defmaphandle` (`flat/chunk.cljc:2390`) marks
  `_h` / `_d` mutable by `(with-meta f {:unsynchronized-mutable true})` inside a syntax-quote; VS keeps a mutable field
  in a cell its methods deref, and the mark may not survive the macro. D1's type also has a mutable field: one cause is
  possible. Not this plan's unit — fix it only if E1's root cause is shown to be the same.
- **Defect D3.** `vs.core/host-instance` is declared (core.vs line 201) and never defined; `vs-instance?` calls it.
  It stops the flat matrix at `conj`. Not this plan's unit.
- **Session trap frames** are indices into the record modules the session loaded; `byform.names` does not cover them.
  Locate a session fault by the last `V` row, or improve the trace (an instrument fix is in scope if E1 needs it).
- **The corpus** is the 13 `.vs` files, named in `toolchain/records.py` `CORPUS_ORDER` (line ~896),
  `toolchain/byform-land` `CORPUS` (line 58), `docs/build.md`; `linkstream` refuses records from a source outside
  `CORPUS_ORDER`. The landing's core is derived by `core-modules` against `toolchain/core-set.tsv` (1,830 `keep` rows):
  a builder member not kept goes to the lib module, which programs still link (`valuescript-core+rx+lib.wasm`).
- **eve needs more than eve.** `vendor/eve/adapters/types/vs/src/eve/types.vs` requires `vs.interop` — a library
  compiled per program today, not corpus. Every `vs.*` library eve's chain composes has to come along, or the chain
  still walks sources. E0 measures that closure.
- **eve's files are `.cljc`** (read with `:clj` features — `read_dialect` / `file_dialect` in `vs-wasm-leg`; the
  `.vs` adapters as `.vs`). The corpus today is all `.vs`; the mint's handling of a `.cljc` source is unmeasured.
- **S0's gate has a hole that this plan opens.** `missing_ns` (`vs-wasm-leg`) treats a namespace the artifact carries
  as served (`art_has_ns`) without asking `eve_internal_requirer`. Once eve is in the artifact, a user's
  `(:require [eve.map])` would resolve. E5 closes it.

## 2. Units (in order; each with its done bar and expected delta)

### E0 — Baseline, measured (no code change)

- On the current pair: `vs run` of `probes/ct.vs` (compile + run wall), the speed probe (byform-land's SPEED-GATE
  figure), and `flat1` under `VS_SESSION_PRELUDE=whole VS_CLI_HOST=embed` with the macro image already linked — record
  the compile part separately from the run part (the session's last `V` row's time vs the program's first output).
- The closure: every source file `lib_chain` composes for a probe that requires `eve.flat.chunk`, `eve.map`, `eve.vec`,
  `eve.atom` (`scripts/vs-wasm-leg --print-argv` shows the composition; or call `lib_chain` from a harness). Count forms
  and files, split eve / `vs.*` library / other.
- **Done bar:** a table in §4 below. Delta: none (it is the baseline).

### E1 — D1 fixed at its producer

- Re-derive on the current pair: run `probes/mxp.vs` under `VS_EMBED_NO_SIGNALS=1 VS_EMBED_TRAP_TRACE=1
  VS_SESSION_PRELUDE=whole VS_CLI_HOST=embed`; confirm the fault at the `TransientEveVector` form.
- Reduce it: a probe in `specs/eve-surface/probes/` that reproduces the fault without eve's whole tree — start from a
  plain `deftype` with a `^:volatile-mutable` field and `set!` in a method, then through `eve/host-deftype`
  (eve.types's expansion), then the `do` wrapping with the following `defn`. The session compiles a probe that defines
  macros in minutes, not tens of minutes. Name the two recursing functions (if the trace cannot, fix the trace: have
  the session report the names of the record modules it loaded).
- Fix where the reduction points (VS's deftype / mutable-field lowering, the session, or the macro expansion) — not in
  eve unless eve is wrong by Clojure's semantics. Check whether D2 shares the cause; fix it in the same unit only if it
  does.
- **Done bar:** the reduced probe passes; `mxp.vs` and `at.vs` compile past `eve.vec` and print rows (any verdict);
  the change's own tests; a landing if the fix is in the corpus (procedure §3; one build, change list first).
- Delta: scoreboard 3 — 0 rows → rows.

### E2 — Choose the carrier (measure, then decide; write the decision here)

- (A) **eve in the corpus**: eve's vendored namespaces and their `vs.*` library closure join `CORPUS_ORDER` and
  byform-land's `CORPUS`; their records live in `records/`; the builder carries them; `core-modules` leaves what the
  core set does not keep in the lib module. All machinery exists; the builder grows by eve's code.
- (B) **a separate eve module**: eve's records linked into a library module beside the core (as `rx` / `lib` are),
  versioned with the eve pin. Keeps the builder smaller; needs `art_has_ns` (or its equivalent) to see the module's
  namespaces and the link to take a third input.
- Recommended start: (A) — it is the existing path end to end. Switch to (B) only on a measured reason (E4's builder
  size or the speed gate).
- **Done bar:** the choice and its reason recorded in §4.

### E3 — eve's namespaces minted into records

- Extend the corpus lists (`records.py` `CORPUS_ORDER`, `byform-land` `CORPUS`, `docs/build.md`, and every other
  reader of the corpus list — `grep -rn "jit_wasm.vs" toolchain scripts docs` finds them) with E0's closure, in
  dependency order after `vs.core`.
- Make the mint read a `.cljc` source with the dialect `vs-wasm-leg` gives it (`:clj` features; `VS_HOST_ROOTS`'s rule
  for eve's adapter roots) — measure first whether `mint-records <work> <root> --serial <path>=<logical>` already does.
- Mint each added file (`toolchain/mint-records … --serial`; the lane's file mint is DECOMMISSIONED — this is a
  landing's mint: set `VS_DECOMMISSIONED_FLOW=1` and name the reason in the commit, procedure §1 step 5) into the
  records tree; `records.py check vs/records` must read `stale 0 · doubled 0`.
- eve's macros: the namespaces that define them must be in the macro posture the session's compile uses, so a program
  calling an eve macro still compiles (measure with a probe that calls one).
- **Done bar:** records for every added file, `check` clean, `linkstream` accepts them.

### E4 — The landing, and the scoreboard

- Change list first (rule 22). Then procedure §3: `linkstream` → `KERNEL_KEYSTREAM=1 byform-link` → `byform-land
  <commit>` → copy the nine files → `check-unresolved-callees`. Install the nine into a scratch worktree and run the
  tests there before the copy (the spike's way: `git worktree add`, copy, `bin/vs run`).
- Measure: builder size (before / after), core size, SPEED-GATE; compile + run of `ct.vs`; compile time of `flat1`,
  `mxf.vs`, `mxp.vs`, `at.vs` (each should now take the plain route: confirm by the absence of the session's `V` rows
  and of the macro-image link). Re-run the S1 / S2 / S3 probes and record their rows.
- If a price row (`link`, `land`) is passed by 2× because the corpus grew, that is a diagnosis (procedure, THE
  TWO-TIMES STOP): name what grew and add a receipted row; never raise a bound without a receipt.
- **Done bar:** landed; scoreboard 1 and 2 measured and recorded; 3 re-measured.

### E5 — S0's gate kept closed

- `missing_ns` and `lib_chain`: an `eve.*` namespace the artifact carries is served only for an internal requirer
  (`eve_internal_requirer`), the same rule as `lib_path`'s.
- **Done bar:** `vs run` of a user file outside the tree with `(:require [eve.map])` → rc 75 with the `Could not
  locate` row; the same from `specs/` compiles. Delta: scoreboard 4 holds.

### E6 — The eve version bump, written down

- (2026-11-19: `scripts/check-vendor-eve` is retired; the bump is `deps.edn` `:cohost/vendor` + `python3 scripts/vendor.py sync`, docs/build.md.) `scripts/check-vendor-eve --from <eve checkout>` re-vendors at a new pin; with eve in the records, a bump must also
  re-mint eve's files and land. Write that as a short section of `docs/procedure.md` (or `docs/build.md`) and test it
  once by re-vendoring S2's eve commit (`aac940b`) — which is also S2's measurement (`mxp2.vs` against the new pair).
- **Done bar:** the doc section; S2's probe rows recorded.

## 3. Out of scope (named so they are not picked up by drift)

D2 and D3 unless E1 shows a shared cause; S4 (`slab/vs`) and S5 (`coll/vs`) — sized in IMPL-PLAN §4; the
compile-down's retirement (S6's inventory); `println`'s quoting and `.charCodeAt` (IMPL-PLAN §1.5). Never deploy.

## 4. Results (fill in, newest last)

Box: a fresh 4-core container, 15 GB; wasmtime 45.0.1 (`83166ba31`), wabt 1.0.39, the C embedder built from
`term/hosts/c/build`; the tree at `98c02aab2` (pair: builder `957a9f002edca167`, core `951067b49d4370bb`); eve 0.9.3.2
vendored (`VENDOR-EVE: OK · 141 files`); S2's eve at `SeniorCareMarket/eve` `aac940b`. Times US Eastern, 2026-11-18.

- **E0 — THE CLOSURE** (10:42 AM; `scripts/vs-wasm-leg --print-argv compile specs/eve-surface/probes/closure.vs`, a
  file requiring `eve.flat.chunk`, `eve.map`, `eve.vec`, `eve.atom`; 76 s of bash to compose): the composed prelude is
  128 pieces, 1,721,725 B — counted from its `pre.map` (top-level forms by a reader-shaped count; the session's `V`
  rows count definitions, ~2,930 for the same prelude):

  | part                                                                                              | files | top-level forms | bytes     | defmacro forms                                                                                            |
  | ------------------------------------------------------------------------------------------------- | ----- | --------------- | --------- | --------------------------------------------------------------------------------------------------------- |
  | eve (`vendor/eve/src`, the `:vs` row's adapters)                                                  | 66    | 2,475           | 1,344,981 | 12, in 5 files (`eve.host` 4, `eve.deftype-proto.macros` 3, `eve.deftype` 3, `eve.core` 1, `eve.guard` 1) |
  | `vs.*` libraries (`vs.interop`, `vs.thread`, `vs.net.bytes`, `vs.mmap`)                           | 4     | 207             | 102,223   | 0                                                                                                         |
  | THE JAVA PRELUDE's class files (`src/java/**`, `src/clojure/lang/**`), composed by eve's spelling | 58    | 856             | 274,394   | 0                                                                                                         |

  So "eve's closure" is 128 files, not 70: the 58 class files ride along because eve's code spells their classes —
  the corpus would have to carry them too (or the analyzer serve those classes from the artifact).
- **E0 — `ct.vs`** (10:37–10:40 AM, alone): `CT 7 3 (0 1 2) [:got :k] true` (= JVM); `vs run` wall 68.5 s cold (the
  first run on the box fills the caches), then **11.3 s and 10.5 s** warm (compile + run).
- **E0 — eve `flat1`, compile and run split** (12:38:29–1:01:31 PM, alone; `VS_SESSION_PRELUDE=whole VS_CLI_HOST=embed
  bin/vs run specs/macro/probes/flat1.vs`, stdout time-stamped, the session dir kept). Measured on the macro image of
  `3897dba24`'s records (the cache keys the image by `HEAD:records`; the E1 commit had moved it, and a self-test linked
  the new one at 12:27 PM) — so this is the per-program eve compile at this tree, E1's fixes in, not a pre-E1 run (a
  pre-E1 run stops at D2's `deref`; the spike's figure for it is ~24 min). THE SESSION's `load` answered at 12:50:07
  (11 min 38 s), `emit` + `dump` at 1:00:41 (10 min 34 s), the program's first line at 1:01:11: **compile 22 min 42 s**
  (session + link); **run 20.6 s** (`fc/pack` 13.0 s, `get x407 flat` 1.33 s, `get x407 persistent` 2.2 ms); rc 0,
  `equal? true`. Against `ct.vs`'s 10.5–11.3 s compile + run, an eve program's compile is ~125× a plain one's.
- **E0 — the macro image** (the session's `:redef` image, linked once per builder): linked with my probes beside it
  it hit THE TWO-TIMES STOP (`STOP link: ran 694s, past 2x its ledger price (347 s)`, 10:53 AM; killed after `byform
  VALID`) — the diagnosis: the macro image is priced by the `link` row (347 s) while its own cost is ~2× that
  (`vs-wasm-leg` cites 618 s); linked alone it took 7 min 14 s end to end (10:53:47–11:01:01 AM, composition included),
  and two more alone (records at E1) 623 s (template 274 s) and 321 s (template 47 s). **Gap, named:** the macro image
  has no price row of its own; a loaded box stops it.
- **E1 — D1 RE-DERIVED** (10:53–11:16 AM; `mxp.vs`, `VS_EMBED_NO_SIGNALS=1 VS_EMBED_TRAP_TRACE=1
  VS_SESSION_PRELUDE=whole VS_CLI_HOST=embed`): `E 5 2931 2 4835 10817 150663 vs.core/set-disj-arm`, then `wasm trap:
  out of bounds memory access`, frames 915 ← (2772 ↔ 2773)×n, `M 10897 681`. Located (the session's form index is by
  definition: `V 5 2933` is `conj!-owned`, the fault the next form; `E 5 2931` is `collect-retire-diff-offsets`, which
  the lazy loader compiles at its `declare`): 2772 / 2773 are `program_runtime.vs` `cb_wrap_child` / `cb_derefwrap`
  (the closure-boxing pass; found by disassembly — the IR tags `NLOC` `NCAL` `list` and the call `deref` it builds), 915
  the keystream load shim. The trace instrument now prints wasmtime's module / function names (`vs-embed.c`); the
  image's frames still read `f<n>` (its name section) and the session's record modules carry no name section — the
  `.names` file names the image's.
- **E1 — the two producers, reduced and fixed** (`3897dba24`):
  1. **A macro's expansion lost its metadata.** `analyzer.vs` `mx-call-loaded` read the macro's value back through
     `(pr-str r)`, which prints no metadata: a field's `^:volatile-mutable` passed through `~fields` (eve's
     `host-deftype`) or attached by `with-meta` (eve's `defmaphandle`, D2's hypothesis) arrived unmarked, the field
     immutable, its `set!` lost or sent down the closure-boxing pass. Fix: print under `*print-meta*` (core's own
     printer, `prog-h-cpr`). Reductions (JVM Clojure 1.12.0 from its Maven jars, the reference):
     `specs/macro/sem/meta1.vs` 4 of 5 rows wrong → OK (5 / 5); `r2a` / `r2c` (a field through `~fields`, through
     `with-meta`) `[1 2] 2` → `[1 2 3] 3` (= JVM); `specs/eve-surface/probes/d1b.vs` (TransientEveVector's method set)
     `RUN-TRIP … deref: not an atom or volatile` → `D1B [:a :b] 2 9 :a` (= JVM). The sem suite (14 + meta1) otherwise
     unchanged: the same 5 pre-existing DIFFs (`alt1 arity1 priv1 state1 var2`), their outputs byte-identical.
  2. **`vs.core/vs-disj` called an arm nothing defines.** THE SESSION lowers a variadic call to its tail's `vs-` member
     (`disj` with 11 keys in eve's `parse-field`); `vs-disj`, `vs-dissoc`, `vs-assoc` (past one pair) and `vs-pop`
     were VSv1 bodies over arms this tree declares and never defines (`set-disj-arm`, `disj-fallback`, `am-assoc-arm`,
     `assoc-slab-arm`, `assoc-fallback`, `hm-dissoc-arm`, `dissoc-fallback`, `vector-pop-arm`, `list-pop-arm`); the
     shipped `:direct` compile of the same call answers through `prog--disj--&`. Fix: each folds the live per-key op.
     Reduction `r5c` (a macro's `(disj s :a … :k)`): `E … vs.core/set-disj-arm` → `R5C 1 1 1 1` (= JVM; measured on
     the landed pair).
     Records by `session-start.py harvest` (analyzer.vs 178 s, core.vs 24 s): 5 definitions changed, the rest `cutoff=`
     lines; `records.py check` stale 0 · doubled 0. Measured on macro images linked from those records (`/home/user/w/img1`
     with fix 1, `img2` with both): `specs/eve-surface/probes/d1.vs` `E … set-disj-arm` → `D1 [1 2 3 4] 4 9 1` (= JVM).
     **D1 is gone in the full eve compile**: `mxp.vs`'s session passes the TransientEveVector form (3,079 `V` rows, was
     2,933 then the fault). **D2 shares the cause** — eve `flat1` on img1 runs to its end (rc 0): `flat? true count 407`,
     `get`, both seq walks, `get x407`, `equal? true` (it stopped at `deref: not an atom or volatile` in `count`). Gap in
     its output, named: `get` of a flat value prints the `FlatColVec` instance's map, not the vector.
     **Gap, named — the reduction does not reproduce the fault itself:** `d1.vs` / `d1b.vs` reproduce the lost mark
     (wrong values, D2's message), not the out-of-bounds; the fault needs eve's own body, and its cause is evidenced by the
     trace and by the full compile passing the form once the mark survives.
- **E1 — the next boundary (not fixed; D5, pre-existing on the shipped image):** with both fixes, `mxp.vs` / `at.vs`
  still print **0 rows**: THE SESSION's `E` rows at eve's type macros (`E 5 2931 … deref: not an atom or volatile`, then
  `Unable to resolve symbol: EveVector` / `EveHashMap-type-key` / `EveList` / `EveArray` / `EveHashSet`, 5 and 17 rows).
  Reduced: a `defonce` var read by a macro at expansion time holds a fn, not its value — `(defonce r (atom {}))` + a
  macro that `swap!`s it → `E … #object[fn]`; `(fn? r)` true at macro time (JVM: an Atom); the same expansion written as
  `(def r (vs.core/prog-h-defonce (var r) (fn [] (atom {}))))` works, as does any `def`. Committed as
  `specs/eve-surface/probes/d5.vs`: `E 1 5 2 17 1457 3748 #object[fn]` on the landed pair (JVM `D5 {:k 1} {:k 1}`); the
  same on the pre-E1 image (a scratch reduction: `E 1 3 2 9 1457 2310 #object[fn]`). eve's type macros keep their registries in `defonce` atom vars
  (`eve.deftype-proto.macros.registry`, `eve.deftype.registry`). Also seen: the img1 `mxp` session sat in its `emit`
  request for 28+ min at 100% CPU after its `E` rows (stopped).
- **S2 on img2** (`mxp2.vs`, `VS_EVE_ROOT` at eve `aac940b`, 12:06–12:25 PM): no `E` row; THE SESSION traps
  `unreachable` after `eve.coll`'s last form (2,830 `V` rows), as the spike saw — a call recursion through session
  records (`clo-invoke1-3`, `apply-value-1..3`, `DIRECT/redef-1..4`) ending in a session record's `unreachable`.
  Unchanged by E1; 0 rows.
- **E1 — LANDED** (`a42266c12`, from `3897dba24`, 1:02–1:13 PM, alone): linkstream 3 s · `KERNEL_KEYSTREAM=1
  byform-link` 298 s: VALID 13,980,657 B sha `0bf7afd15f8981c7`, ARM-CHECK CLEAN · `byform-land` 341 s: core
  `9df08abee973a363`, walk `E 6704 261464 0 0`, SYMTAB-VERIFY OK ×2, **SPEED-GATE new 9.03 s · previous
  (`957a9f002edca167`) 8.85 s · ratio 1.02 (tolerance 1.034) → PASS**; `.unresolved-callees` lost its three STALE
  lines (`hm-dissoc-arm`, `list-pop-arm`, `set-disj-arm`), check CLEAN. Its tests, in a scratch worktree first: `d1`,
  `d1b`, `r5c`, `ct.vs` = JVM; sem 10 OK (meta1 in), the 5 pre-existing DIFFs byte-identical; `vs test
  apply_core_variadic core_template_calls fin_u6_semantics pkt_a5_meta struct_value` 4 pass · 2 FAIL, each the same
  assertion on the shipped pair (pre-existing). Gap, named: `scripts/check-artifact-freshness` exits 2 at HEAD (`no
  vs/src/vs/kernel/wasm/vs1.manifest.json` — the frozen pair it reads was removed, 2026-10-31); not run.
- **E3 — measured first: does the corpus mint take an eve file?** (`VS_DECOMMISSIONED_FLOW=1 toolchain/mint-records
  <work> <scratch root> --serial vendor/eve/src/eve/deftype_proto/data.cljc=…`, the shipped builder, into a scratch root
  — never the tree; the override is this measurement's, nothing was written to `records/`): the session reads the
  `.cljc` (141 forms compiled, 20 s), then `E 1 92 2 … Unable to resolve symbol: _` at `(extend-default IEveSio
  (-eve-sio [_] nil))` — `extend-default` is an `eve.host` macro, and the corpus mint is `builder session <stem>`: no
  macros posture, nothing of `eve.host` loaded. **The mint cannot compile eve as it stands.** What a records mint of eve
  needs, named (none built here): (a) eve's macros at mint time — either THE SESSION's macros posture over the closure in
  order (as a program's compile does today), whose minter is then the dev image, not the tree's builder of record (the
  provenance rule reads such records unverified), or eve's macro namespaces landed first and their users minted against
  that builder (a two-stage landing); (b) the 58 class files E0 found, which eve's code needs and the corpus does not
  carry; (c) a program that calls an eve macro must still reach it: with eve linked by name `macro_source` stops
  sending such a program to THE SESSION (it reads `lib_chain`, which skips what the artifact carries), and a plain
  compile cannot expand a user macro (`macroexpand: the macro … is not loaded`). And E1's done bar is not met (D5,
  above): the per-program session itself does not get through eve's type macros yet, so a mint by the same session would
  stop at the same `E` rows.
- **E2 — the carrier: (A), provisionally; not exercised.** No measurement here separates (A) from (B): E3's blockers
  (a)–(c) and D5 stand in front of both, and neither carrier was built. (A) stays the recommended start for the plan's
  reason (the machinery exists end to end); (B)'s one advantage the measurements touch is (a): a separate eve module
  could be minted and linked by its own minter (the dev image in the macros posture) without entering the builder's
  provenance. Decide at E3, after D5, on a measured mint.
- **E4 — not reached.** No eve landing; scoreboard 1 (an eve program's compile time) is E0's measurement above,
  unchanged. Scoreboard 3: 0 rows on `mxp.vs`, `at.vs`, `mxp2.vs` (D5; S2's trap); eve `flat1` (not a scoreboard probe)
  now runs to its end.
- **E5 — S0's gate held on the artifact's path** (`scripts/vs-wasm-leg` `missing_ns`): an `eve.*` namespace the
  artifact carries is served only for an internal requirer (`eve_internal_requirer`), as `lib_path` already rules.
  Measured without an eve artifact by seeding `art_has_ns`'s own carried-namespace cache with `eve.map` (a TMPDIR of
  the test's own): the committed launcher compiled a user file's `(:require [eve.map])` (rc 0) — the hole the plan
  named; the changed launcher refuses it, rc 75, `X 2 0 0 Could not locate eve/map.vs, eve/map.clj, eve/map.cljc or
  eve/map.cljs on the library roots: no source for namespace eve.map (required by user.vs)`. Held by a new self-test
  item (16). The launcher's self-test on the landed pair, like for like (1:41–1:55 PM and 1:55–2:09 PM): the committed launcher `FAIL (1)`
  — `user macro breadcrumb` (pre-existing); the E5 launcher `FAIL (1)`, the same item, item 16 ok. An earlier run of the
  E5 launcher on the old pair, beside three sessions, also failed `java prelude` (no `pre.vs` composed); that item
  passes in both like-for-like runs — unexplained, not attributed. Scoreboard 4: rc 75, held.
- **E6 — the bump, written** (`docs/build.md`, "The vendored eve, and its version bump"): re-vendor, verify, the probes;
  once eve is in the records a bump is a landing. Tested once in a scratch worktree: `check-vendor-eve --from` S2's eve
  → `VENDOR-EVE: OK · eve ? @ aac940bf1b75 · 141 files`, one source file changed (`types/vs/src/eve/types.vs`, +38 −15)
  and PIN; gap, named: an untagged commit pins `version ?`. S2's rows: none (above).
- **THE SCOREBOARD at hand-off** (pair `0bf7afd15f8981c7`):

  | item                                        | baseline (E0)                                        | now                                                                | target                  | status                                                                        |
  | ------------------------------------------- | ---------------------------------------------------- | ------------------------------------------------------------------ | ----------------------- | ----------------------------------------------------------------------------- |
  | 1. compile of an eve program (`flat1`)      | ~24 min (spike); 22 min 42 s measured at `3897dba24` | unchanged — eve still compiles per program                         | the plain class (~45 s) | **GAP**: E3 blocked (the mint cannot expand eve's macros; D5), E4 not reached |
  | 2. a plain program (`ct.vs`; SPEED-GATE)    | 10.5–11.3 s; speed probe 8.85 s                      | speed probe 9.03 s, ratio 1.02 → PASS                              | ≤ 1.034                 | held                                                                          |
  | 3. rows from `mxp.vs` / `at.vs` / `mxp2.vs` | 0 / 0 / 0 (D1 fault; S2's trap)                      | 0 / 0 / 0 — D1 gone, stopped by D5's `E` rows; S2's trap unchanged | rows printed            | **GAP** (flat1, not a scoreboard probe, now runs to its end)                  |
  | 4. a user `(:require [eve.map])`            | rc 75                                                | rc 75, and held on the artifact's path (E5, self-test item 16)     | rc 75                   | held                                                                          |

  **Next, in order:** D5 (a `defonce` var at macro time holds a fn — reduced in `specs/eve-surface/probes/d5.vs`: `E 1 5 2 … #object[fn]` on the landed pair), then
  `mxp` / `at` re-run for rows; then E3's mint posture (a)–(c) as its own design with a measured mint of `eve.host` +
  `eve.deftype-proto.data`; S2's `unreachable` after `eve.coll` is independent of both.

### Session 2 (2026-11-18, from 2:21 PM ET; pair `0bf7afd15f8981c7`; wasmtime 45.0.1, wabt 1.0.39; JVM Clojure 1.12.0)

- **The instrument: a resident session.** A scratch harness (`start.sh` / `send.sh`: `vs-embed --exec-load abi … session
  lazy macros`, requests appended to a file) keeps THE SESSION alive across experiments and shows every row (`V`, `K`,
  `Y`, `L`, `R`, `T`); a 3-line macro probe answers in seconds. The session's trap frames are named offline: the image's
  from a `wasmtime compile` of it under the embedder's flags (its `.text` size equal to the running process's, so its
  symbol table maps a stack scan of the stuck thread — `gdb`), a loaded record's by finding the one `m<k>.wasm` whose
  function `<index>` covers `<module offset>` (the two numbers a `T` row carries).
- **E0 corrected:** the closure spells `(defmacro` 19 times in 7 files by the launcher's own test (`macro_source`'s
  regex), not "12 in 5": `eve.flat.chunk` defines `defseqhandle` / `defmaphandle` inside `#?@(:clj […])`, which a
  line-start count misses.
- **D5 — CAUSE** (`d5.vs` in the resident session, a42266c12): the rows of `(defonce r (atom {}))` show no `L` row —
  its records never run — while the hand-written `(def s (vs.core/prog-h-defonce (var s) (fn [] (atom {}))))` beside it
  loads (`L … :ran`). `vs.analyzer/ses-load-now?` (THE MACROS POSTURE's rule for what a compile loads before the next
  form: a defmacro, a VALUE def) read the rule off the head `def` alone. A macro reading the unloaded var met the
  image's by-name fn stub: `(fn? r)` true, `(r)` trips naming `r`. **Fixed** (`79ae73647`): a defonce loads as the
  value def it is. `specs/macro/sem/once1.vs` pins it (JVM `{:a 42}` · `42 true` · `{:a 42}`).
  Not changed, named: a top-level CALL (`(swap! reg conj :a)`, `defmethod`) is still not run by a compile — the macro
  lane's question A (`specs/macro/IMPL-PLAN.md` U1, settled as "load every form", unbuilt); `state1` stays DIFF.
- **D6 — the boundary behind D5, and its cause** (2:27–2:44 PM ET, eve's whole prelude in the resident session with
  `defonce` spelled `def` — D5's fix emulated in the source, the image untouched): 2,970 `V` rows, **0 `E` rows**, then
  at `(eve/deftype EveVector …)` (`eve.vec`) `wasm trap: unreachable` — frames `m4762.invoke.d2` ← `clo-invoke2` ←
  `rt-call2` ← `vs.core/prog--reduce--3` ← a loaded 1-arg fn. `m4762` is a record of arity 4 (`L … 4:held`) whose
  `invoke.d2` is 3 bytes: `unreachable`. **Cause:** a fn loaded into the running compiler is reached through its row's
  entries `invoke.d0–d3` (vs.wasm.encode `invoke-bodies!`); Lane E's capture entries exist only at a lifted arity
  (captures + params) ≤ 3 and Lane F's packed `invoke.d1` only for a plain 4–8-param fn, so a CLOSURE whose captures +
  params pass 3 — two captures and two params: a `reduce` fn — had no entry at all. Reduced to two lines in a `session
  exec lazy`: `(defn c4 [a b] (reduce (fn [acc x] (+ acc x a b)) 0 [1 2 3]))` `(c4 10 100)` → `L … 4:held`, `ran-trapped
  wasm trap: unreachable` (one capture: answers). **Fixed** (`79ae73647`; `encode.vs`, `runtime_abi.vs`'s byte twins,
  `backend.vs`'s forms): `invoke.d<k>` serves a CLO block of `arity − k` captures at every arity the row has (≤ 8);
  `invoke.d1` at 4–8 serves the closure of `arity − 1` captures, then the packed call. The entry bytes were assembled for
  arities 0–8 and pass `wasm-validate` before the harvest. On the macro image of `79ae73647`'s records (linked 2:58–3:07
  PM ET, 594 s with the run): `d6.vs` → `D6 336 [[1 10 100] [2 10 100]] 1222 (:a :b) 15` (= JVM).
  `specs/macro/sem/clo1.vs` pins `d0`–`d3` (0, 1, 2 and 3 params over 3–5 captures).
  Named limit: a closure WITH captures called with four or more arguments stays `unreachable`.
  Fast-loop finding, named: the edit could not be verified on the fast loop — `invoke-bodies!` has four params, and an
  image fn past arity 3 has no Var route (`docs/dynamic-link-abi.md` §3), so its redefinition loaded and the image kept
  calling the old body; the three-param `invoke-packed-body!` took effect at once (`invoke.d1` 53 → 84 B).
- **A second cost found, not fixed (named):** loading one value def frames and loads everything it reaches. In that
  run the session spent ~4 min on ONE form, `eve.flat.sister/converter-registered` (a `defonce` of a `delay` whose
  thunk names three converters): the stuck thread sat in `boot.vs` `ses_inc`'s name matching (each leaf of each included
  record compared against every record's name, byte by byte through the keystream load shim). It ended on its own.

- **Session 2, where it stopped (3:45 PM ET; the session ran out of room — every line below is measured unless marked).**
  - **D5 and D6 confirmed** on the macro image of `79ae73647`'s records: `d5.vs` → `D5 {:k 1} {:k 1}` (= JVM); `d6.vs` =
    JVM; sem suite 12 OK (`once1`, `clo1`, `meta1` in), the same 5 pre-existing DIFFs byte-identical. **Not landed:**
    the records are committed, the pair is still `0bf7afd15f8981c7` — the landing (link + land) is the next step.
  - **S2's trap was D6:** `mxp2.vs` (eve `aac940b`) passes the form it trapped on and reaches the same next boundary.
  - **D7 — the next boundary, NOT fixed, cause UNKNOWN.** Eve's whole prelude, all three sessions (0.9.3.2 twice, S2 once):
    `E 5 2931 2 … clo-ea2eed7aba2937d1` at `(eve/deftype EveVector …)`, then `Unable to resolve symbol: EveVector` (5 and
    17 `E` rows): a closure is called by its content cid — its lifted def was not published when the closure was made
    (backend.vs `d-emit-mkclo`: "a cid no load published reads h.V's miss"). The delta's install list holds it at arity
    1. Ruled out by probes on the new image: nine closure shapes in `session exec lazy` (self-named, multi-arity,
       variadic, 5 captures, nested), and an inlined fn that returns a map of closures under the macros posture (`d8`: =
       JVM). Next: read the kept session's `p.rec` for the record that names that cid, and its flavor.
       **Scoreboard 3 is still 0 rows** for `mxp` / `at` / `mxp2`.
  - **The carrier, written and UNVERIFIED — off by default (`VS_EVE_STREAM=1` turns it on).** The measured reason
    against (A): the corpus's thirteen files hold 0 `defmacro` and no top-level form but `ns` / `def` / `defn` /
    `declare` / `defonce`; eve's closure holds 76 `defprotocol`, 42 `extend-*`, 21 type forms, ~40 statements, and
    `records.py write` gives a statement no directory. So (B): THE SERVED STREAM — eve's closure compiled once through
    THE SESSION, its dump linked as run 0 of a program that composes none of eve's sources (`scripts/vs-wasm-leg`,
    `toolchain/served-stream`, `src/vs/eve_stream.vs`, `docs/build.md`). Measured: a plain compile of `mxp.vs` alone,
    eve left to the link, 5.6 s (rc 0, 9 forms). NOT measured: the mint (it stops at D7's `E` rows), the served link,
    any served run — so scoreboard 1 is unchanged, and `docs/build.md`'s paragraph describes the design, not a result.

### Session 3 (2026-11-18, from 4:30 PM ET; pair `1b6e4c3b2c51b03b` → the landing below; wasmtime 45.0.1, wabt 1.0.39; JVM Clojure 1.12.0)

- **Landed before this session's work:** `bc901d2a6` — D5 and D6 (builder `1b6e4c3b2c51b03b`, core `dce68f2849cf45ee`;
  SPEED-GATE 9.10 s against 9.43 s, ratio 0.97).
- **D8 — FIXED** (`0a314ed11`, program-runtime `fobj_call`): a multi-arity fn value called with four to eight args
  reaches `fobj_call` as ONE call pack and picked its arm by that one argument. `specs/eve-surface/probes/d8.vs` = JVM.
  On the probe image of D8's records (img3, `f2a9be0f462b8169`): `d7.vs` — a user `eve/deftype` — `D7 true`, rc 0.
- **D7 — CAUSE and FIX** (`922f53f62`, then `f272cb0f8`: program-runtime `rt-clo-mk0`). The `clo-<16 hex>` an `E` row printed is a
  thrown cid TEXT (program-runtime `xwhy` prints a non-exception payload as itself). Bisected in a resident session
  over eve's whole prelude to `eve.deftype-proto.macros/sister-eligible?`, then reduced in an EMPTY session to one
  line at macro time: `((fn s [x] (if (sequential? x) (mapv s x) x)) '(a (b c)))` threw `clo-3f67f7cce9659706`; a
  direct self-call, `s` returned as a value, `s` passed from outside, `(fn [y] (s y))` all answered; a compiled program
  (`vs run`) answered = JVM. The emitted body (`m24.wasm`) passes `u.d1("clo-…", "vs--closure")`: $clolift's
  self-reference VALUE `(vs--closure "<cid>" cap…)`, whose cid constant a linked program's link rewrites to the lifted
  def's row and THE SESSION leaves as text — a closure block no invoke chain reaches. `922f53f62` minted over the
  published value's cid (+20); the landing's core walk refused that (`FATAL … coarse fallback: E 1482 32040 33673601 0`
  — THE MINT RULE, boot.vs §5.9, takes a mint's cid only as a constant, a relocated leaf, a forwarded param or
  `clo-cid`'s result). `f272cb0f8`: `rt-clo-mk0` answers the published `clo0(row)` itself — the closure a capture-free
  self-reference is — and mints nothing. **Named limit:** a self-reference WITH captures used as a value
  (`rt-clo-mk1..4`) still fails in THE SESSION; a compiled program is unaffected. `specs/eve-surface/probes/d7b.vs` (JVM `D7b [[a b c] [1 [2 3]] a [a b c]]`).
- **D9 — CAUSE and FIX** (`d8e0297ba`, analyzer `core-dyn-ns-form`, `ses-load-now?`). Found in the same bisect:
  `eve.deftype.registry/qualified-type-key` answered `"eve.deftype.registry/EveVector"` (JVM: `"eve.vec/EveVector"`),
  and `eve.types/existing-def` — `(resolve sym)` — missed eve.vec's `(def EveVector-type-id 0x12)`, so the expansion
  emitted a second def of `EveVector-type-id`, derived from the wrong key, while eve.vec writes `0x12` into every
  header. Two causes: a `*ns*` read lowered to the reading form's OWN namespace (a compiled program: `(ns zz.a) (defn
  cur [] (str *ns*)) (ns zz.c) (println (zz.a/cur))` printed `zz.a`, JVM `zz.c`); and THE MACROS POSTURE never ran a
  top-level `ns` / `in-ns`, so a macro in `(ns zz.d)` read the load namespace `"user"`. Now `*ns*` is the binding in
  force, else the load namespace, and a compile loads its `ns` / `in-ns` marks. `specs/eve-surface/probes/d9.vs`.
- **The probe image of D7 + D8 + D9** (img4, linked 5:51–5:55 PM ET, 298 s, VALID `aefb473f0a82b7cc`, UNRESOLVED-CALLEES
  and ARM-CHECK CLEAN): `d7b.vs` = JVM (17 s) · `d9.vs` values = JVM (`D9 ["d9.c" "d9.c" 7] …` — the quotes are D12,
  below) · `d8.vs` = JVM · `d7.vs` `D7 true` (rc 0, 1,999 s, four probes on four cores). **mxp, mxp2, at: 0 `E` rows
  through every form** — 3,097 / 3,105 / 3,598 `V` rows, each to its program's own last def (`mxp.main/run`,
  `mxp2.main/run`, `at.main/n`); on img3 each stopped at root 2,931–2,971 (`(eve/deftype EveVector …)`). The container
  restarted (6:33 PM ET; cause: don't know) before their dump, link and run: NO rows were printed on img4.
- **Found, not fixed here (named, with the reason):**
  - **D11** — metadata on a symbol NESTED in a quoted collection is dropped: `(meta (first '[^:int32 a]))` nil (JVM
    `{:int32 true}`), `(map meta '(^:x c))` `(nil)`; a quoted top-level symbol keeps it. Cause: analyzer
    `quote-meta-wrap` wraps the quote's top only. Not on eve's path (eve's macros receive fields as arguments, which
    keep their metadata: `(x2 [^:int32 a ^:cached b c])` = JVM) and the fix (a recursive wrap, where the reader keys a
    symbol's metadata by its text) is its own unit.
  - **D12** — `println` prints a string nested in a collection quoted at every arity: `(println ["a" "b"])`
    `["a" "b"]` (JVM `[a b]`); `print` is right. Cause: `println` still reaches program-runtime's `vsprintln` sink
    (its comment names the divergence); `print` moved to core's `prog--print--0..8` (UP1 C6). The fix moves `println`
    the same way — every program's output changes, so it is its own unit with the print tests, not part of this landing.
- **THE LANDING** (`0b2ceb396`, from `f272cb0f8`; 6:48–6:58 PM ET): linkstream 4 s · `KERNEL_KEYSTREAM=1 byform-link`
  341 s, VALID `625e97625ced596e`, UNRESOLVED-CALLEES and ARM-CHECK CLEAN · `byform-land` 281 s, the core's walk `E 6705
  261515 0 0` (no coarse fallback), SYMTAB-VERIFY OK both · **SPEED-GATE 10.96 s against 11.16 s, ratio 0.98 (tolerance
  1.034) PASS** (scoreboard 2). Builder `625e97625ced596e`, core `6b263f30a4dd918e`. The first land (over `d8e0297ba`)
  refused at the core walk — D7's first fix, above; fixed at the producer and relinked once; charged 593 s.
  On the landed pair: `d7b.vs` = JVM (683 s, the CLI's macro image linked once inside it) · `d9.vs` values = JVM ·
  `d8.vs` = JVM. `*ns*` tests: `session_ns_load_test`, `pkt_a5_dynamic_test`, `pkt_d1_ns_test`, `fin_u4_reader_test`,
  `ns_refers_runtime_test` pass. `macro_parity_test` WALLS and `up1_ns_reflection_test` fails 10 of 10 — both
  re-derived IDENTICALLY on the previous pair (`bc901d2a6`, builder `1b6e4c3b2c51b03b`, a worktree): not this landing's.
  `macro_parity_test`'s stop: `E 1 36 2 … macro-parity-test/mp-ver` — a fn redefined after a macro that calls it
  (`(defn mp-ver …) (defmacro mp-ver-call [s] (mp-ver s)) (defn mp-ver …)`), the expansion threw the fn's name.
  Named, not fixed here: neither is on eve's path.
- **D13 — the plain CLI's prelude filter; FIXED** (`a5f09bd47`, `f9895f3e6`, then `95bc7a4e4`: tooling only, no
  landing). The probes above ran with `VS_SESSION_PRELUDE=whole`; through the plain CLI on the landed pair, at.vs failed
  rc 1 with six `E 5 … vs.interop/class-for` rows: the filter (bank 18, fix (b)) dropped the libraries the file's own
  requires name, vs.interop among them, while the kept `java.lang.<T>` pieces' `(def TYPE (i/class-for …))` value
  defs load at compile time. Re-derived identically on the previous pair (`bc901d2a6`). Keeping what a kept piece
  requires (`a5f09bd47`, as a worklist `f9895f3e6`: staged prelude byte-identical, no measurable cost) gave 0 E rows
  and a linked program — which then stopped `RUN-TRIP form 4 eve.atom/atom` (12 eve callees unresolved): a DROPPED
  library is compiled for no one. Reduced to a two-form library (a defmacro, two defns) required and called at run
  time: `RUN-TRIP form 1 lz.lib/plus1` on both pairs, `D13 42 L7 2` (= JVM) staged whole. The filter's reason — the
  (defcore) exec trap of 2026-11-14 — is gone (eve.host's `defcore` loads with 0 E rows staged whole), so the
  filter is deleted and the prelude is always staged whole: the macro lane's own U9 (`specs/macro/IMPL-PLAN.md`), its
  stated condition met.
- **Restarts.** The container restarted twice (6:33 PM ET; ~7:34 PM ET; cause: don't know), each killing the eve
  probes in flight; nothing committed was lost. Before the second, mxp and mxp2 on the landed pair had compiled 2,952 /
  2,958 roots with 0 E rows (past EveVector); from here they run one at a time.
- **D14 — the program link's direct-call-site table; CAUSE and FIX, LANDED** (`bb0778819`, builder `8bbdcdae0bea3ea7`,
  core `7f4f26345c71f365`; from `2537855e1` → `57746e538`, boot `lk_dinit` / `lk_dsite` / `lk_rewrite` / `pl_canon`).
  at.vs through the plain CLI, prelude staged whole (7:47–8:40 PM ET, alone, 3,172 s): the compile CLEAN — 3,588
  prelude forms + 13, 0 E rows, 11,024 records — and the program link exited 83 (`S 0 0 0 0`). Four `die 83` sites
  share the code; a scratch copy of the pair with each given its own code (wasm2wat → the four `i32.const 83; call
  <die>` → 83…86 → wat2wasm, run as the linker over the sealed template) named the DIRECT-CALL-SITE table (L+800,
  262,144 sites × 32). The same scratch pair with that table 4× linked at.rec over the full artifact — rc 0,
  24,103,184 B, 145 s — and **the program RAN**: rc 0, 31 s, its 18 AT rows printed. The landed form grows the table
  on demand, so a program under 262,144 sites links exactly as before: `lk_dinit` keeps the capacity in the word before
  the table; `lk_rewrite`, before it takes its output position at the arena's bump, doubles the table when the body
  could pass it (a call site is ≥ 2 bytes: ≤ (e − s)/2 sites a body), up to 4,194,304 sites; `lk_dsite` checks the
  bound; both header reads are guarded on the table existing. Four lands to get there — each refusal a gate doing its
  job, each fixed at the producer, none reached the tree: `2537855e1` (the 4× table up front) SPEED-GATE STOP, ratio
  1.04 on samples spread wider than the tolerance (new 8.49 / 8.72 / 8.49, previous 8.57 / 8.96 / 8.13); `82e7b5a7b`
  (grown inside `lk_dsite`) linked at.rec to an out-of-bounds read — `lk_rewrite` writes a body at the bump before
  claiming it, and the grown block was those bytes; `768a90709` could not compile the speed probe — a header read where
  no table exists yet (`0xfffffff8`); `57746e538` landed: SPEED-GATE 8.70 s against 9.76 s, ratio 0.89 PASS, the core's
  walk `E 6705 261515 0 0`, and at.rec relinked over the landed artifact (rc 0, 24,103,184 B, 139 s) RAN (rc 0, its 18
  AT rows byte-identical to the scratch pair's). Charged: three link + land rounds, 1,653 s. A phantom avoided: by hand
  the minimal core left 38 `vs.core/prog-h-*` names unresolved; the CLI links over `core-modules need`'s `rx+lib`
  variant, which carries them — not a defect.
- **at.vs's rows** (the first eve probe to RUN; `AT-MAKE :ok class eve.atom.MmapAtom`): `eve.core/-deref` answers on an
  eve atom; vs.core's `deref` / `swap!` / `reset!` / `compare-and-set!` / watches / validators do not route to it
  (`deref: not an atom or volatile`), and `eve.core/-swap!` / `-reset!` find no implementation for `MmapAtom` — the S3
  facade question at.vs exists to measure (specs/eve-surface/IMPL-PLAN.md S3), not a compile or link boundary.

**Scoreboard before D14** (the landed pair `625e97625ced596e`; superseded by the scoreboard after D14, below):

1. eve-program compile time — **not measured as a served compile** (D14 blocks the stream's link). The whole closure's
   session compile through the plain CLI: at.vs 3,172 s end to end alone (compile + dump; the link refused).
2. plain-program compile vs the speed gate — **PASS, 10.96 s against 11.16 s, ratio 0.98** (tolerance 1.034).
3. blocked probes printing rows — **0 of 3** then. mxp / mxp2 / at now COMPILE CLEAN (0 E rows through every form: on img4
   with the whole prelude, and at.vs on the landed pair through the plain CLI); none links (D14).
4. a user `eve.*` require refused rc 75 — **held**, measured on the landed pair: a program outside the tree requiring
   `eve.map` → rc 75, `X 2 0 0 Could not locate eve/map.vs … (required by s4.vs)`.

### CORRECTION (2026-11-18, 11:2x PM ET) — E3 was never done; the served stream was an unapproved detour

The plan's carrier is (A): eve's `.cljc` vendored into the corpus as records the builder carries (E2/E3), so eve is
never compiled per program. Session 2 replaced it with THE SERVED STREAM (eve compiled once through THE SESSION, its
dump linked as run 0) without the operator's sign-off, and later reports read as progress toward the plan's goal.
They were not: E3 was never started. The served stream is off by default (`VS_EVE_STREAM=1`), was never run end to
end, and is not the plan; `docs/build.md`'s paragraph on it describes a design, not a result. The fixes D5–D14 stand
on their own (each landed with its receipts); they made eve COMPILE, LINK and RUN through THE SESSION, which (A) does
not need.

**E3, step 1 — measured** (builder `8bbdcdae0bea3ea7`): `mint-records <work> <root> --serial
vendor/eve/src/eve/math.cljc=vendor/eve/src/eve/math.cljc` (with `VS_DECOMMISSIONED_FLOW=1`, a landing's mint) reads
a `.cljc`, resolves its reader conditionals and mints `eve.math/sqrt` — rc 0, 0.6 s, `RECORDS-CHECK stale 0`. It
SKIPS every top-level statement: `RECORDS-SKIPPED … an unnamed unit … no directory (the layout's rule)`
(records.py `cmd_write`: a unit with no def name gets no directory). Census of `vendor/eve/src/eve` (94 files): 3,160
named-definition heads; ~110 top-level statements — `extend-type` / `extend-protocol` 23, type macros (`eve/deftype`,
`eve/host-deftype`, `edt/deftype` …) 25, `register-…!` calls ~30, `do` 14 — eve's type and protocol wiring.
**E3's real work:** give a statement unit a directory — name `<ns>/__form<index>`, span = its form's (split_forms)
digest — so `linkstream` (which orders each source's records by their form's position in the current source, and
refuses a record with no matching span) places it in source order; then confirm the builder link runs kind-0
records at init in that order; then the corpus lists (`CORPUS_ORDER`, byform-land `CORPUS`, docs) take eve's closure
after `vs.core`.
**E3, step 2 — the per-file mint is the wrong tool for eve (measured 11:09–11:24 PM ET):** `mint-records --serial`
over the closure (specs/eve-surface/eve-closure.txt, 128 sources) minted the first 64 with 0 E rows (853 s) and stopped
at `eve/host.vs` (`macroexpand: the macro eve.host/defcore is not loaded`); 13 files' sessions held E rows — every one a
macro from ANOTHER file not loaded in a one-file session (`Unable to resolve symbol: EveHashMap` after `eve/deftype`,
`eve.flat.chunk/defseqhandle` not loaded). The tool is THE SESSION's harvest (procedure §1 step 5): the 128 files
loaded in closure order into ONE session, each file's macros live for the next — the posture the whole-prelude compile
already ran with 0 E rows. Running it into a scratch copy of the records tree first.
**E3, step 3 — the harvest cannot mint eve either (measured 11:24 PM – 12:12 AM ET):** `session-start.py harvest` of
the 128 sources in closure order, one session: REFUSED, 89 E rows, every one a macro of `eve.host` not loaded
(`defcore`, `extend-default`, `field`, `locking`) — the harvest's session runs on the shipped builder with core
installed from the bundle (session-start.py:415), not on the macro image, and loads no defmacro; with `--word lazy
--word macros` the session sat idle (0.2% CPU, 30 min) and was stopped. The repo's own rule: macros other code is
compiled from are not on the fast loop (CLAUDE.md, THE FAST LOOP). **What can mint eve:** THE SESSION as the CLI runs
it (vs-embed `--exec-load abi`, the macro image, `session lazy macros`), which compiled eve's whole closure with 0 E
rows (§4 session 3, at.vs/mxp) — loading the closure ONE FILE PER REQUEST in closure order, then `dump`, then
`records.py write <dump> <rows> <root> <rid>=<logical>…` (the harvest's own write step, toolchain/session-start.py
mode_harvest) maps each request's records to its source. Next unit: that driver (tooling: bash/Python), into a scratch
records root, `records.py check` clean; then CORPUS_ORDER / byform-land CORPUS / docs; then the landing (E4).
**E3, step 4 (12:16–12:45 AM ET):** option A of the provenance decision (operator: "A") — the compiler's thirteen
re-minted serially by the current builder into a fresh root (805 s, shared box): 5,973 records, minter 8bbdcdae0bea3ea7
on all, check stale 0; against the tree, 1,494 differ only in `pos`, ONE in output — vs.jit.runtime-abi/wuni-module-for
no longer inlines vs.wasm.backend/gap-why? (the tree's record, minted in a session where backend was loaded, inlined a
cross-file callee; the per-file mint calls it) — taken as minted. `toolchain/eve-mint` over the 128 (one file per
request, macro image, `lazy macros`): defcore / extend-default and the eve/deftype family load, but a macro REFERRED
from another request's namespace is not found — `eve.host/field` and `eve.deftype-proto.macros/register-eve-type!`,
both `(:require [… :refer [field …]])`, at alloc.cljc / vec.cljc / map.cljc (32 E rows); inside ONE request (the CLI's
whole-prelude compile) they resolve. Two ways on: fix the session's cross-request macro refer (a compiler unit, probe +
landing), or load the closure as ONE request as the CLI does and let `records.py write` split its records by the
prelude's piece map (tooling only).

### E3 DONE · E4 — the landing, where it stopped (2026-11-19, 2:30 AM ET)

**E3 done** (`8de10d0d2`): eve's closure (toolchain/eve-closure.txt, 128 sources) vendored as records — the
compiler's thirteen re-minted by `8bbdcdae0bea3ea7` (operator's option A), eve's sources minted by toolchain/eve-mint
(one source form a request over the macro image with the last-form-load fix, `d66efe8c0`; 3,372 requests, 0 E rows;
`records.py write --forms`): check 12,119 definitions · stale 0 · doubled 0 · unpriced 0; linkstream 141 runs, 8,805
definitions, 12,650 modules. Tool fixes on the way: statements are records (`<ns>/__form<j>`), spanless and
misattributed K rows re-spanned, the value layout family takes the words eve bakes.
**E4, landing 1** (`8de10d0d2`): builder link `pairlink rc=112` — appended functions ≥ 32,768 (22,758 bodies, up to
45,516 with the hoist's twins); caps raised (`2d3bf45cc`: newF 131,072, entries 32,768).
**E4, landing 2** (`2d3bf45cc`): pairlink rc 0 (185 s, `L 18040063 33540 …`) — the builder LINKS with eve. The seal
then runs it and it trips at startup: `RUN-TRIP form 13 vs.core/strict-equal?` — eve's top-level forms now run at the
BUILDER's init, in the compiler's runtime, where a name like `select-keys` binds the compiler's own vs-select-keys
(whose `strict-equal?` is an intrinsic the builder never links by name). The design question this raises — where eve's
top-level effects run when the builder carries eve's code — is the operator's (session 2 named it as (A)'s risk).
**E4, the carrier corrected (2:4x AM ET):** a namespace the builder carries runs as a compiler MEMBER on the builder's
own core (vs.compiler-utils ns doc), so eve's code cannot be builder members — the builder's start tripped running
eve's register-class! statement. eve's vendored records are PROGRAM code, and their place is a program's link
(`b283ff2b7`: linkstream skips toolchain/eve-closure.txt's sources; the builder is the compiler's thirteen). The
remaining E4 work, in order:

1. **The program's run 0 from records.** `records.py stream <root> <out> --session=<program dump> @names`
   already writes run 0 (named records) + run 1 (the program's session dump) + all.rec for THE LINK's `program`; add
   an order for eve's names — closure order, then form position (linkstream's), not deps-then-name — so eve's
   statements run in load order. scripts/vs-wasm-leg's compile_session: when the file's chain requires an eve
   namespace, link that stream (link_stream over its all.rec) instead of the session's p.rec alone.
2. **eve's macros in the session without compiling eve.** A program's own forms expand eve's macros (eve/deftype …),
   which today come from compiling eve's sources in the prelude (~23 min). The session's loader installs records
   (`inst` of a records bundle — records.py bundle — is how session-start installs core): install eve's records into
   THE SESSION so its macros are published through their Vars, and stage none of eve's sources.
3. **The measurements** (E4's list): an eve program's compile time with eve served from records (scoreboard 1), the
   speed gate, mxp / mxp2 / at rows, rc 75 for a user eve.* require.

### E4 — the landing of `b283ff2b7` stopped; its change list was not complete (2026-11-19, 8:19–9:2x AM ET)

**Charged (rule 22, foreseeable):** the landing of `b283ff2b7` (the compiler re-minted + the session/link fixes) was
started before E4 step 2 was designed; step 2 turned out to need a kernel change, so that landing could never have been
the unit's last. Its link (439 s) and land (386 s) are lost time. The operator caught it ("Why not fix everything
first?").
**What it measured:** the builder `ef795c03056d218b` linked VALID (unresolved CLEAN, arm check CLEAN, the core's walk,
both SYMTAB-VERIFY OK); the SPEED GATE read STOP, 13.16 s against 12.46 s, ratio 1.06. Not a regression: the two probe
modules are the same code (function order, five unreachable stubs, data addresses +592 B), and five alternating runs
each, the box idle, read fastest 12.43 s new against 12.61 s previous (ratio 0.99; every digest checked). The gate's
three runs fell on a box still settling after the link.
**E4 step 1 done** (`5e2dbbc24`): THE SERVED STREAM is eve's vendored records (records.py evestream, 3.8 s), on by default.
Records fix on the way: 62 eve macro records had been written under their var leaf's name (`records/%01va<ns>/`);
records.py `unit_name` strips the marker, the directories moved.
**E4 step 2 — measured, then designed:** `inst` of eve's records into THE SESSION does NOT make its macros live: with and
without the install, `(eve.host/locking o 1)` compiled to a call of `eve.host/locking` (dump of `t1/f`: one leaf,
`eve.host/locking`). `inst` fills the compile cache and runs nothing; and its leaves are interned as strings, so a
record run as installed would key a Var's meta by `"\x02:macro"`. The change list, all in ONE landing with the above:

1. boot.vs `ses_install`: under THE MACROS POSTURE a `0x02` / `0x04` leaf is interned by `program/leg!intern` (the
   canonical keyword / char block a linked `_start` makes); `dump` writes it back as the same marked leaf (`$lk_note`).
   A new import shifts boot's function indices: every boot defn re-encoded (ndefn --all).
2. boot.vs `inst`: under THE MACROS POSTURE the installed records are RUN — `ses_exec` from the install's first record
   (its forms in bundle order, the fn definitions they reach held), as a defmacro's load is.
3. term/hosts/c/vs-embed.c: MAXREC 4096 → 16384 (eve alone installs 6,180 records; the session's inclusion bitset holds
   16,384).
4. served-stream `records` also writes `eve.vsrb` (records.py bundle --keep-order); scripts/vs-wasm-leg: a program that
   defines a macro or calls an eve macro goes through THE SESSION with `inst eve.vsrb` first and none of eve's sources.
   Proof before the landing: a probe image with 1–2, the two-arm test above (expected: `t1/f` no longer calls
   `eve.host/locking`), then mxp / mxp2 / at through the CLI.
   **E4 step 2, measured on probe image bd801b03 (img7):** `inst` of eve's bundle RAN eve (`Q 1 … abi modules 5811`, 87 s,
   nothing compiled); a fixed-arity eve macro (`eve.host/field`) expanded; a variadic one (`eve.host/locking`) threw
   `Wrong number of args (4) passed to a fn`. Reduced: a five-line `(defmacro twice [x & body] …)` expands from source and
   throws from its installed records (5 args) — same modules (byte-equal but for leaf addresses), same delta stream, same
   loader rows. The difference is compile-time state: program-runtime `$lr_publish` joins a defn's arms and wraps its rest
   arm by the count THE SESSION named when it compiled the record (`$rowarity`, "\x01ra:"<k>); an installed record had
   none, so its rest arm was published bare. A single-arity variadic defn's record is named plainly, so the count cannot
   be derived from a record: it travels — boot `dump` writes `A <id> <k> <count+64>` (program-runtime `rowarity_get`),
   records.py writes `arity=` on the fn module line, the bundle carries tag 10, `inst` names it again (`rowarity_put`).
   CORRECTION (my own, same morning): the 62 `records/%01va<ns>/` records were not misnamed — `\x01va<ns>/<name>` is a
   rest arm's own name, the one `make-variadic-fn` finds it by; the rename (5e2dbbc24) was reverted in 4f38ffd97.
   **Probe image 95606a58 (img8, the arms fix):** the five-line macro minted by eve-mint (`A 3 6 68`, `arity=68` on its
   rest arm), installed into a fresh session, expands — `use/f` compiles, 0 E rows. Link prices: img7's `:redef`
   macro-image link was stopped by byform-link at 694 s (2× the `link` row's 347 s — that row is the `:direct` pair link;
   the CLI's own comment measures a `:redef` macro-image link at 618 s) after it had written the VALID image; img8's took
   419 s. A `:redef` link has no price row of its own — a gap in toolchain/prices.tsv, not raised here.

### E4 — the scoreboard on the landed pair e85fc396a, eve served from its records (2026-11-19, 4:5x–6:2x PM ET)

Nothing of eve is compiled per program: a program that requires eve links eve's vendored records (toolchain/eve-closure.txt,
128 sources, 4,737 definitions) as its run 0, its own compile informed of eve's rest defs by THE SHAPES' stubs (41
forms, composed first and dropped by the join). Measured on this box, each run alone:

1. **eve-program compile time:** `vs compile specs/eve-surface/probes/at.vs` **204 s**, rc 0, 0 unresolved callees
   (2026-11-18: 3,172 s, eve's whole closure compiled through THE SESSION in front of the program). `vs run` at.vs 246 s.
2. **speed gate:** PASS at the landing, 12.07 s against 11.85 s, ratio 1.02 (tolerance 1.034).
3. **the blocked probes:** at.vs **prints its 18 rows** — `AT-MAKE :ok class eve.atom.MmapAtom`, `eve.core/-deref`
   answers, vs.core's deref / swap! do not route to an eve atom (IMPL-PLAN S3's facade question, as on 11-18). mxp.vs and
   mxp2.vs compile, link and run to eve's own rule at their first top-level eve value (`Eve data must be constructed
   inside a swap!`) — the operator's ruling: not this unit's.
4. *_a user eve._ require refused rc 75:** held — a copy of at.vs outside VS's trees: `X 2 0 0 Could not locate
   eve/atom.vs … (required by atc.vs)`, rc 75.
   **What it took, each measured before its fix** (commits on claude/optimistic-cray-i901zo): records keep a module's
   own name (fname=), its arm count (arity=), its form order (order), every body the lazy session framed (emit, joined by
   name), every closure with its minter; a statement joins only its own form; THE LINK calls a value def through its Var;
   the source map's form base; the serving table and linkstream leave eve's records to programs; a :redef link has its
   own price row; eve's callers are informed of rest shapes (THE SHAPES; `inst` registers va: in THE SESSION).
   **Open, named:**

- An eve-MACRO program goes through THE SESSION with eve installed: measured 2,667 s for at.vs that way (172
  unresolved, before the bundle kept eve's drop-hc records — not re-measured since). Its compile time is the next unit.
- The kernel records hold lk_dres without the kind-5 shaping (withdrawn) and rowarity_put's va: registration; the
  landed pair still carries the kind-5 loop, dormant (no record is kind 5). The next landing carries both.
- THE SESSION without `lazy` fails eve.flat.chunk's four defmaphandle expansions on vs.interop/java-str (eve-mint
  request 2664) where the lazy session expands them — a session defect, not on any path today.
- D11 (nested quoted meta), D12 (println quoting): recorded earlier, not fixed.
