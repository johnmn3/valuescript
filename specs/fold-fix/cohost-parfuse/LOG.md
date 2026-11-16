# cohost-parfuse — the INTEGRATION lane: VS's auto par/fuse fold under cohost's core.clj

Branch `claude/magical-gauss-0qufu3` (this session's branch; the dispatch's `cohost-parfuse-<seat>`), based on race-nk
`1brc-race-nice-keller` @ 19549a869. Times America/New_York (ET). Box: 4 vCPU, 15 GB, Linux 6.18; wasmtime CLI 45.0.1
(installed this session from the v45.0.1 release tarball); python 3.13; no bb / clojure CLI / jank / perf on the box.

## 2026-11-16 ~4:05 PM ET — STEP 0: how stock Clojure reaches VS through cohost (measured)

**Verdict: it does not, on any pinned or shipped tree.** No path takes a stock `.clj` program through cohost's
`clojure.core` (core.clj) onto VS today. The pieces, with evidence:

### 1. The `vs` shell refuses a clj-shaped `.clj` run by name (MEASURED here)
Trees: valuescript race-nk 19549a869 (pair R2: builder 61c3612f89efe992) and release/vs 1138a72d3 — same code.

| command (race-nk `bin/vs`) | rc | wall | output |
|---|---|---|---|
| `vs -M hello.clj` | 2 | 0.05 s | `parity row P27: a .clj script is the sister's code — .clj execution from vs is the execution family's row (Phase 3)` |
| `vs -M -m hello` | 2 | 0.03 s | `parity row P22: a main namespace is clj code and runs through the sister — the execution family owns it (Phase 3)` |
| `vs run hello.clj` | 0 | 65.0 s (cold compile) | `HELLO 55` — VS's OWN core (core.vs), not cohost's |

`hello.clj` = `(ns hello) (println "HELLO" (reduce + (map inc (range 10))))`.
- Refusals: race-nk `scripts/vs-wasm-leg:3749` (P27) and `:3705` (P22); release/vs `scripts/vs-wasm-leg:3511` / `:3467`.
- `vs run <file>` (the native verb) compiles any Clojure-family file with VS's analyzer over VS's own `clojure.core`
  (core.vs). That is VS-native Clojure, and the ROW fold already applies to it: the analyzer is the same.

### 2. VS vendors cohost, but nothing on the run path reads it
release/vs `deps.edn:44-45` pins `cohost/cohost` f0961074; `scripts/vendor.py:3-21` uses it only to fetch cohost's
vendoring machinery (`tools/vendoring.py`). `git grep cohost` over release/vs's scripts/src: three comment lines in
`scripts/vs-wasm-leg` (`:3366`, `:3372`, `:3465` — the clj exit-code table "cohost's measured table"), nothing else.

### 3. cohost main has no VS host
cohost.cljc main f096107: `src/cohost/hosts/` = auto, basilisp, basilisp_prime, cljrs, cljs, cljs_eve, cljs_realm, cljw,
clojerl, clojuredart, glj, jank_host, jank_runtime, java, jolt, jvm, lg, phel, phel_host, squint, teavm — no VS.
`grep ':vs'` in `bin/cohost`, `src/cohost/{run,scan,policy,cli}.cljc`: 0 hits. `src/cohost/hosts/teavm.clj:8-15`:
the TeaVM seat is "sister-only … VS is the primary at all times … no :cohost/target story and no launch path".

### 4. The only cohost-on-VS implementation lives off-line, as patch files on atom.broker lanes
- `claude/brave-davinci-qpb4s4` → `lane-m/cohost-vs-standing` @ 4682b3a23 (2026-11-14):
  `docs/vs-cohost/cohost-patches/0001-0021` = `cohost.hosts.vs` (the VS adapter), policy `:vs`, boot/rewrite fixes.
  Never pushed to cohost.cljc (that session's push was denied — `docs/vs-cohost/STATUS.md:13-16`); no `vs-host`
  branch exists on cohost.cljc (`git ls-remote`, this session).
- Its record (`docs/vs-cohost/REPORT.md`): stock core.clj 1.12.0 booted on VS through cohost, 723 forms, 0 errors
  (build22, 2026-11-07, pair 164c12feb79d4096); the AOT "twin" (`perf/stock_core.vs`, the recorded boot emitted as
  one .vs with every macro call expanded at emit time) ran 3.5× / 4.2× / 7.5× slower than native VS on
  assoc-get-churn / seq-walk / transducers (pair 01d1210f2a8252c8).
- Its REPL-boot path (compile the boot program, feed core.clj through the session): Gate 0 FAIL at the tip
  (`STATUS-COHOST-VS.md` bank 24, 2026-11-14: "compile proven, RUN-TRIP form 2 eve.host/swap!").
- valuescript `vs-cohost` @ d3ae4b383 (2026-11-16) is a different arc: the TeaVM :clj sister body (stock JVM
  Clojure compiled to WasmGC), squashed from atom.broker `lane-m/teavm-u-repl-j6-pin25`; not on release/vs or race-nk.

### 5. The prior lane mapped this exact conjunction (read, not re-derived)
`docs/vs-cohost/SPIKE-U22-CONJUNCTION.md` (lane-m/cohost-vs-standing): the F1 walk refuses every fold site in
cohost-loaded code at two gates — `f1-core-head?` (the head must resolve to clojure.core's) and
`f1-emit-names-ok?` (the helper's eleven bare names must pass the same check at the site). Their staged fix
(patches 0019-0021, never landed or measured): cohost's `:vs` policy takes 11 fold heads from VS's core instead of
booting stock's, and the codemod spells them `clojure.core/<name>`. Operator direction recorded there (:13-17):
"Fusion happens below the seam or not at all; nothing … changes what the lazy surface promises."

### 6. Re-derivation of the twin at the current pin
(pending — the run below)

### 7. The cohost side rebases cheaply (MEASURED)
Patch files 0001-0012, 0014-0018 (`git am -3`) onto cohost main f096107: 16 of 17 apply clean (17 commits);
0002 (adapter `:refer!` calls `refer` by name) conflicts on context only (main added a `:cljd` arm on the same line).
0013 is a 4-patch mbox that overlaps 0006/0012/0014 (its 2/4-4/4 do not apply on 5f58f3a either).

## 2026-11-16 ~4:20 PM ET — WHERE THE FOLD BELONGS (decision, with evidence)

**At the compile of the cohost-loaded program, in the analyzer's one identity predicate — "this head is
clojure.core's `nm`" — taught that the namespace cohost boots Clojure's own core.clj into IS clojure.core.**
Everything below that predicate (ROWK1 units, the scan, ROWMMAP's doorbell, the merge, rt-row-map) is reused as is.

Why not a runtime seam in core.clj or beneath it:
- `reduce` (core.clj:6947-6965) dispatches on the coll VALUE (`IReduceInit`, else `coll-reduce`); cohost routes
  `coll-reduce` to the host's reduce, values in (`shim.cljc:1292`, `protocols-coll-reduce` → `host-reduce`). What
  arrives is core.clj `map`'s LazySeq (core.clj:2763-2787) over `partition-all`'s (core.clj:7417): opaque thunks.
  The step fns are fn values; their purity, and that the chain starts at `(slurp f)`, live in source the runtime
  never sees. No host reduce can cut the file into byte ranges or prove merge-stats safe to run per range.
- `pmap` (core.clj:7159), transducers: the plain program spells neither; rewriting it to them is the
  fit-the-pattern move the honesty rule forbids.
- transients: local to `fold-chunk`; F1 already reads them as a purity proof (analyzer.vs:4463
  `f1-tl-coll-purity`) — an input to the analysis, not a place for it.

Why the identity predicate (and not the prior lane's 0019/0020 takes):
- The analysis is general already and keys on resolution, not spelling: `f1-site` (analyzer.vs:4740) walks
  `(reduce F INIT CHAIN)` / `(transduce …)`, each head through `f1-core-head?` (:4249) — bare: not local, not a def
  of the ns, core-referred (analyzer_scope.vs:391), no user macro; qualified: `mx-core-ns?` (:13856) — and each
  purity verdict through `f1-qname` (:4262), which already folds `cljs.core` into `clojure.core` (:4277).
- cohost states the identity itself: `boot.cljc:20` `(def core-ns "The namespace the stock core.clj boots into."
  'cohost.core)`; `boot.cljc:579-588` `stock-ns`: "clojure.core is cohost.core".
- 0019/0020 displace stock definitions one name at a time (11 names), and vanilla alone needs ~20 more
  (partition-all, slurp, split-lines' callers, transient, persistent!, assoc!, get, nth, min, max, subs,
  parse-long, …): a take list grown to fit programs is a shape matcher by another name. The identity rule covers
  every core name at once and displaces none; non-fold code keeps running stock core.clj.
- The emit-names gate (`f1-emit-names-ok?`, :5019) stays satisfied if cohost's emission keeps VS's clojure.core
  referred in the user's namespace (the compiler's own vocabulary) and spells the user's core references
  `cohost.core/<name>` (its codemod's `stock-sym`) — then the fused helper's bare `< inc + =` are VS's own (fast),
  and the site's heads pass through `mx-core-ns?`. To be confirmed by the census below, not assumed.

Change list candidate (frozen only after the census): F1's own identity — `f1-core-head?`'s qualified arm
(analyzer.vs:4257) and `f1-qname` (:4277) — accepts cohost's declared core namespace beside `cljs.core`. NOT
`mx-core-ns?` itself: it also decides `defmacro` and the macro table (:14128-14171), where `cohost.core/defmacro`
must stay cohost's. One analyzer-only pair (race-nk's R2 shape: re-mint, link ~6 min, land).
