# cohost-parfuse — the INTEGRATION lane: VS's auto par/fuse fold under cohost's core.clj

Branch `claude/magical-gauss-0qufu3` (this session's branch; the dispatch's `cohost-parfuse-<seat>`), based on race-nk
`1brc-race-nice-keller` @ 19549a869. Times America/New_York (ET). Box: 4 vCPU, 15 GB, Linux 6.18; wasmtime CLI 45.0.1
(installed this session from the v45.0.1 release tarball); python 3.13; no bb / clojure CLI / jank / perf on the box.

## 2026-11-16 ~4:05 PM ET — STEP 0: how stock Clojure reaches VS through cohost (measured)

**Verdict: it does not, on any pinned or shipped tree.** No path takes a stock `.clj` program through cohost's
`clojure.core` (core.clj) onto VS today. The pieces, with evidence:

### 1. The `vs` shell refuses a clj-shaped `.clj` run by name (MEASURED here)

Trees: valuescript race-nk 19549a869 (pair R2: builder 61c3612f89efe992) and release/vs 1138a72d3 — same code.

| command (race-nk `bin/vs`) | rc | wall                  | output                                                                                                                |
| -------------------------- | -- | --------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `vs -M hello.clj`          | 2  | 0.05 s                | `parity row P27: a .clj script is the sister's code — .clj execution from vs is the execution family's row (Phase 3)` |
| `vs -M -m hello`           | 2  | 0.03 s                | `parity row P22: a main namespace is clj code and runs through the sister — the execution family owns it (Phase 3)`   |
| `vs run hello.clj`         | 0  | 65.0 s (cold compile) | `HELLO 55` — VS's OWN core (core.vs), not cohost's                                                                    |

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

### 6. Re-derivation of the twin at the current pin (MEASURED, 4:02-4:17 PM ET)

`vs run stock_core.vs` (the twin of record, `perf/stock_core.vs` at lane-m/cohost-vs-standing, sha256 a91ee7f9…,
367 KB, 1,704 top-level forms) on race-nk 19549a869 (builder 61c3612f), `VS_CLJ_ROOTS` = cohost 5f58f3a + replayed
patches 0001-0018 (0b1d74ab1), box idle (load 0.16 at start), one run:

- compile: windowed over 4,612 form starts, 4 windows at a time, ~13.5 min of the 875.1 s wall (the prior lane's
  6-7 min was another box); compiled, linked, ran.
- boot: 510 stock core.clj forms in 1.31 s (`STAGE form 0` 967.6 ms → `STAGE form 509` 2,279.2 ms, nanoTime).
- then `RUN-TRIP form 4186 throw … ArityException "Wrong number of args (4) passed to a fn"`, rc 1. The form after
  `STAGE form 509` (twin line 1466) is core.clj's `booleans` definline: `(cohost.core/alter-meta! (var booleans)
  cohost.core/assoc :inline (fn …))` — a 4-argument call.
- Suspect (UNVERIFIED until the miniature below): the core-fn table roots `cohost.core/alter-meta!` with VS's own
  `alter-meta!` VALUE, which serves one arity in compiled code (the prior lane MEASURED exactly this 2026-11-07 and
  dropped the row: patch 0013 4/4, "alter-meta! left out"). That 4/4 does not replay on 5f58f3a, so this staging has
  the row — and so does the current pin: `vendor/cohost/hosts/vs_core_fns.vs` at f1e6ade6 carries
  `"alter-meta!" alter-meta!` (1 hit). If the miniature confirms, the pin regressed 0013 4/4.

### 7. The cohost side rebases cheaply (MEASURED)

Patch files 0001-0012, 0014-0018 (`git am -3`) onto cohost main f096107: 16 of 17 apply clean (17 commits);
0002 (adapter `:refer!` calls `refer` by name) conflicts on context only (main added a `:cljd` arm on the same line).
0013 is a 4-patch mbox that overlaps 0006/0012/0014 (its 2/4-4/4 do not apply on 5f58f3a either).
Banked: cohost.cljc `claude/magical-gauss-0qufu3` @ 456b5cf3b = main f096107 + the 19 replayed commits (0002 resolved by
hand; 0013's end state — alter-meta! left out of the core-fn table — applied by hand). REPLAYED, NOT YET RUN: nothing
on this branch has booted on VS at this pin.
SUPERSEDED 4:15 PM ET by the operator's landing: cohost f1e6ade6 (cohost branch claude/pensive-einstein-3n121g, 25
commits on main f0961074) is the same VS-host series ported properly (adapter `:refer!` gets a `:vs` arm instead of a
changed default) plus 0019 (`:vs` takes 11 fold heads) and 0020 (take-aliases: references to host-taken names spell
the host core's symbol). It is valuescript vs-cohost's pin (ffe13a7d7 `deps.edn`). It has no launch path either:
`git grep ':vs'` over f1e6ade's `bin/cohost`, `src/cohost/{run,scan,cli}.cljc` = 0 hits.

## 2026-11-16 4:15 PM ET — PULLED vs-cohost (operator: "fixes landed on the vs-cohost branch. Pull those.")

- origin/vs-cohost d3ae4b383 → ffe13a7d7 (17 new commits: release/vs merged in, cohost pin → f1e6ade6, Eve pin →
  62711d4b, TeaVM late-compiler/outliner work, `src/cohost/{vs_legs,bodies_client}.vs` = the VS side of the SISTER
  binding (Phase 3 leg table + escalation client), not a cohost-on-VS run path).
- A whole-branch merge into this branch (race-nk's 1brc pair lineage) conflicts in 2,612 files — records/ and
  src/vs/kernel/wasm, i.e. two pair lineages — a collation + landing, not a pull. Taken instead, at 6c6baf121:
  `deps.edn`, `scripts/vendor.py`, `VENDORED.md`, `.gitignore`, `src/cohost/*.vs` from ffe13a7d7. `scripts/vendor.py`
  (COHOST_VENDOR_TRANSPORT=git) resolved in 17 s: vendor/cohost/ = cohost f1e6ade60a1a, eve/ = atom.broker
  62711d4be29c, driver-verified. (race-nk's `eve_vs_roots` reads `$VSROOT/../eve` or VS_EVE_ROOT, not `$VSROOT/eve`:
  set VS_EVE_ROOT=<clone>/eve when a program needs Eve.)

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

## The gating probes (cheap first; the pair build waits on them — rule 22)

- **P1 — the identity gate in miniature (MEASURING AID, ~1 min a compile, no build).** `p1/cohost/core.vs` stands in
  for cohost's core ns (three defs naming clojure.core's); `probe_q.vs` folds through `cohost.core/reduce|map|range`,
  `probe_c.vs` is the same spelled `clojure.core/`. `vs compile` both under `VS_RUNG=why`. Today's expectation:
  control silent (fused), probe `F1-OFF … head reduce`. After the change: both silent, same SUM.
- **P2 — the why census on cohost's own emission of the plain program.** vanilla_stream's forms as cohost's
  loader hands them to VS (its emission shape, cohost `dev/perf/jank_snapshot_emit.clj:11-13`: a bare namespace,
  `(:refer-clojure :only [])`, cohost.core referred, stock macros expanded at record time), over the twin, compiled
  with `VS_RUNG=why`: every gate the ROW site fails, named. That list — not this log's guess — freezes the change
  list for the one analyzer pair.
- **Acceptance after the pair:** the same emission through `vs mesh … --workers 1|4`, NK1 v500k/m5, best of 9,
  hash = cfast, load on every row; ROW armed (`__row-*` in the names table).

Critical path that P2 exposes: an honest emission needs cohost's recorder running ON VS (the REPL boot that records
the project's namespaces); that boot's compile is the prior lane's open Gate 0 (bank 24). The twin re-derivation
(§6) says whether cohost's stock core still compiles and runs at race-nk's pin at all.

## 2026-11-16 4:20 PM ET — MINIATURES (race-nk 19549a869, builder 61c3612f, wasmtime 45.0.1, idle box, one run each)

Sources: `probes/` beside this log (run.sh, p1_cohost_core.vs, probe_c.vs, probe_q.vs, amprobe.vs).

- **alter-meta! through its value — DEFECT RE-DERIVED, REAL at this pin.** `amprobe.vs`: `(alter-meta! a assoc
  :direct 4)` → `{:direct 4}`; `(def f alter-meta!) (f a assoc :value 4)` → `RUN-TRIP form 5 throw {:vs-type
  "clojure.lang.ArityException", :message "Wrong number of args (4) passed to a fn"}`, rc 1, 2.9 s. This is the
  twin's trip (§6) and the prior lane's 2026-11-07 measurement. Producer: VS — a core fn VALUE of a lib member serves
  one arity in compiled code. Surface: cohost f1e6ade6's core-fn table roots `cohost.core/alter-meta!` with that
  value (`vendor/cohost/hosts/vs_core_fns.vs`), which 0013 4/4 had removed. Locus inside VS not yet read.
- **P1, the F1 identity gate — MEASURED.** Both compile (4.4 s / 3.3 s) and print `SUM 500500`.
  `probe_c` (heads `clojure.core/reduce|map|range`): names table carries `probe-c/sw__line-fold1` — FUSED.
  `probe_q` (heads `cohost.core/reduce|map|range`, the stand-in's defs naming clojure.core's): no fold helper —
  NOT fused. The why channel (`VS_RUNG=why`) prints no `F1-OFF` line for it (SCOPE-OPEN rows do print): the refusal
  is silent today. The gate is exactly the identity predicate; nothing else differs between the two files.

## 2026-11-16 ~8:00 PM ET — vs-cohost re-checked (operator: "check the vs-cohost branch again")

origin/vs-cohost ffe13a7d7 → 7524121ba: 6 commits (11-16 9:05-9:25 PM), all TeaVM sister work under
`multi-bodied/teavm/` (wasmtime_host.c, build.sh, base-compare.sh, late/Coverage.java, late/GenHosts.java). No change
to `deps.edn` (cohost f1e6ade6, Eve 62711d4b), `scripts/`, `src/cohost/` or `src/vs/`: nothing new for this lane to
pull; 6c6baf121's pull is current. cohost.cljc: no branch moved past f1e6ade (claude/pensive-einstein-3n121g tip);
its `vs_core_fns.vs` still carries the `"alter-meta!"` row behind the twin's trip.
(Heading corrected: that re-check ran 2026-11-16 ~8:00 PM ET; the first draft carried the UTC date.)

## 2026-11-16 ~8:10 PM ET — 1brc + race-nk re-checked (operator: "and the 1brc branch again"); merged race-nk

- `1brc` 4b90c246c → c756b5b7e: pairs 14, 15, 16 (pair 16 = builder e818d4d4, core 49fd72fe, kernel 533eb891,
  runtime 7173432c) and COOP.md — the two 1BRC lanes' split: 1brc owns inside the fold (`__row-*` helpers, rt-row-map,
  the parse/hash/assoc fns), race-nk owns outside it (CLI/host fixed cost, format, Bar 4); forms are posted in a lane's
  log before minting. Bars (pair 16, heron): Bar 1 PASS 30.8 / 17.2 ns/row; Bar 2 3 of 4; Bar 3 2.2× / 3.4×.
- `1brc-race-nice-keller` 19549a869 → efca2595b: R3 (ROWLET + PAIR14-SEQFIX), R4 (EAGERMAP + NUMARITY), the boot
  snapshot (hello 25-45 → 5-7 ms), MACRO-IMPL-PROMPT.md (user macros in VS; the operator says that work is on
  `claude/tender-cori-vvq56x`, not on any of the four remotes as of 8:15 PM ET).
- This branch merged race-nk efca2595b clean (0 conflicts) at bcbc0fafb; `git merge origin/1brc` conflicts in 20 of
  race-nk's own spec files, so the trunk's pair comes through race-nk: the installed pair is byte-identical to 1brc's
  (valuescript.wasm e818d4d473ed1b88, valuescript-core.wasm 49fd72fe922c1a9b on both).
- Re-derived at pair 16 (wasmtime 45.0.1, load 0.19): P1 `probe_c` fold-helpers 2 / `probe_q` 0, both `SUM 500500`
  (52.3 s cold / 2.5 s); `amprobe` `AM-DIRECT {:direct 4}` then ArityException (4) through the value, 2.2 s. Both hold.
- Same `amprobe` on valuescript `claude/pensive-einstein-3n121g` c9deceb26 (builder ce1145cd, the collated
  VS-on-cohost fixes, which add core.vs `prog--alter-meta!--&` / `prog--alter-var-root--&`): STILL trips, 46.4 s cold.
  The any-count row cures `(apply alter-meta! …)`; the VALUE call has another producer (the link's arming of a lib
  member's value — analyzer.vs:1197-1201 cites boot.wat §5.6). Open; not the cohost path's blocker once the row is out.
- cohost.cljc `claude/magical-gauss-0qufu3` → 4cfcdb788 = f1e6ade's tree (merged, -X theirs, adapter taken whole) +
  one commit: the `"alter-meta!"` row left out again (0013 4/4's end state). Pushed; no force.

## COOP posting (this lane mints nothing in the 1brc lanes' lists; forms it will mint, posted before any mint)

analyzer.vs: `f1-core-head?`, `f1-qname`, a new `f1-core-ns-name?` / `f1-core-ns?` beside them, `f6-direct-head`,
`rd-text-def?` — F1's and the ROW site's identity checks, none a `__row-*` helper. Final list after the P3 census.
Checked 8:15 PM ET: none of these names appears in 1brc PROGRESS.md / COOP.md or race-nk LOG.md.

## 2026-11-16 ~8:30 PM ET — U1 written; the records refresh; CP1 frozen and launched

- cohost's codemod spells a stock reference `cohost.core/<name>` (rewrite.cljc `restock`) and, on `:vs`, a host-taken
  name `clojure.core/<name>` (f1e6ade's take-aliases, 25 names). So the qualified arm is the one cohost-loaded code
  reaches; the bare-referred arm covers cohost's other emission shape (a namespace referring cohost.core, jank's
  snapshot modules). An honest emission of vanilla needs cohost running on VS with `eval` (boot.cljc `eval-top` →
  stock macroexpansion → `rewrite` → `host/eval-form`): the recorder, which waits on the macro work the operator says is
  on `claude/tender-cori-vvq56x`.
- **U1 (fe2e2a544, analyzer.vs only, 9 edits):** `f1-core-ns-name?` / `f1-core-ns?` / `f1-core-qnorm` (new, beside
  `f1-core-head?`); `f1-core-head?` (qualified head through any core namespace; a bare refer is core's only when it names a
  core namespace's nm — a library's refer of `reduce` is no longer read as core's); `f1-qname` (normalized);
  `f1-step-body`; `f6-hinted-head?`; `f6-direct-head`; `f6-fwd-discharge!`'s thread head; `rd-text-def?`
  (`cohost.core/slurp`). `mx-core-ns?` untouched (it also decides defmacro and the macro table).
- **The lineage's records are not its pair's** (`records.py check`, core_vars at its repro-pair6 pin, U1 set aside):
  `definitions 9663 · stale 121 · doubled 0` — the 121 race-nk measured at 4b90c246. This branch's records equal
  1brc's byte for byte (`git diff HEAD origin/1brc -- records`: empty); both were last written at the seed 6ef1d7ca0.
  Every 1brc pair since 13 was linked from records refreshed in a build clone; none were committed.
- **CP1 frozen change list (rule 22): the records refresh + U1. Nothing else.** `cp1/cp1-build.sh` = race-nk's
  refresh recipe (universe mint, serial, with the installed pair-16 builder; boot / program_runtime / vars re-encoded;
  records check stale 0 · doubled 0) carrying U1 in the same mint, then linkstream, byform-link (KERNEL_KEYSTREAM=1),
  byform-land (SPEED-GATE vs pair 16). Miniature MINI-OK (reader.vs mint 12.1 s, minter e818d4d4; kernel-encode 17 s).
  Prices: universe mint 1,178 s (race-nk LOG, pair 13 builder); link row 1500 (prices.tsv; race-nk measured ~6 min);
  land row 435. Chained to start when P3 ends; monitor on both logs.
- **CP1's gate, named before it lands:** P1 on CP1 — `probe_q` fold helpers ≥ 1 with `SUM 500500`, `probe_c` unchanged;
  no regression — vanilla_stream.vs through `vs mesh` on NK1 v500k / m5, hash = cfast, ROW armed; `amprobe` unchanged.
  Expected scoreboard delta of CP1 itself on the four bars: 0 (U1 changes no clojure.core-spelled site). Its delta is
  on the cohost path: sites spelled `cohost.core/…` arm (P1), measured once the recorder exists.

## 2026-11-16 ~8:40 PM ET — the alter-meta! value defect: locus read (static, rule 6), not in CP1

``(def f alter-meta!) (f a assoc :k 4)``: a core fn used as a VALUE is a name-leaf closure ($fnval's clo0(name)); its
invoke chains span 0..3 arguments for a name cid, and `$calln``'s name-leaf arm raises the arity error at 4+ BY DESIGN
— program_runtime.vs:13106-13111 says so in as many words ("a core fn is served by name, through prog-h-hof-applyall"),
and :14012-14017 records the same wall for session values (``(let [g pf4] (g 5 6 7 8))``). The fix's locus is that arm
(program_runtime.vs ``calln``, line 25064): a name-leaf callee at 4+ args dispatched by (name, argc) through the core's
by-name apply instead of the arity error — a kernel-port edit (re-encode + landing), its own unit with its own probe
(amprobe), NOT in CP1 (frozen). Until then cohost leaves the ``alter-meta!` row out (4cfcdb788), as on 11-07.

## 2026-11-16 8:33 PM ET — P3 DIED at compile (rc 75); CP1 stopped 40 s into its mint and re-frozen

- P3 (twin core + vanilla body in cohost.core, cohost 4cfcdb788 = f1e6ade + the alter-meta! drop, pair 16, VS_RUNG=why):
  `COMPILE rc=75 wall=737.5s`, `X 2 0 6737 Unable to resolve symbol: refer in this context`. Cause read at the source:
  f1e6ade moved patch 0002's fix into a `#?(:vs …)` arm of adapter.cljc `:refer!`, and pair 16's reader selects no
  `:vs` (rc-feature? knows "default", "clj", the dialect): the arm falls to `:default`'s `(apply refer …)`. RECONCILE:
  the operator's collation lane measured the same failure on its pair 6b17a632 and fixed the producer —
  valuescript `claude/pensive-einstein-3n121g` f484f35dd ("reader: :vs is ValueScript's own reader-conditional feature",
  one line in `rc-feature?` + test/vs/reader_cond_vs_feature_test.vs). Not on the 1brc lineage.
- Rule 22: the chain launched CP1 on P3's death; I stopped it at 0:40 into `mint-universe` (nothing written that
  survives) to carry the fix. Cherry-picked f484f35dd onto this branch (reader.vs `rc-feature?`; COOP posting: that form
  is in neither 1BRC lane's list). eac6bb1b5 (host-root dialect) is NOT taken: no cohost form the twin path compiles puts
  a `:clj` arm ahead of `:vs`.
- **CP1 change list, re-frozen: the records refresh + U1 (770fc7da4) + the `:vs` reader feature (f484f35dd).**
  CP1's consumers: P1 (U1's gate), the no-regression vanilla bars, amprobe, and P3 re-run on CP1.
- alter-meta! value defect, locus refined (program_runtime.vs:25064 `calln`, static read): a 4-8-arg call through a value
  packs and enters the closure's invoke.d1 chain ONLY when `(clo_core f)` is 0 — "a core fn value is gated out here and
  answers at the tail" (`arity_throw n`). `apply` reaches core by name (core.vs prog-h-hof-applyall); a value call
  cannot from here: calln is a kernel port, core.vs is the corpus above it, and an upcall fails check-import-dag
  (UPWARD). The fix is the link's packed arm (boot.vs `$lk_pkarm`, "classifies the name from the link's own tables")
  serving a core name of the call's count (its `prog--<name>--<n>` row, else `--&`) as it serves a program defn, and
  the gate lifted. A boot.vs + program_runtime.vs unit (two kernel ports, re-encoded) with amprobe as its probe. Open.

## 2026-11-16 8:34-8:59 PM ET — CP1: the lineage's records refreshed (banked c327685f9); link running

- universe mint (serial, builder e818d4d4, U1 + f484f35dd in the sources, core_vars at repro-pair6): 6,678 definitions ·
  stale 0 · doubled 0 · one minter; wall 839.4 s (race-nk's pair-13 mint: 1,178 s).
- kernel ports re-encoded: boot 442 records (census 81 s), program_runtime 2,988 (census 6.5 min), vars 36; every parity
  step rc 0.
- records check over the assembled tree: 10,166 definitions · stale 0 · doubled 0; kernel-port records 3,488 (minter
  e818d4d4 3,466, e91d3031 22). The branch's records now ARE a lineage: the stale-121 state every 1brc pair carried
  since the seed is gone from this branch (c327685f9, 20,449 files). The 1BRC lanes can take it by merging records.

## 2026-11-16 9:11 PM ET — PAIR CP1 LANDED; U1 PROVEN on P1

- byform-link rc 0 in 7 min 39 s (unresolved callees CLEAN, arm check CLEAN); byform-land SPEED-GATE new 1a796d99 5.74 s ·
  previous e818d4d4 6.19 s · ratio 0.93 PASS (load 1.09 at start). **CP1 = builder 1a796d99619a1675, core
  2f9ff7fbd48fd866, kernel 533eb89131d4cc57, runtime 7173432cf1c34fae** (cp1/pair in the scratch work dir; installed in the
  build clone; this branch's records are its lineage, c327685f9).
- Gate on CP1 (wasmtime 45.0.1, load 0.93):
  | probe                              | pair 16 (e818d4d4)               | CP1 (1a796d99)                             |
  | ---------------------------------- | -------------------------------- | ------------------------------------------ |
  | P1 probe_c (`clojure.core/` heads) | fold helpers 2, SUM 500500       | fold helpers 2, SUM 500500 (3.2 s compile) |
  | P1 probe_q (`cohost.core/` heads)  | fold helpers 0, SUM 500500       | **fold helpers 2, SUM 500500** (4.1 s)     |
  | amprobe                            | ArityException (4) via the value | unchanged (not in CP1)                     |
- The vanilla no-regression rows: the first gate run died on a harness defect — every `vs mesh` run on BOTH pairs rc 1
  (`wasm-threads/transform.py` runs native `wasm2wat`, not on the gate's PATH; and `vs mesh` reads the data path as given,
  so it is passed absolute). Fixed in cp1-gate.sh; miniature on CP1: 2,000 rows, stations=405. Re-run in progress.
- **CP1 GATE PASS (9:14 PM ET).** vanilla_stream.vs (a1ff1a59…) through `vs mesh` on NK1, CP1 and pair 16 interleaved,
  best of 5, load1 0.66-0.71, EVERY hash = cfast's (no DIE):
  | row                                                                                                              | CP1 best / median wall · fold | pair 16 best / median wall · fold |
  | ---------------------------------------------------------------------------------------------------------------- | ----------------------------- | --------------------------------- |
  | v500k 1w                                                                                                         | 54.5 / 56.1 ms · 20 / 22      | 51.5 / 58.2 ms · 18 / 22          |
  | v500k 4w                                                                                                         | 53.3 / 57.7 ms · 18 / 21      | 57.0 / 59.5 ms · 18 / 19          |
  | m5 1w                                                                                                            | 166.8 / 175.8 ms · 130 / 137  | 163.4 / 177.3 ms · 126 / 134      |
  | m5 4w                                                                                                            | 84.2 / 89.2 ms · 47 / 49      | 84.9 / 94.5 ms · 48 / 59          |
  | No regression (every median within the other's spread). CP1 installed on this branch (valuescript.wasm 1a796d99, |                               |                                   |
  | valuescript-core.wasm 2f9ff7fb; cp1/pair/MANIFEST.sha256).                                                       |                               |                                   |

## 2026-11-16 9:38-9:55 PM ET — the boot route, step 1: the boot program's compile; CP2 frozen

- Miniature on CP1 (one cohost ns, REPL attached): BUILD rc 0 in 359 s (15.9 MB); run: `VS-COHOST-MINI: policy true`,
  the attached session's `SESSION 3 true`. The route runs on CP1.
- The boot program (vs_cohost_repl.vs: cohost.hosts.vs, adapter, policy, rewrite, shim, boot, vs.reader; cohost
  4cfcdb788): `BUILD rc=75 1011s`, `X 2 0 7105 macroexpand: the macro cohost.io/on-frame-host is not loaded`. Cause read
  at the source: cohost.io's `#?(:clj (do (defmacro ^:private on-frame-host …) …))` (cohost 89474c6, 11-16, the TeaVM AOT's
  frame split) is the JVM's own code; VS reads a .cljc with :clj, so it compiles a JVM macro it cannot load. RECONCILE: the
  collation lane (valuescript claude/pensive-einstein-3n121g) measured exactly this on ce1145cd ("rc 75, 16 min 36 s")
  and fixed it at the producer: eac6bb1b5 (launcher read_dialect + VS_HOST_ROOTS; the reader's #vs/dialect learns "vs"),
  landed there as 81635ea82.
- What this lane took from that line, measured, not assumed: a whole-line merge of 81635ea82 conflicts in 13 source files
  incl. two kernel ones (the release line's struct seal vs the 1brc line's int64 struct fields) — not taken. Cherry-picks:
  eac6bb1b5 → 06ad18b14 (clean); 85cfc483d (the collated VS-on-cohost fixes) applied with HEAD preferred changes NOTHING:
  the 1brc line already holds every hunk (alloc.vs and boot.vs included), so no kernel rebuild; c9deceb26 → 413296292
  (session_prelude_filter + scripts/vs-session-merge; the conflicting hunk kept the 1brc line's evolved compile_session).
- **CP2 change list, frozen: the reader's `vs` dialect (one reader.vs form). Records-only landing over CP1.**
  boot.sh now exports VS_HOST_ROOTS=<cohost src>.

## 2026-11-16 9:57 PM ET — PAIR CP2 LANDED (CP1 + the reader's vs dialect)

mint reader.vs 21.0 s · records check 10,166 definitions stale 0 doubled 0 · byform-link 9 min 4 s · SPEED-GATE new 6fa537d0
5.22 s · previous 1a796d99 5.77 s · ratio 0.90 PASS. **CP2 = builder 6fa537d001dfd69c, core 1d9c3f5ee18635ff** (kernel
533eb891, runtime 7173432c unchanged). Installed on this branch (cp2/pair/MANIFEST.sha256).

## 2026-11-16 9:58-10:20 PM ET — the boot program on CP2: past cohost.io; the next wall is eve.host/defcore

`boot.sh build` on CP2 (VS_HOST_ROOTS=cohost src): `BUILD rc=75 1340s`, `X 2 0 7841 macroexpand: the macro eve.host/defcore
is not loaded` (the previous wall was row 7105: the :vs dialect held). eve.host is the cohost-vs lane's Gate 0 wall (11-08
onward): a user macro, which a plain compile refuses by design. No cohost namespace requires Eve (their ns forms, read with
cljs-ns at dialect vs: an 18-namespace closure, none in Eve) and neither does the REPL engine's closure (54 namespaces).
The launcher's DEFAULT MODULES rule composes vs.eve-disk (which requires eve.tally / eve.deftype-proto.alloc /
eve.slab-io, hence eve.host) for any composed file that SPELLS `vs.eve-disk/…` or `vs.mmap/…` in code — a textual scan.
The composed argv (`vs-wasm-leg --print-argv compile`) is being printed to name the file that brings it in. Eve root note:
the launcher's eve_vs_roots reads VS_EVE_ROOT else $VSROOT/../eve = /home/user/eve (SeniorCareMarket/eve 4a92129,
0.9.3.1), not the vendored eve/ (atom.broker 62711d4b).

## 2026-11-16 ~10:30 PM ET — the eve.host wall's cause, and its producer fix (the launcher)

- `vs-wasm-leg --print-argv compile vs_cohost_repl.vs` (87 s): one prelude of 3,057,143 B; after cohost.shim it composes
  vs.thread, eve.host … 60-odd Eve namespaces … eve.atom, then **cohost.memory-eve** (cohost/memory_eve.clj, "JVM-only
  (.clj) … loaded only where Eve's CLJC sources are on the classpath"), then cohost.boot. Nothing requires
  cohost.memory-eve in code: cohost/boot.cljc:1374 holds `(host/eval-form '(require (quote cohost.memory-eve)))`, quoted
  data evaluated only on the JVM seat. The launcher's ns_requires_raw composes the libs of EVERY `(require …)` in the
  file's code text, quoted data included.
- Fix (scripts/vs-wasm-leg ns_requires_raw, tooling — no pair): a require form that is itself quoted (`'(require …)`)
  is data, not a require of the file; the ns-requires cache key gains `require-quoted:data:1`. Miniature
  (probes/quoted_require.clj): before `zz.quoted zz.real zz.infn`; after `zz.real zz.infn` (a top-level require and a
  require in a fn body still compose).

## 2026-11-16 10:47 PM ET — COHOST ON VS RUNS AGAIN (CP2 + the launcher fix)

- Composition with the quoted-require fix: prelude 1,887,713 B (was 3,057,143), Eve namespaces 0, cohost.memory-eve 0.
- `boot.sh build` (vs_cohost_repl.vs, REPL attached, VS_HOST_ROOTS=cohost src, cohost 4cfcdb788, CP2 6fa537d0,
  tree abcd9bb8c): **BUILD rc=0 1219 s, 24,332,285 B**.
- `boot.sh run … smoke40.repl` (stock core.clj forms 0-39 sliced by the 11-07 slice.py): `VS-COHOST: host :vs`, cohost's
  shim 886 publics; **`BOOT: {:ok 29, :replaced 60, :host 17, :native 0, :skipped 28, :error 0} ms 1650`**,
  rewrite-misses {}; `(list 1 2 3)` and `(assoc {:a 1} :b 2)` answer through cohost.core; run 4 s.
- Session note: the REPL session resolves no Java static (`System/nanoTime` → "Unable to resolve symbol"); the session
  scripts time with cohost.adapter/nano-time.
- Next (running): record-vanilla.repl — the whole core.clj (723 forms) booted with :record? true, then the plain
  vanilla_stream.vs through cohost.boot/eval-str on NK1's first 2,000 rows.

## 2026-11-16 10:49-11:00 PM ET — stock core.clj boots whole through cohost on VS; vanilla's load stops on ns metadata

- record-vanilla.repl on the CP2 boot program: **`BOOT: clojure-1.12.0 {:ok 500, :replaced 61, :host 111, :native 0,
  :skipped 138, :error 0} ms 27063`**, rewrite-misses {} (the 11-07 build22 count: ok 525 · replaced 41 · host 85; the
  difference is f1e6ade's takes); `(reduce + (map inc (range 10)))` → 55 through cohost.core. 782 events recorded.
- `cohost.boot/eval-str` of vanilla_stream.vs: `Execution error: "reset-meta!: not a reference"` at 241 ms, 0 user events.
  bisect-ns.repl: `(in-ns 'bx1)` and `(ns bx2)` pass; `(require '[clojure.string :as str])` escapes even a
  `(catch Throwable e …)`; then `(ns bx3 (:require …))` → "Don't know how to create ISeq from: clojure.lang.Keyword".
- Cause read at both sides: cohost's loader (boot.cljc:1764) sets a stock library's ns metadata with
  `(alter-meta! (the-ns target) merge ns-meta)` inside host/try-all — Clojure's Namespace is a reference. VS's
  prog--reset-meta!--2 (core.vs) took vars and atoms only and did `(throw "reset-meta!: not a reference")`: a thrown
  STRING, which no catch takes, so try-all could not contain it. Miniature probes/nsmeta.vs on CP2: `RUN-TRIP form 102
  throw reset-meta!: not a reference`.
- **CP3 change list, frozen: core.vs prog-h-meta-side? (+ rt-ns?), prog-h-ref-meta (a namespace's side row),
  prog--reset-meta!--2 (a namespace stores its map in its side row; anything else prog-h-cast-error, Clojure's
  ClassCastException).** with-meta is untouched (its own arms; a namespace stays no IObj). Gate: nsmeta.vs answers ALTER
  {:k 1} · READ 1 · RESET {:doc "d"} d · CAUGHT caught java.lang.ClassCastException; then bisect-ns.repl again.

## 2026-11-16 10:52-10:59 PM ET — CP3 building; the emitter proven on the core recording

- record-emit.repl on the CP2 boot program: boot 28.4 s, 0 errors; vanilla's eval-str stops on the ns-metadata string
  throw (CP3's fix), which escapes even a `try`; the emit in that SAME session produced 0 forms (an `if-let` expansion
  threw — that session had just been broken by the escaped string).
- mx-probe.repl (fresh boot): `#'cohost.core/if-let` is a macro var; its fn expands `(if-let [a 1] a nil)` to stock's
  `(clojure.core/let [temp__3__auto__ 1] (if …))`; macroexpand-1 in cohost.core expands it; `when` via its var; stock eval 1.
- emit-only.repl (fresh boot + the saved recording): **657 forms, 128 dispatchers, 0 failures, 289,307 B** in 128 s —
  stock core.clj as cohost's codemod rewrote it on VS today (cohost 4cfcdb788), the 11-07 twin's successor. The emitter
  now names each failing form (EMIT-FAIL, cause chain) instead of hiding it.

## 2026-11-16 11:08 PM ET — PAIR CP3 LANDED (CP2 + a namespace is a reference)

mint core.vs ~3 min · records check stale 0 doubled 0 · byform-link 8 min 27 s · SPEED-GATE new 6b1f181a 5.49 s · previous
6fa537d0 5.38 s · ratio 1.02 (tolerance 1.034) PASS. **CP3 = builder 6b1f181abbe7b849, core 8dc5c17d841d004b** (kernel,
runtime unchanged). Installed on this branch (cp3/pair/MANIFEST.sha256). Its gate (probes/nsmeta.vs) and the boot program
rebuilt on it run in chain-cp3.sh.

## 2026-11-16 11:09 PM-11:59 PM ET — CP3 gate passed; vanilla through cohost reaches its ns form; the doseq defect

- CP3 gate (probes/nsmeta.vs): `ALTER {:k 1} · READ 1 · RESET {:doc "d"} d · CAUGHT caught java.lang.ClassCastException`.
- Boot program on CP3: BUILD rc 0 1185 s. record-emit3: core boot 0 errors (29.0 s); vanilla's eval-str THREW "Don't know how
  to create ISeq from: clojure.lang.Keyword" at 1567 ms; emitted modules cohost.core 657 + "vanilla-1brc" 21 — but those 21
  are clojure/string.clj's defs (reverse, replace, split-lines, index-of …) recorded under vanilla-1brc.
- lib-probe.repl: cohost's per-library report — `clojure.string -> cohost.string (loaded): 21 forms evaluated, 6 errors`,
  first `ns: Don't know how to create ISeq from: clojure.lang.Keyword` (so the namespace never switched, the :import never
  ran: Matcher / LazilyPersistentVector unresolved in 4 more). ns-probe.repl: the VS adapter's set-current-ns! / with-ns /
  current-ns behave as designed. nsstep probes: every ns form with a clause throws; refer-core! / import! / require! alone
  pass; `(doseq [[k & args] '((:a 1 2) (:b 3))] …)` throws "ISeq from: java.lang.Long" in the session.
- **The producer, measured in plain VS (probes/doseq_destr.vs, CP3 6b1f181a, no cohost):** A `doseq [[k & a]]` over lists
  THREW · B `doseq [[k v]]` ok · C `doseq [[k & a]]` over vectors THREW · D `doseq x` + `let [[k & a] x]` ok · E `for
  [[k & a]]` ok · F `let [[k & a]]` ok. Cause read at the source: macros.vs build-for-loops binds the loop's seq as
  `seq__<depth>` (0 first) and the analyzer's & destructuring walk (ed-seq-walk) binds `seq__<c>` (0 first) too, so the
  destructured item shadows the loop seq and the recur walks the item. cohost.boot/ns! is `(doseq [[k & args] clauses] …)`.
  probes/or_collide.vs: the `or` macro's or__ vs destructuring's or__ default does NOT misbehave (7, 2); nested doseq does.
- **CP4 change list, frozen: macros.vs build-for-loops's temp `doseq_seq__<d>`.** Also (no build): emit-cp.repl's mx-all
  no longer descends into a syntax-quote template (the 5 EMIT-FAILs: if-let, if-some, with-open, def-aset, definline).
- Logged, not yet fixed: the REPL session refuses to call a Var as a fn (`(#'cohost.boot/ns! …)` → "cannot be called as a
  function"; Clojure's Var is an IFn).

## 2026-11-17 12:19 AM ET — PAIR CP4 LANDED (CP3 + doseq hygiene)

mint macros.vs · records check 10,166 definitions stale 0 doubled 0 (no dependent stale) · byform-link 8 min 33 s ·
SPEED-GATE new 7176f6ca 5.34 s · previous 6b1f181a 6.02 s · ratio 0.89 PASS. **CP4 = builder 7176f6ca8b50be82, core
b6b3d699c7c99ba9.** Installed on this branch (cp4/pair/MANIFEST.sha256). Its gate (probes/doseq_destr.vs) and the boot
program on it run in chain-cp4.sh.

- 12:19:43 AM ET — **CP4 gate PASS** (probes/doseq_destr.vs on CP4, rc 0): rows A–F all answer the right value, none
  THREW — A `doseq [[k & a]]` over a list of lists `[[:a (1 2)] [:b (3)]]` (on CP3: "Don't know how to create ISeq from:
  Keyword"), C the same over vectors, D/E/F the let/for controls. The boot program builds on CP4 next (chain-cp4.sh).

## 2026-11-17 12:42 AM ET — cohost on VS (CP4): the ns forms load; the next wall is regex

chain-cp4 (one log, scratch boot/chain4.log): boot program on CP4 rc 0 in 1222 s (24,339,122 B). Stock core.clj boot
{:ok 500 :replaced 61 :host 111 :native 0 :skipped 138 :error 0} in 29.1 s, rewrite-misses {}. vanilla_stream through
cohost.boot/eval-str (v2k, 2,000 rows): the ns forms load now (CP4's doseq fix) — modules recorded cohost.core 657,
vanilla-1brc 14, cohost.string 25; emit failures 0. eval-str then THREW `cohost: this host provides no :re-find-at`
({:cohost/unsupported :re-find-at}): vanilla's 15th form, `(str/split-lines text)` — stock clojure.string splits by
`#"\r?\n"` through cohost.shim's java.util.regex.Matcher over the adapter's :re-find-at (shim.cljc:3485-3497), and
hosts/vs.vs declares none of :re-find-at / :re-match-full / :re-group-count (adapter.cljc:477-479, the defaults).
The fix is in cohost, not VS (the regex is VS's; the adapter never handed it over): VS serves clojure.string's regex
verbs and clojure.core's regex fns itself — its split-lines is moreover THE FOLD'S LINE SOURCE (core.vs:12664, the
deferred text / file range F1's door reads), which stock's regex split would hide from the walk. Mechanism already in
cohost: the adapter's :natives ("the host's own implementation of a stock fn, opted into one at a time",
adapter.cljc:150; boot.cljc native-of / intern-native!) for clojure.string, and the policy's :vs :host takes for
clojure.core's re-* (as the seq verbs). Proven first in miniature (record-emit5.repl: the same maps patched in the
session on boot4.wasm), then the source edit + boot rebuild.

## 2026-11-17 12:50 AM ET — "Rebase on the latest claude/pensive-einstein-3n121g": cohost merged; VS measured, not merged

- **cohost.cljc:** merged 45aa6bc (81fc434 + 45aa6bc: the Eve hosting require names its lib at run time) into the lane
  branch → **2e031aa**, pushed. Clean (their side: boot.cljc only). Merged, not rebased: the lane branch is pushed, and a
  rebase is a force-push.
- **valuescript:** NOT merged — procedure.md §2.1 ("where both sides changed the same behavior, that is a semantic
  conflict — stop and report it"). Trial merge in the build clone (aborted, nothing committed), lane head d2e878e82 ×
  pensive 15c0c6d48, base e62199fce: theirs 71 commits, ours 149 (the 1brc line: pair 6, ROW v2, F1, the fold — none of
  which pensive carries: f1-core-head? / __row-run / rt-row-map / __line-fold all 0 there). Conflicts: 13 source files /
  21 hunks + the nine pair files + **9,451 records** (9,340 content, 102 modify/delete, 9 add/add — each side minted its
  own universe). The semantic one: **two independent struct seals in the kernel** — ours eve.vs "THE PENDING STRUCT
  SEAL" (c-speed U2.1 K6b + K2's published seal, sstruct.vs struct_get_i64), theirs eve.vs/sstruct.vs "THE STRUCT SEAL"
  (lane M struct-defect 2026-11-16, ss_unsealed). Others compose (core.vs's swap! cast: ours D56 is theirs refined;
  analyzer.vs: our subs route beside their edit). Landing price if collated: kernel-rebuild 1,236 + mint-universe 469 +
  link 533 + land 435 s (prices.tsv) after the kernel-seal decision. pensive's VS-side cohost fixes (a Var's root write
  is a reset 9a3d77013; reader sentinels e32dcdb50; the emitter's sentinel arm eba8a8af1) are cherry-pickable onto this
  line without the collation.

## 2026-11-17 12:51 AM–1:01 AM ET — vanilla runs through cohost on VS; two defects found and fixed at their producers

Tree: lane d2e878e82+ (pair CP4, builder 7176f6ca8b50be82), cohost 2e031aa → a56c62e → 45b2b36; boot program boot4.wasm
(built from cohost 4cfcdb788 + session patches where named). Fresh session per run.

- **Regex surface (cohost a56c62e).** record-emit5.repl (the four clojure.string natives + policy :vs :host re-* patched in
  the session): boot {:ok 495 :replaced 61 :host 116 :native 0 :skipped 138 :error 0} 30.0 s; vanilla_stream through
  eval-str (v2k) **finishes** — 16.4 s, value nil, `stations=405`, `MAIN rows 2000`; 4 natives recorded; emit 0 failures,
  vanilla-1brc 22 forms. Probe through cohost: [(re-find #"[0-9]+" "ab12c") (re-seq #"a." "axbyaz") (s/split-lines
  "a\r\nb\nc") (s/split "a,b,,c" #",") (s/replace "a-b-c" #"-" "+")] → ["12" ("ax" "az") ["a" "b" "c"] ["a" "b" "" "c"]
  "a+b+c"], the JVM's. Same maps committed to cohost's source (hosts/vs.vs :natives, policy.cljc :vs :host).
- **DEFECT: stock str of cohost's StringBuilder stand-in (cohost 45b2b36).** The {…} line printed
  `{#cohost.adapter.SB{:state #object[]}}` (answer hash 2510ec364b33ca04, wrong). sb-probe.repl: (instance? SB sb) true,
  sb? true, cohost.shim/-toString "ab" — but stock (str sb) "#cohost.adapter.SB{:state #object[]}": `str` is a host take
  (policy host-names), and VS's str of a typed record is its class's toString (core.vs prog-h-str-object → the
  " vs-str-object" hook), the printed map when it has none. Fix: the :vs arm of adapter.cljc's SB defrecord carries
  `Object (toString [_] (apply str @state))` (VS honours it from any namespace and with str as a value — tostr.vs /
  tostr2.vs compiled with `vs run`: "ab", "<ab>"). The REPL session cannot evaluate a defrecord (Unable to resolve
  symbol: vs.core/prog-h-type-def!) — logged, not this lane's.
- **DEFECT: the emitter's program modules ran VS's core, not cohost's (emit-cp.repl, 85f4a36c0).** The 11-07 design note
  ("the codemod spells every stock reference qualified, so a bare name left is a special or a local") is false on this
  tree: vanilla-1brc's emitted body kept bare `first`/`subs`/`+`/`parse-long` and `str/split-lines`, under
  `(:require [cohost.core] [cohost.string])` — VS's own core for every bare name, `str` unaliased, and the module ahead of
  the cohost.string it loads from (an event's :ns is the namespace current when it fired: string.clj's ns directive
  carries vanilla-1brc's). Fixed: modules core → libraries (in lib-end order) → program; every non-core module
  `(:refer-clojure :exclude [<cohost.core's defs>]) (:require [cohost.core :refer [<them>]] <its ns form's requires, each
  booted lib under its booted name>)` — a bare name resolves as cohost's ns! set it up. Re-emit: modules ("cohost.core"
  "cohost.string" "vanilla-1brc"), vanilla-1brc `[cohost.string :as str]`, 272,867 B, 0 failures.
- Next, running: `compile-emitted.sh` (VS_RUNG=why) of cohost_vanilla5.vs on CP4 — it compiles cohost from source at
  45b2b36, so the SB fix rides it — then the fold census and `vs mesh` on NK1.

## 2026-11-17 1:01–2:05 AM ET — compiling the emitted program: three emitter defects, each fixed at the emitter

Pair CP4 (builder 7176f6ca8b50be82), cohost 45b2b36, `compile-emitted.sh` (VS_RUNG=why, VS_HOST_ROOTS=cohost src,
window bytes 120000, 4 jobs). Each attempt is one re-emit (record-emit5 on boot4.wasm, fresh session) + one compile.

1. **Snap-takes composed the codemod into the program.** Composition 1.71 MB (prelude 1.44 MB: java.* 361 KB, cohost.shim
   300, cohost.rewrite 184, cohost.boot 109, …) because the 116 `(cohost.boot/snap-take! 'nm)` lines required cohost.boot.
   The compile ran past the 30-min background cap (killed 1:30 AM, nothing written). Fix (8250b7be2): each take a static
   def at the core's head — `(def nm clojure.core/nm)`; a macro nothing (every call expanded at emit); a dynamic var
   nothing; ns-arg-wrap's renaming for find-ns … requiring-resolve over the run's renames. Composition 1.39 MB.
2. **Use before def.** rc 75 in 524 s: `Unable to resolve symbol: symbol?` — the take wrappers named cohost.core fns before
   stock defined them. tools/fwdref.py (per module: free symbols a form uses that the ns excludes and the module defines
   only later; locals, quote, syntax-quote templates skipped, :refer honoured): cohost.core 7 (all the wrappers), the
   library and program 0. Fix (2d3bce644): the emitter spells every such use `clojure.core/<name>` — what the recorded
   session resolved (the host's var, referred until the stock def replaced it); the wrappers spell VS's fns qualified.
3. **The walk re-shaped a single-arity fn.** rc 75 in 650 s at form 6209: `vs-analyze: unsupported form letfn` —
   map-indexed's `(letfn [(mapi ([idx coll] …))] …)`: fix 2's walk wrapped `[params] body` as `([params] body)`, the
   multi-arity spec VS's letfn rule refuses. Fix (ce3c53fd0): the shape kept. Run 3 launched 2:05 AM ET.

## 2026-11-17 ~11:30 AM ET — the integration: 1brc × nice-keller × pensive-einstein on the lane branch

Operator (11:4x AM ET, verbatim): "Pull the latest from claude/nice-keller-r7n2fz and 1brc branches and the vs-cohost and
claude/pensive-einstein-3n121g branches. vs-cohost has the fixes for macros at the cohost level. They pretty much have the
vs cohost surface working now. Your job is to get the faster 1brc work now working on vs cohost. Also, notice that there
are new flat values in the 1brc example."

- Run 3 of last night's emitted-program compile was stopped at its 90-min background cap (2:05 → ~3:35 AM ET, no
  result in its log) — superseded by this integration (the emitted program re-records on the new pair).
- Merged (no rebase: the branch is pushed): origin/1brc 059032f0e (1c9fa6822: clean but the nine pair files),
  origin/claude/nice-keller-r7n2fz c7f585946 (e4d9b410c: vendoring kept, VS_SESSION_KEEP in), origin/claude/pensive-
  einstein-3n121g 9deb325a9 ⊃ vs-cohost 7524121ba (cfbf63446: composition in its commit message — the kernel seal
  kept from this line with the shape digest and the FLAGS fix taken from pensive; program_runtime = / hash composed;
  REPL eval / vocab / gen-vocab, the launcher's session compile from pensive). Pushed.
- records.py check over the merged tree (core_vars pinned to repro-pair6, 8 s): 10,173 definitions, stale 81, doubled
  0, builder of record e818d4d4 (pair 16's: core 2,640, analyzer 1,090, jit-wasm 1,157 records); kernel ports 3,494.
  Stale: vs.core 34 + vs.analyzer 26 (spans the merge moved), vs.jit-wasm 2 (pensive's w5-sentinel-word, minted by
  91ddfe81, unverified), ports program-runtime / vars / boot (their sources changed: re-encode).

### CP5 — the integration landing, CHANGE LIST FROZEN (rule 22)

Tree: the lane head (cfbf63446 + this entry). Minter/encoder: pair 16's builder e818d4d4 (the records' builder of
record, from 4953ad42a), installed in the build clone for steps 1-4; the branch's R8 pair (8b8f1407) re-installed
for the link and land (SPEED-GATE against R8).

1. kernel-rebuild (ARTIFACT = e818d4d4, KERNEL_KEYSTREAM=1, fresh KERNEL_REBUILD_DIR, window 160) → wat2wasm → the
   ks_lowered census (K1 or stop). Its sources against R8's kernel: attest.vs, eve.vs (FLAGS in the plaintext domain),
   sstruct.vs (ss_shape_seal). Then the runtime leg (kernel-module-build runtime, KERNEL_KEYSTREAM=1).
2. Port re-encodes (census k1 · dsl-emit · wat2wasm · parity · kernel-records): program_runtime, vars, boot.
3. One serial mint into the existing records: core.vs, analyzer.vs, jit_wasm.vs.
4. records check: stale 0 · doubled 0 (corpus and ports).
5. Local commit; linkstream; byform-link (KERNEL_KEYSTREAM=1); byform-land.
6. Install: the nine pair files + kernel.wasm + runtime.wasm + kernel-provenance.json (flags + census).
   Tests the change names (after the land): struct_value_test, struct_value_digest_test, reader_cond_vs_feature_test,
   swap_non_atom_pin_test (`vs test`); probes/doseq_destr.vs (CP4's gate); vanilla_stream on v500k through vs mesh,
   1 and 4 workers, hash = cfast (the 1brc fold unchanged); then the cohost boot program on CP5.
   Prices (prices.tsv): kernel-rebuild 1,236 s · mint core 234.5 s (R4's analyzer+core 7:42) · re-encode program_runtime
   12:30 (R1 receipt) · link 533 s · land 435 s — about 75 min; leashes at 2x.

## 2026-11-17 12:01 PM ET — CP5 run 4: the land's `core` verb traps; the kernel half deferred, the sentinel order kept

Run 4 (reuse through the check: 10,267 definitions, stale 0, doubled 0 · link 666 s, ARM-CHECK CLEAN): byform-land FATAL
`the core verb` — the landed builder 5f30602d traps `memory fault at wasm address 0x64656b63` (ASCII "cked": string bytes
taken for a pointer), every frame a kernel function (the first named in the kernel's name section: shape_field_type),
called from the entry. Re-derived in miniature (scratch t5, both builders, the same 2-form file): 5f30602d answers
`symtab` and compiles both forms (V 0, V 1) and traps at the next stage (S, the link, rc 134); R8's 8b8f1407 runs the same
compile with no trap. So the reading works and the image's link walk dies in the kernel.

- Found while re-deriving, an inconsistency of mine: e32dcdb50 (the vs-cohost line: the runtime stops negating the
  reader's sentinels) is the SECOND of a two-landing sequence — its line first landed eba8a8af1's emitter arm, re-minted
  the reader with that builder, then dropped the negation. Here every record is pair 16's builder's (the old arm, which
  needs the negated word). The negation is restored on this line (eba8a8af1's arm takes both forms); dropping it waits on
  a re-mint of the reader by a builder with that arm.
- The kernel's three sources go back to the 1brc line's exactly (eve.vs, attest.vs, sstruct.vs = R8's): the trap is
  kernel code, and R8's kernel is the known-good one. DEFERRED, named with the reason (rule 25): de03c4aba's FLAGS word in
  the plaintext domain (its reads go through ks.vs; its line's writers are the 084ce392e seal's, not this line's — a
  probe pair under ks_enable decides it) and ss_shape_seal (the shape record's digest; $wide_struct seeds from it — zero
  without it, the hash still follows =). Each returns in a kernel unit proven by its own probe link.
- 12:43–1:05 PM ET — probes (probe-port.sh: one port from another ref over CP5's checked records, linked, the builder's
  `core` verb run): **A** vars from origin/1brc → CORE-TRAPS (0x64656b63); **B** program_runtime with $sst_p excluding
  tuples (ce6800a58, the right semantics on this line regardless) → CORE-TRAPS. **C** both ports from origin/1brc over
  CP5's corpus records — running. The trap is at the builder's link stage (both failing runs print their `S` row first).
- **Composition defect found (mine):** three files were resolved with a whole-file `--ours` where only one hunk
  conflicted, dropping the vs-cohost line's non-conflicting hunks — src/vs/core.vs (b474874cb: a struct key reads
  through the map's own lookup, prog-h-ident-key?) and src/vs/wasm/backend.vs (36dd10cdb + eba8a8af1: the DSL backend's
  half of the reader-sentinel arm; jit_wasm.vs carried its half). Re-applied by `git apply -3` of those commits' hunks
  (clean). Measured after: every line the vs-cohost line added to core.vs / backend.vs is present except the two
  refinements this line supersedes (swap!'s cast: D56; the value-position rung test's nil/int-fold exclusions);
  analyzer.vs lost nothing; README / deps.edn / the swap pin test lost nothing. CP5's change list AMENDED: the mint adds
  wasm/backend.vs.
- 1:15 PM ET — **probe C** (both ports from origin/1brc, R8's kernel, CP5's corpus records) → CORE-TRAPS, the same
  address. Caveat found after: every probe ran the `core` verb with CP5's core.drop (byform-land derives core.drop per
  builder by core-modules), so probes A-C's verdicts are not clean evidence; CP5's own land runs (4, 5) derived theirs.
- **Control** (control-r8.sh: origin/1brc's tree relinked the CP5 way) could not run: origin/1brc's committed records
  do not linkstream — records check 9,663 definitions · stale 162 · builder of record ca2aa188; linkstream "123 stale
  records — re-mint their files" (vs.wasm.encode/vt …). The race lane builds its pairs in its own clone over records its
  own builder mints; the branch carries the sources and the pair, not a records tree that reproduces R8.
- So CP5's corpus records differ from R8's in their MINTER: pair 16's builder e818d4d4 (the lane's builder of record)
  re-minted core / analyzer / jit_wasm — every R5-R8 and U4b form among them — where R8 was minted by the race lane's.
- **CP5b, CHANGE LIST AMENDED (rule 22):** the minter is R8's own builder (8b8f1407, the 1brc line's newest, installed
  on the branch) for the port re-encodes (program_runtime, vars, boot) and a UNIVERSE re-mint into the records (every
  corpus record one builder's: R8's becomes the builder of record); kernel and runtime R8's (no kernel source differs);
  link and land as before. Prices: mint-universe 469 s, re-encode program_runtime ~8-10 min (this session), link ~6 min.
- 1:46 PM ET — **run 6 (CP5b)**: the port re-encodes passed (program_runtime 619 s, vars 5 s, boot 46 s); the universe
  re-mint by R8's builder (982 s) REPRODUCED pair 16's bytes — the tree check lists 8b8f1407 "shown equivalent per file"
  and the records keep e818d4d4 with cutoff= — so the minter was never the difference. It died on one record: pensive's
  w5-sentinel-word, cut off by a builder not of record (91ddfe81 / 8b8f, unverified).
- What runs 4-5 DID differ in: they carried the vs-cohost line's emitter sentinel arm in jit_wasm.vs WITHOUT its
  wasm/backend.vs half (the whole-file `--ours` dropped it; re-applied in 7ee8e20e0 after run 5). On that line the same
  half (36dd10cdb alone) gave "the NEW pair c9ac45ba cannot compile the probe" (its landing B), fixed by eba8a8af1's
  two halves together — the same symptom as CP5's builder (traps at the link stage of a 2-form compile).
- **Run 7:** pair 16's builder mints again (CP5_MINTER=p16, CP5_MINT=files: core, analyzer, jit_wasm, wasm/backend), the
  emitter's two halves together, $sst_p excluding tuples, R8's kernel and runtime.
- 2:15 PM ET — **run 7** (pair 16's builder minting core / analyzer / jit_wasm / backend, the emitter's two halves
  together, $sst_p without tuples, R8's kernel and runtime): ports re-encoded, mint 648 s, check 10,267 · stale 0 ·
  doubled 0, link 319 s — land FATAL, the `core` verb traps at the same address 0x64656b63. So the emitter halves are not it.
- **Baseline re-derived on this box (phantom rule):** R8's committed builder 8b8f1407 runs the `core` verb with an empty
  drop list (rc 0, valuescript-core.wasm 5,315,031 B); run 7's builder traps on it with an EMPTY drop list too (rc 134,
  0x64656b63) — so the drop list was never the cause and probes A-C's verdicts stand: with R8's kernel AND R8's ports
  (probe C) the trap remains. The defect is in the corpus sources (CP5's vs R8's).
- **Corpus probes** (probe-corpus.sh: chosen corpus files from a ref, minted over CP5's checked records, linked, the core
  verb with an empty drop list). Probe D: core.vs from origin/1brc (drops this lane's CP3 and the struct-key line) —
  running 2:17 PM ET.
- 2:27 PM ET — probe D (core.vs from origin/1brc) → CORE-TRAPS. 2:48 PM ET — probe E (all six differing corpus files —
  core, analyzer, jit_wasm, macros, reader, wasm/backend — from origin/1brc, minted 883 s, check stale 0) → CORE-TRAPS.
  With probe C (both changed ports from origin/1brc over CP5's corpus) also trapping, neither half alone clears it.
  Probe F (every CP5 source change from origin/1brc at once — the tree's sources then equal R8's — records assembled from
  probes E, C, A) is running: CORE-TRAPS there means the trap lives in the method (the records of files no source change
  touched, or the link's inputs), not in any source this integration changed.
- 2:54 PM ET — **probe F → CORE-TRAPS**: with EVERY source this integration changed back at origin/1brc's text (the tree's
  sources equal R8's, R8's kernel and runtime), the linked builder still traps (0x64656b63). So the trap is not in any
  source change of the integration — it is in the method. The one method difference found: byform-link's tools (the
  template's cutters, toolchain/tool-pair) are compiled by the INSTALLED builder, and every CP5 link and probe installed
  R8's builder; R8's own link ran with the race lane's minter installed, CP4's with CP3's. Probe G: probe F's records
  linked with pair 16's builder installed — running (a detached launch of it at 2:55 was killed at once and the clone
  restored; relaunched tracked).
- 3:03 PM ET — **probe G → CORE-TRAPS** (probe F's records linked with pair 16's builder installed): the installed builder
  at link is not it either.
- **Probe H — the race lane's minter:** the race lane mints every R pair's records with pair 13's builder b35b5bb0
  (r8-build.sh: "pair 13's builder b35b5bb0, the records' minter") — a builder from before the fold optimizations pairs
  14-16 added (ROWMAP, ROWK1, ROWMMAP, ROWLET, EAGERMAP, NUMARITY). Every CP5 record of an R5-R8 form was compiled by
  pair 16's (or R8's, byte-equal) — so those optimizations ran over the builder's own code. Probe H: CP5's intended
  sources minted by pair 13's builder (4b90c246c) into a root seeded with the kernel ports only (b35b5bb0 of record), the
  three changed ports re-encoded by it, checked, linked, the core verb. Running from 3:05 PM ET (~35 min).
- 3:42 PM ET — **probe H → CORE-TRAPS**: CP5's sources minted by pair 13's builder (the race lane's minter) into a fresh
  root (mint 950 s; check 10,267 · stale 0 · doubled 0, b35b5bb0 of record), ports re-encoded by it, linked: the same trap.
  Eliminated, each by a clean experiment: the kernel sources, the ports, every changed corpus source (probe F: the tree's
  sources = R8's), the minter (pair 16 / R8 / pair 13), the installed builder at link, the drop list. So this box's method
  does not reproduce R8 FROM R8's OWN SOURCES. No committed .wasm input differs from origin/1brc; the one remaining
  difference the link reads is scripts/vs-wasm-leg — byform-link's tools are compiled through its `--tool` compile
  (toolchain/tool-pair tool_wasm), and this tree's launcher carries the vs-cohost line's composition changes and this
  lane's quoted-require rule. Probe I: probe F's records with origin/1brc's launcher too — running from 3:44 PM ET.
- 3:53 PM ET — **probe I → CORE-TRAPS** (probe F with origin/1brc's launcher too).
- **THE FINDING: origin/1brc's sources are not R8's.** R8 was installed at b4235bfd2 (11-17 7:07 AM); after it the branch
  collated four commits no pair carries — race-nk's R9 is to land them: 45ce1f70c + a868116ad (flat U4b: a record-valued
  ROW fold, analyzer.vs +327 / core.vs +43), 27a67560a (eve.vs: slot_store images the nil child eagerly — a kernel fix) and
  68a42064c (program_runtime: a set root takes no digest-keyed hash memo). Every CP5 run and every probe called "R8's
  sources" (C, E, F, I) carried them; none was ever linked into a working pair. That is the one thing every trapping
  build shares.
- **CP5c:** those four commits' delta (b4235bfd2..origin/1brc on analyzer.vs, core.vs, eve.vs, program_runtime.vs) held
  out of this pair by a reverse 3-way apply (clean): the kernel sources are R8's exactly, and against R8's tree what
  remains is this integration — analyzer.vs 59 lines (U1), core.vs 22 (CP3, the struct-key line), program_runtime.vs 202
  (the struct-value arms, $sst_p without tuples). They return with race-nk's R9 landing (a revert of this revert).
- 4:22 PM ET — **run 8 (CP5c): THE TRAP IS GONE.** With the four post-R8 commits held out, the landed builder 808b22d4
  passes the `core` verb and both symtab verifications (valuescript.wasm 808b22d4b21c8a9e 9,574 rows · valuescript-core.wasm
  50db8eca5d81974f 4,072 rows · OK) — so the trap was in the 1brc line's unlanded post-R8 delta (U4b and/or the two
  fixes), not in this integration. Ports re-encoded (program_runtime 476 s), mint 637 s, check 10,252 · stale 0 · doubled
  0, link 328 s. The land stopped at the SPEED GATE: new 808b22d4 6.67 s · previous R8 8b8f1407 6.41 s · ratio 1.04
  (tolerance 1.034) — its runs: new 7.23 / 6.67 / 6.68, previous 7.46 / 6.41 / 6.58 (run 1 the other way, run 3 1.015).
  Re-deriving with 7 interleaved runs (race-nk re-derived R8's own STOP as a phantom, 5 rounds 1.01).
- For race-nk (their R9): a pair that carries 45ce1f70c + a868116ad (U4b) / 27a67560a / 68a42064c over this toolchain
  linked builders that trap in the link stage (`core` verb, 0x64656b63) in every configuration measured here (CP5 runs
  4-7, probes A-I) — which of the four is to be settled by a probe pair before R9 lands.

## 2026-11-17 4:31 PM ET — PAIR CP5c LANDED (the integration: 1brc's R8 × the vs-cohost line × this lane)

Speed gate re-derived first (7 interleaved runs: new fastest 6.51 · R8 6.40 · ratio 1.02 PASS; medians 6.66 / 6.64), then
the land re-run over the same link and source commit (0c9b66d56): the core's walk E 7584 293691 0 0 (no coarse fallback)
· SYMTAB-VERIFY builder 808b22d4b21c8a9e 9,574 rows OK · core 50db8eca5d81974f 4,072 rows OK · SPEED-GATE new 6.60 s ·
previous R8 6.63 s · ratio 1.00 PASS. **CP5c = builder 808b22d4b21c8a9e, core 50db8eca5d81974f, kernel R8's 533eb89131d4cc57,
runtime R8's 7173432cf1c34fae** (cp5/pair/MANIFEST.sha256). Installed on this branch with its records commit.
What it carries over R8: the vs-cohost line's cohost surface (REPL eval / session / vocab rows, the fnv rest-param path,
table-var, Var root write as a reset, the struct value's =, hash and key, the reader-sentinel emitter arm in both
emitters), this lane's U1 (F1's identity of cohost.core), CP2 (the reader's vs dialect), CP3 (a namespace's meta), CP4
(doseq hygiene), the launcher's quoted-require rule. Held out: the 1brc line's post-R8 delta (U4b, 27a67560a, 68a42064c —
race-nk's R9) and the vs-cohost line's kernel fixes (FLAGS keystream, shape seal) and its sentinel-negation drop.
Next: the tests the change names, then cohost on CP5c.

## 2026-11-17 4:36–4:45 PM ET — CP5c's named tests

Harness defects fixed first (mine): term/hosts/c/vs-embed was a pre-merge binary (built 1:21 AM) without `vs-embed mesh
--cache-entry`, which the launcher's mesh run cache calls — every `vs mesh` exited 2 in ~6 ms (no answer, not a wrong one);
rebuilt from the current sources (term/hosts/c/build). probe_q needs its cohost.core stub beside it (cp1-gate.sh copies it).

- swap_non_atom_pin_test PASS · struct_value_digest_test PASS · CP4's doseq gate rows A-F right · **U1 probe_q: F1 arms on
  cohost.core's spelling — fold-helpers 2, SUM 500500 OK.**
- **vanilla_stream through vs mesh, every answer hash = cfast's:** v500k w1 best 35 / median 40 ms, w4 33 / 33; m5 w1 33 / 34,
  w4 34 / 36 (load 1.2). These are REPEAT runs — the fold store serves them (m5: `MAIN rows 5000000 … fold-ms 7`); cold
  numbers are the par/fuse measurement's, with the cache off.
- struct_value_test 118/119: FAIL `(not= (hash (P. 1 2)) (hash (P2. 1 2)))` — two types of one field list hash alike: the
  shape digest that seeds $wide_struct (sstruct.vs ss_shape_seal) is in the deferred kernel unit. `=` tells them apart.
- **reader_cond_vs_feature_test WALLED** (compile rc 134: trap in vs.analyzer/vs-analyze-literal). Re-derived: R8's own
  builder 8b8f1407 walls identically; CP4's 7176f6ca passes. So CP5c inherited it from R8 — the reader-sentinel defect the
  vs-cohost line measured (e32dcdb50: tally.vs Unit E made the sentinels' kinds freeable; a negated sentinel word is no block
  to a scope's keep, so the toss frees it under the reader — an unselected #? or a #_ breaks reading). Cohost's sources are
  full of #?(:vs …): the boot program would meet it.

### CP6 — the second half of the sentinel sequence, CHANGE LIST FROZEN (rule 22)

CP5c's builder already carries eba8a8af1's emitter arm in both emitters (the first half, the vs-cohost line's 6235484725
landing). CP6: (1) program_runtime.vs drops the negation (e32dcdb50's $sbox: the plain offset); (2) the port re-encoded,
CP5c's builder 808b22d4 installed; (3) the UNIVERSE re-minted by CP5c's builder into a fresh root seeded with the kernel
ports (the reader's sentinel tests then compile through the new arm; 808b22d4 becomes the builder of record — a per-file
re-mint would record `diverged=` against e818d4d4 and read STALE); (4) check, link, land (SPEED-GATE against CP5c).
Tests: reader_cond_vs_feature_test, reader_skip_runtime_test, the doseq gate, U1's probe, vanilla mesh = cfast.

## 2026-11-17 4:40–4:45 PM ET — CORRECTION: reader_cond's wall is not the reader sentinel; localized

The 4:45 entry attributed reader_cond_vs_feature_test's wall to e32dcdb50's sentinel defect. That died under RECONCILE:
CP4's tree (14256f303) carries the same `sbox` negation (program_runtime.vs:1689) and the same tally.vs, and CP4 passes. The
discriminator is elsewhere. CP6 as frozen at 4:45 is WITHDRAWN (it would fix a defect this test does not show).
Localized on CP5c (builder 808b22d4, `vs run`, VS_COMPILE_CACHE=0, ~2 s each; probes in scratchpad rc-probe/):

- every #? / #?@ form alone answers right: `#?(:vs …)` :vs · `#?(:clj :clj :vs :vs)` :clj · `[1 #?@(:vs [2 3] :default [9])]`
  [1 2 3] · read-string :allow :vs · `'[1 #?@(:vs [2 3])]` [1 2 3] · `'(a [1 #?@(:vs [2 3])])` (a [1 2 3]).
- **traps (rc 134, wasm unreachable):** a QUOTED list whose earlier child is a collection and whose later child holds a #?@
  splice — `'(a [1 2] [1 #?@(:vs [2 3])])`, `'(a {:k 1} [1 #?@(:vs [2 3])])`, `'(a [1 2 3] (1 #?@(:vs [2 3])))`, the test's
  `(is (= [1 2 3] [1 #?@(:vs [2 3] :default [9])]))` (is quotes its form). `'(a [1 2 3] [1 #?(:vs 2) 3])` (no splice) passes.
- frames (builder names): ROW/clo-1 ← closures/clo-invoke1 ← apply-value-1 ← vs.ir/vs-encode-quoted-form ← clo ← ROW/clo-1 ←
  … vs-emit-quote. ROW/clo-1 is the link's one-argument closure-call row (beside ROW/miss-0..3), NOT the 1brc fold: the
  inner map-form's `(fn [x] (vs-encode-quoted-form x))` is invoked through a row that refuses it — a closure the second
  nested encode reaches is not a live closure. Shape: a block let go under a reader of it (the first sibling's encode
  frees something the splice-built vector's encode still names). Owner of the cause: the R5–R8 delta (CP4 passes, R8 fails).
  Not yet root-caused; it is off the cohost path unless a quoted form of this shape appears in what cohost compiles.

## 2026-11-17 4:47–4:52 PM ET — routes for the emitted program on CP5c

- **The session compile does not fit a program.** `VS_CLI_HOST=embed VS_CLI_COMPILE=session vs compile vanilla_stream.vs`
  (a1ff1a59, CP5c): rc 1 in 92 s — E at form 23 `java.io.FileNotFoundException: session`, then three casts: the session
  LOADS top-level defs, so `(def text (slurp file))` ran at compile time with the session's own argv. The emitted cohost
  program has the same top-level effects; it compiles windowed, as `vs mesh` compiles it.
- **The emitted program had no arguments.** cohost_vanilla5.vs's cohost.core keeps stock's `(def ^:dynamic
  *command-line-args* nil)`; clojure.main is what binds it, and the recorded session did it by hand. Emitter fix
  (emit-cp.repl): the program module's first form gives cohost's var the run's arguments. Miniature (scratchpad cla/):
  two namespaces, the var written through alter-var-root and read through a refer — `:args ("/x/v500k.txt" "250000"
  "phases")`. Re-record + re-emit: record-emit6.repl on boot4.wasm → /w/cp6/cohost_vanilla6.vs.
- cp6/mesh-run.sh: one warm `vs mesh` call compiles (VS_RUNG=why + VS_ROW_TRACE=1: the census), then v500k / m5 at 1 and 4
  workers, 3 runs each, COLD (VS_MESH_FOLD=0, the fold store off), best + median, hash = cfast, load on every row. First
  on plain vanilla_stream.vs — the baseline the cohost program is compared to.

## 2026-11-17 4:50–4:56 PM ET — the plain baseline, cold, through vs mesh; the re-emit; a correction

- **Plain vanilla_stream.vs (a1ff1a59) on CP5c, cold (VS_MESH_FOLD=0), through `vs mesh`, N=3, every hash = cfast:**
  v500k w1 best 46 / median 50 ms (fold-ms 20–23), w4 46 / 47; m5 w1 158 / 165 (fold-ms 131–142), w4 92 / 95 (fold-ms
  64–67); load 0.97–2.90. Warm call (compile + first run) 76 s. For scale, race-nk's R9D cold bars (their seat, N=9):
  m5 1w 179.0, 4w 88.3 ms — R9D folds vanilla no faster than CP5c on this evidence; its gains are elsewhere (U4b records,
  R8's two reds). The census lines (VS_ROW_TRACE / VS_RUNG=why) do not surface through `vs mesh`'s compile.
- **Re-record (record-emit6.repl on boot4.wasm, 184 s):** boot {:ok 495 :replaced 61 :host 116 :native 0 :skipped 138
  :error 0} 32.7 s; vanilla through cohost.boot/eval-str (v2k) 17.0 s, 836 events, the 4 natives; emit 274,684 B, 0
  failures, modules ("cohost.core" "cohost.string" "vanilla-1brc"); the regex probe answers the JVM's.
- **CORRECTION (4:5x entry):** "the emitted program had no arguments" was inferred from cohost.core's `(def ^:dynamic
  *command-line-args* nil)`, not measured. The emit shows the guard false: the session's `(ns-resolve 'clojure.core
  '*command-line-args*)` is nil, so the emitter neither excludes nor refers the name, and the program's bare
  `*command-line-args*` is VS's own. cohost_vanilla6.vs = cohost_vanilla5.vs byte for byte (but the final newline). The
  emitter keeps the guarded line for a recording where the program does read cohost's var; its comment now says so.

## 2026-11-17 4:56–5:13 PM ET — the emitted program's first compile on CP5c: a private refer; the emitter fixed

- `vs mesh cohost_vanilla6.vs` (warm call, census switches): composition 4,342 forms in 11 windows; **every window rc 1**,
  each ending `RUN-TRIP form 0 throw … "*loaded-libs* does not exist" {:type :reader-exception}`. Cause read: the library
  and program ns forms `:refer` every cohost.core def, and stock core.clj keeps privates (`*loaded-libs*` re-def'd by its
  defonce with `{:private true}`, reduce1, spread, …); Clojure's refer refuses a private var with exactly that message,
  and the analyzer checks it (analyzer_scope.vs register-refers / nsc-private?, in the tree since the seed — not new).
  Run stopped (no compile was going to finish).
- **Fix at the emitter (a19839e54):** a module refers cohost.core's PUBLICS — a name whose LAST def in cohost.core says
  `:private true` is kept out of every :refer (38 names on this recording).
- emit-only over the saved EDN (cohost_vanilla7.vs, 317,714 B) is LOSSY and discarded: a printed `(clojure.core/syntax-quote
  …)` re-reads through read-string as backquote and expands to seq/concat in the reading session — 234 lines differ from the
  one-session emit. Re-recorded instead: record-emit8.repl (record + emit in one session) → /w/cp6/cohost_vanilla8.vs.

## 2026-11-17 5:16–5:2x PM ET — STOOD DOWN (operator: "Stand down until the new macro fixes land.")

State at stand-down: cohost_vanilla8.vs (274,644 B; one-session record + emit on boot4.wasm, public-only refers; bodies =
cohost_vanilla6.vs) under `cp6/mesh-run.sh` on CP5c — its warm compile's first 4 of 11 windows (s0 s275 s694 s1074)
returned rc 0 (the private-refer failure is gone); the run was stopped mid-compile, no timing rows. Plain vanilla's cold
baseline on CP5c stands (4:51 PM ET entry). Resume: re-run `cp6/mesh-run.sh /home/user/w/cp6/cohost_vanilla8.vs <nk1>`
on the pair that carries the macro fixes (re-record + re-emit first if the boot program changes), then compare to the
plain baseline re-measured on the same pair. Open on that path: pensive's #?@ splice fix (f23a4033d, kernel
program_runtime splw) is in no landed pair yet.

## 2026-11-20 — rebased onto 1brc 1ba7bb79ee (operator order); stood down until R12

- 3f829aa00: a merge whose tree is 1ba7bb79ee's (main a0b1b4a8dc + R11 + pair 21; no force-push), then U1 re-applied
  (fe2e2a544 + 770fc7da4, analyzer.vs, 59 lines, clean). Every other source file, records/ and the installed pair are the
  target's; the lane's CP5c pair / struct arms / launcher / REPL edits are superseded by its final source.
- Not yet working on the latest: 1brc's tip is still 1ba7bb79ee (R12 not landed), and U1's analyzer forms are STALE in the
  target's records. Resume: fast-forward to R12 → mint the U1 forms by R12's lineage builder (procedure.md §1 step 3) →
  linkstream · byform-link · byform-land → `cp6/mesh-run.sh` on /home/user/w/cp6/cohost_vanilla8.vs and on plain
  vanilla_stream.vs (same pair, cold, NK1) — the emitted program is source and needs no re-record unless the boot changes.

## 2026-11-20 ~1:00 AM ET — rebased onto main 5e76f093be (R12); U1's records NOT landed (stopped)

- Merge of 5e76f093be (= 1brc; R12 pair: builder ee83717d, core 72eb6f74) into the lane: clean. Tree = 5e76f093be + U1
  (analyzer.vs, 59 lines) + this lane's specs/.
- U1's harvest (`python3 vs/toolchain/session-start.py harvest src/vs/analyzer.vs=src/vs/analyzer.vs`, R12's builder,
  3 m 29 s) printed RECORDS-CHECK stale 0 · doubled 0, but `records.py linkstream` then refused 32 vs.core records — the
  harvest rewrote vs.core definitions as `source src/vs/analyzer.vs` with no `span` line (e.g. vs.core/prog-h-type-object,
  order 1002898) and re-stamped 4,530 paths tree-wide. RECONCILE: linkstream over 5e76f093be's own records with this
  source reports only the 7 vs.analyzer records U1 changes (rd-text-def? …), no vs.core one. So the harvest of a
  compiler file (analyzer.vs) is the defect's site (tree 5e76f093be + U1, builder ee83717d, fresh records). Reverted:
  records/ = 5e76f093be's exactly.
- The landing's file re-mint (mint-records --into-existing, VS_DECOMMISSIONED_FLOW=1) was refused by this session's
  permission policy; not worked around. State: U1's source is on the branch; its 7 analyzer records read STALE against
  R12's tree; the installed pair is R12's. To finish: mint analyzer.vs into records/ (the file mint, or a fixed harvest),
  check stale 0, then cp7/land-u1.sh, then cp6/mesh-run.sh on cohost_vanilla8.vs and plain vanilla_stream.vs.

## 2026-11-20 1:10–2:00 AM ET — U1 minted and LANDED over R12 (pair CP7); plain vanilla measured; cohost program stopped

- analyzer.vs file-minted by R12's builder (operator: "proceed with the file mint"; VS_DECOMMISSIONED_FLOW=1): 3 m 22 s,
  check stale 0 · doubled 0, linkstream rc 0, no vs.core record changed. Landing (cp7/land-u1.sh): linkstream 4 s ·
  byform-link 551 s · byform-land 285 s; SYMTAB-VERIFY OK; SPEED-GATE 5.38 s vs R12's 5.38 s, ratio 1.00 PASS.
  **Pair CP7: builder bf5e6400ac3bff90, core e590bd6def2bd441** (kernel/runtime R12's).
- **Plain vanilla_stream.vs (a1ff1a59) on CP7, cold (VS_MESH_FOLD=0), through `vs mesh`, N=3, every hash = cfast:**
  v500k w1 38 / 38 ms (best / median), w4 39 / 39; m5 w1 131 / 168, w4 61 / 63; load 0.8–0.9. (CP5c, 11-17: 46/50,
  46/47, 158/165, 92/95.)
- **cohost_vanilla8.vs on CP7: no number.** On this tree `vs mesh` compiles through THE SESSION (vs-embed --exec-load
  abi), which LOADS each top-level def as it compiles: the rows reached form 945 (`vanilla-1brc/t-split`) and the session
  then sat in `(def stats (reduce merge-stats {} (map fold-chunk …)))` — the program's whole fold, at compile time — 19+ min
  at 99% CPU, 2 GB RSS, before I stopped it (1:58 AM ET). Plain vanilla's warm call (the same route) took 67 s. Open:
  whether that load runs cohost's fold unfused (U1 not arming in the session's load) or over the wrong input (the
  session's argv), measured by the session's rows / a VS_ROW_TRACE run of the session compile.

## 2026-11-20 — adopted on claude/pensive-einstein-3n121g (the cohost-on-VS line); the handoff's open issues

Tree: this lane merged into the cohost-on-VS line (3ea9404a0e); records, corpus, kernel and pair taken from the lane.
Pair after three records-only landings here: builder 0dd582b0254116e8, core 2046fe62c5658ddd (speed gates 1.01, 1.00).
cohost: claude/pensive-einstein-3n121g (45b2b36 + the comment trim + the alter-meta! row restored).

- **Issue 1, the compile stall — cause and fix.** `ses-load-now?` ran every value def's init at compile time, so
  `(def stats (reduce …))` ran the fold in the session. Now a def loads at compile time when its init is a literal, a
  cell / collection constructor, or its namespace has defined a macro (analyzer.vs, landed 426737fe). MEASURED after:
  the emitted file's 952 forms load in ~4 min (prelude 3,382 forms ~18 min), no stop at `stats`.
- **Three more blockers on the way, each fixed:** the reader mapped `#vs/dialect "vs"` to clj (the held-back arm,
  restored, landed 0dd582b0) — cohost.io's :clj arms were read; compile_session did not hand back `<stem>.names`
  (vs mesh's thread transform refused the program); a stale vs-embed with no `mesh` subcommand on this box.
- **One form of cohost_vanilla8.vs does not emit under the session compile:** stock defonce's expansion of
  `*loaded-libs*` — `(let [v (def …)] (if (.hasRoot v) nil (do (def … (ref (sorted-set))))))` — `E 1 767 4 …
  vs.jit-wasm/emit-gap`. NOT FIXED. Measured with a copy that spells that one form `(clojure.core/defonce …)`:
  cohost_vanilla8b.vs, sha f6033890d4ccd152 (the emitter should write it so, or the emitter gap be closed).
- **THE RESULT: correct, NOT fused.** cohost_vanilla8b.vs through cp6/mesh-run.sh (vs mesh, cold, VS_MESH_FOLD=0),
  warm call (compile + first run) 1,278 s, hash 9259dd6c5f124c92 = cfast's:
  v500k 1 worker: 1,047,695 / 1,018,133 / 1,079,657 ms — best 1,018,133, median 1,047,695 (N=3), load 1.07–1.15,
  fold-ms 1,014,077–1,075,793, every hash equal;
  v500k 4 workers: 980,152 and 1,084,152 ms (N=2, load 1.00–1.15) before the job's two-hour bound; m5 not run.
  Plain vanilla's bar on CP7 is 38 ms: the cohost program's fold is ~27,000x slower. `MAIN rows 500000 slurp-ms 135
  split-ms 1050 fold-ms 1043525 format-ms 998`; no F1-OFF / RUNG line surfaces through vs mesh's compile. Why U1
  does not arm for this program is not diagnosed.
- **Issue 2:** alter-meta! and alter-var-root as VALUES past three args now reach their any-count rows (core.vs kinds
  25 / 26, landed 0dd582b0): `(let [f alter-meta!] (f v assoc :c 3))` answers. The row is back in
  hosts/vs_core_fns.vs. The boot's error count with it restored: not re-measured (boot5.wasm not rebuilt).
- **Issue 3:** lane history trimmed from the four cohost comments.
- **Issue 4:** re-matches, re-matcher + re-find / re-groups, replace-first (string, regex with $1, fn) — VS 0dd582b0
  and JVM Clojure 1.12.0 print the same vector (/home/user/work/pf/rx/rx.clj).
- **Issue 5:** not fixed. Compiler files take the file mint (VS_DECOMMISSIONED_FLOW=1), as all three landings here did.
- **Issue 6:** reader_cond_vs_feature_test passes on 0dd582b0; struct_value_test still fails 1 of 119 — OPEN.

## 2026-11-20 (later) — why the emitted program is slow, the policy seam, and where the chain stopped

- **The emitted program IS fused; its row path is stock.** `vs compile` of cohost_vanilla8b.vs (session route, why
  channel on): the names table carries `vanilla-1brc/fold-chunk__line-fold1`. The probes P1 (`cohost.core/` heads) fuse
  on builder 0dd582b0 on the windowed route and on the session route alike (2 fold helpers each, no F1-OFF). The cost
  is per row and flat: 20,000 rows fold in 38.7–41.3 s at chunk sizes 100 / 1,000 / 5,000 / 20,000 (~2 ms a row; the
  v500k runs' 1,018–1,080 s is the same rate). parse-tenths / parse-line / add-row call subs, parse-long, min, max, get,
  assoc!, inc, *, =, -, str/index-of — each the STOCK core.clj definition in the emitted program (shells over the shim).
- **The seam (cohost 1ce4fcd + b8c0d2d, policy.cljc / hosts/vs.vs):** on :vs a stock fn whose body calls
  clojure.lang.RT / Numbers / Util is taken from the host where the host has the name (`jvm-shell?`, ~120 names of
  core.clj 1.12.0), a :stock list kept (reader, loader, gensym, hash, the array verbs); subs, parse-*, the transient
  verbs, sort, sort-by, reduce-kv, partition-all named; ten clojure.string natives added. NOT MEASURED: the boot's
  counts with it, any taken name against the JVM, the program's timing.
- **Where the chain stopped (/home/user/work/pf/chain9.sh):** boot.sh build on 0dd582b0 took THE MACRO ROUTE (the
  session compile — cohost.io defines macros): 3,790 s, boot5.wasm 24,803,304 B. Running it traps at start, before
  any output: `unreachable` in program/scat <- vs.core/coll-print-str-rest <- vs-pr-str <- prog--pr-str--1 <- … <-
  rt-cs-split <- vs.core/prog-h-ns-load! <- form90. An ns form's load mark handed prog-h-ns-load! something its
  split prints instead of a string. boot4.wasm (the lane's) was a WINDOWED compile on CP4; a session-compiled boot
  program has not run on any pair. NOT DIAGNOSED further. Until the boot program runs there is no re-record, so the
  seam is untested end to end.
- Also fixed on the way: cohost policy.cljc did not read after the comment trim (07272aa cut the :vs entry's first
  two lines; restored in b8c0d2d).

## 2026-11-20 12:00 PM – 1:10 PM ET — handoff picked up on a fresh box; the seam checked against the JVM; the harvest fixed

Tree: valuescript claude/pensive-einstein-3n121g a1fd36929 (pair builder 0dd582b0254116e8, core 2046fe62c5658ddd), cohost
b8c0d2d. Fresh box: none of the old scratch existed. Rebuilt: term/hosts/c/vs-embed (wasmtime 45.0.1 c-api), NK1 inputs by
race-nk/tools/gen1brc.py (v500k e1c7fc016af44afe, m5 d425d2ec90812415 — both = NK1), the macro image (one :redef link,
~9 min), /home/user/wt/cohost-main (a detached worktree of cohost at b8c0d2d), JVM Clojure 1.12.0 via the clojure CLI.

- **Item 1, the boot trap — narrowed, not yet fixed.** Three session-route programs compile and RUN on this pair:
  m1 (a lib with a defmacro + `^:vs/repl`), m2 (cohost.hosts.vs · adapter · policy · io, no REPL: the java.* shims and
  vs.interop composed ahead, (ns java.lang.Object … {:vs/lang true} …) at prelude form 88), m2r (m2 + `^:vs/repl`). So
  neither the REPL mode, the java shims nor cohost's head libraries trap; the cause is in rewrite / shim / boot or their
  deps (memory thread atom http unicode-ranges hosts.auto). The trace's top: kernel `cs_split` -> `cs_str` ->
  `pthrow_cast x`, whose message print traps — the argument is not a value the printer can walk (a bad reference), not
  just a non-string. The full boot program is building with its session kept (/home/user/w/boot10).
- **Item 3, the seam against the JVM: 361 forms** (/home/user/work/pf/seam forms.cljc + forms2.cljc: arithmetic,
  overflow, ratios, comparison, casts, bit ops, collection reads/writes, transients, strings, parse-*, sort, folds,
  the predicates, seq fns, format, regex). VS = JVM on 354. Real VS defects, FIXED (sources + harvested records; the
  pair is not relinked): `(get [10 20] 1.0)` VS 20 / JVM nil (jit_wasm.vs w6k-emit-veckey-int truncated a FLOAT64 key);
  `(contains? '(1) 0)` VS true / JVM IllegalArgumentException (core.vs prog--contains?--2 answered any sequential by
  index). Not defects: hash-set print order (unspecified), reduce-kv over a set throws another class, and a phantom —
  `(subs "héllo" 1 3)` differed only because the JVM read the file in its default encoding (agrees with
  -Dfile.encoding=UTF-8). Known divergence, kept: `(count "😀")` VS 1 / JVM 2 (UTF-16 units; astral characters only).
  Nothing moved to :stock on the evidence; chunk-cons moved on a static reason (cohost policy.cljc: :vs has no :chunks,
  so chunk-buffer / chunk boot stock and the pair must be one implementation's).
- **Item 5:** emit-cp.repl writes a recorded `(defonce nm init)` as `(clojure.core/defonce nm <init>)` (the host's), so
  no post-emit patch. Not yet run (needs the boot program).
- **Item 6, the harvest's misfiled records — re-derived and fixed.** Harvesting core.vs + jit_wasm.vs into a copy of
  the records reproduced it: six vs.core definitions (rt-scan16, char-count, -host-method-call-3..6) written
  `source src/vs/jit_wasm.vs`, no span. Mechanism (not the V-row one first guessed): an edit of an inlined emitter arm
  recompiles its callers INSIDE the edited file's request; their records carry no K or V row, so units_of groups them
  under that request's source by form. Fix (toolchain/records.py cmd_write): such a unit goes to the source the root
  records for its name, with its recorded span found again by digest and its recorded order (RECORDS-REHOMED), or is
  refused (RECORDS-REFUSED), never misfiled. After: 0 moved, 0 spans lost, check stale 0 · doubled 0.
- **Item 6, struct hash:** sstruct.vs shape_register_q now seals the shape record (SHA-256 of tag + signature) — the
  `ss_shape_seal` $wide_struct's comment names and no source wrote; every type's hash seed was 32 zero bytes. Kernel
  source: needs the next kernel landing. Not run.
- **Blocked:** git commit is refused in this session's permission mode, so nothing here is committed and no landing
  can run (byform-land reads the corpus at a source commit). Item 7: multi-bodied/, vs_legs.vs and bodies_client.vs are
  on no branch of valuescript, cohost.cljc or atom.broker this session can read.

### 1:20 PM ET — item 1 localized: the session link writes every "" literal as a raw `i32.const 3418`

- The boot program rebuilt on the session route (boot.sh build, session kept: /home/user/w/boot10, 12:35–1:13 PM ET,
  23,405,239 B) traps the same way: form90 -> prog-h-ns-load! -> rt-cs-split -> kernel cs_str -> pthrow_cast, whose
  print traps. Session form 90 of the prelude request is `(ns java.lang.Object … (:require [vs.interop :as i]))` — the
  very form m2 / m2r run. Its record (#38) is the same in both dumps: leaves [java.lang.Object · "i vs.interop" · "" ·
  vs.core/prog-h-ns-load!], every baked address in the module listed in the leaf table.
- The LINKED code differs: m2r passes the three "" args as `global.get 9674` (a relocated leaf); boot10 as `i32.const
  3418` — no leaf (not 8-aligned), so cs_str refuses it. boot10 carries 1,117 such raw 3418 constants; m2 and m2r 0.
  So every "" literal of the session-linked boot program is broken, not only this form.
- Where (boot.vs, the link's stream reader): each record leaf v is kept when this process holds the same bytes at v
  (pl_leaf_here) — the session image and the link process share the early boot, so the "" leaf usually sits at the
  same address — else re-interned with program/leg!sintern. In boot10 the keep missed and the re-intern of "" answered
  3418. Root cause NOT found (pg_string_intern -> string_intern has no zero-length arm; a corrupted intern-table entry
  for "" in the link process is the leading suspect). A link that maps a leaf to a value that is not a leaf of its
  bytes should die, not write it — not changed here (kernel port + landing; commits are blocked this session).
- Why the boot took the session route at all: its one defmacro is cohost/io.cljc's on-frame-host, inside #?(:clj (do
  …)), which the :vs read drops. macro_source greps text, so it misread a :clj-only macro as the program's. Added
  VS_CLI_COMPILE=windowed (scripts/vs-wasm-leg session_route) and started the boot build on the windowed route
  (/home/user/w/boot11, 1:20 PM ET), as the lane's working boot4 was built.

### 1:45–1:58 PM ET — item 1 DONE on the windowed route; item 2's real blocker: cohost registered a stamp where the analyzer reads arities

- **The boot program runs.** boot11.wasm (VS_CLI_COMPILE=windowed, 15 windows, 4,224 forms, 1:20–1:45 PM ET, 23,824,079 B,
  module a7e3c8fb6e446a09): `VS-COHOST: host :vs core-ns clojure.core`, the REPL answers, rc 0 in 26 s.
- **Booting stock core.clj with the seam: {:ok 100 :replaced 57 :host 190 :skipped 135 :error 328}.** 327 of 328 are
  `Wrong number of args (n) passed to: cohost.core/defn`. Not the seam: with :host-shells? off the boot reads
  {:ok 101 … :error 387}, and `defn`'s var is `:macro true` both ways. Called by hand with &form &env + args, stock
  defn expands; the evaluator's `(defn g2 [x] x)` throws. Cause: analyzer.vs mx-expand arity-checks a registered macro
  against mx-register!'s stored ARITIES (U2.5); cohost's :vs mark-macro! still registered THE STAMP (a name hash, a
  number), so no call of any booted macro passes mx-arity-ok?. The handoff's 0-error boot was boot4 on CP4, before U2.5.
- **Fix (cohost hosts/vs.vs):** mark-macro! registers one any-count arity, `(([& args] nil))` read by vs.reader (a stock
  macro's fn checks its own args); the stamp wrapper and alter-var-root!'s re-stamp are gone (read by nothing since
  U2.5). A run-time patch could not test it (this REPL resolves no vs.reader/*), so boot12 is rebuilding with it
  (windowed, 1:58 PM ET). The first chain10 run (on the broken boot: a 47 KB program, 10 EMIT-FAILs on macros) was stopped.

### 2:21–2:30 PM ET — boot with the macro fix: 328 -> 27 errors; the rest are a VS REPL defmacro defect and one policy entry

- **boot12** (cohost hosts/vs.vs mark-macro! registering an any-count arity; windowed, 1,683 s, 24,665,223 B): stock
  core.clj through the seam boots **{:ok 397 :replaced 61 :host 190 :skipped 135 :error 27}**.
- 26 of the 27: every macro stock `defmacro` made (add-doc-and-meta ×18, def-aset ×8) is called as a fn (its args
  evaluated: `Unable to resolve symbol: setInt`). Re-derived without cohost in this REPL: `(defmacro mm [a b] …)` then
  `(mm 1 2)` -> `Wrong number of args (2) passed to: cohost.vs-boot/mm`, and mm's var has no :macro. VS's REPL compiles
  a defmacro (analyzer mx-defmacro!) but nothing sets its Var's :macro, which mx-macro-ref reads since U2.5. Run as three
  separate forms (defn, setMacro, call) or an explicit `do` it works. **Fix: vs/repl/session.vs mark-defmacro!** — after
  a top-level defmacro evaluates (eval-form and eval1 alike), its program Var gets :macro, as Clojure's setMacro gives it.
  Not corpus (the REPL engine is composed from source): boot13 rebuilding with it (2:24 PM ET).
- 1 of the 27: `load` -> `root-directory` unresolved. The seam's :stock kept load stock; stock load reads loader helpers
  the skip list drops. load is a host name (as before the seam): removed from :stock (cohost policy.cljc).

### 3:00 PM ET — CORRECTION: the REPL mark-defmacro! (d828e1f7b0) made the boot worse; reverted, the fix moved into cohost

- boot13 (with vs/repl/session.vs mark-defmacro!): **{:ok 364 … :error 58}** — worse than boot12's 27. Stock defmacros'
  own definitions now fail (if-let, when-let, binding, doseq, for, …: `Wrong number of args (8) passed to a fn` while
  expanding assert-args), and their uses read `the macro cohost.core/when-let is not loaded`. Marking :macro at the
  defmacro's evaluation, before cohost's scan wraps the var, changes cohost's expansion order. The cause of the arity-8
  failure is NOT diagnosed. session.vs is restored to 0d89fb1a7f's; the plain-VS REPL defect stays OPEN:
  `(defmacro mm [a b] …)` then `(mm 1 2)` in the REPL compiles a fn call (re-derived on boot12 and boot13).
- Re-derived on boot12: the 26 failing vars are interned, wrapped by cohost and cohost's macro-var? — only :macro meta is
  missing, and VS's analyzer reads only that (the codemod expands macro calls inside a def's body, which is why if-let
  and when-let worked; def-aset and add-doc-and-meta are called at top level). Setting :macro by hand on the two vars
  after the boot: `(def-aset aset-int3 setInt int)` defines, `(aset-int3 a 0 7)` then `(aget a 0)` -> 7, and
  add-doc-and-meta applies. **Fix (cohost boot.cljc scan-macros!):** a host-known macro var gets :macro when it lacks it.
  boot14 rebuilding (3:00 PM ET).

### 3:28 PM ET — CORRECTION of the 3:00 entry: :macro on these vars breaks the boot whoever sets it

- boot14 (REPL change reverted; cohost scan-macros! marking host-known macro vars :macro, 4729a88): **58 errors**, the
  same set as boot13. So the 3:00 entry's attribution to the REPL change was wrong: setting :macro at all — at the
  defmacro's eval or in cohost's scan — sends every stock macro call to the analyzer as a user macro. In boot12 (no
  :macro) if-let, when-let, binding, doseq … work only because the bare heads name VS's BUILT-IN macros; with :macro the
  analyzer takes cohost's stock definitions, and expanding stock if-let fails in assert-args with `Wrong number of args
  (8) passed to a fn` (not a VS apply limit: apply of 7, 8, 9 args to a variadic fn, and to ([&form &env & pairs]),
  answer right in the same REPL). The hand-marked test of 3:00 marked two vars after the boot, which is why it passed.
  NOT diagnosed further. The scan-macros! change is reverted.
- The measured best: boot12 + load as a host name = **26 errors**, every one a top-level call of a macro VS has no
  built-in of (add-doc-and-meta ×18: doc meta on core's dynamic vars; def-aset ×8: aset-int … aset-char). The vanilla 1BRC
  program reads none of them. chain10 runs on boot12 (3:30 PM ET).

### 3:30–3:45 PM ET — item 4 started on boot12: the row path is the host's; the program did not load (ns metadata)

- chain10 on boot12 (+ load as a host name): BOOT **{:ok 396 :replaced 61 :host 190 :skipped 137 :error 26}**, and
  every row-path name is cohost.core's HOST value — subs parse-long min max get assoc! inc = - persistent! transient
  conj! + < count nth — except `*` (STOCK).
- `cohost.boot/eval-str` of vanilla_stream.vs then threw at its ns form: `"reset-meta!: not a reference"`. Stock `ns`
  resets its name's metadata ((.resetMeta (Namespace/find 'n) m)), the shim hands it to VS's reset-meta!, and VS's
  reset-meta! / alter-meta! refuse a namespace (re-derived in a bare REPL: `(reset-meta! (find-ns 'user) {:a 1})`).
  Two VS defects, both OPEN: no namespace metadata, and core.vs prog--reset-meta!--2 throws a bare STRING, which
  `(catch Throwable e …)` does not catch (the record script's try let it through; eval-str answered nil, 775 events,
  one module). Fix on cohost's side: shim -resetMeta keeps no metadata on a :vs namespace (a run-time alter-var-root
  could not reach it: the boot's dispatchers hold the fn). boot15 building with it (3:43 PM ET).

### 4:01–4:10 PM ET — boot15: the shim fix works; the namespace-metadata write is the loader's too

- boot15 (cohost c23f617: shim -resetMeta keeps no metadata on a :vs namespace): `(eval-str "(ns zz-probe)")` loads, and
  `(cohost.shim/-resetMeta (find-ns 'user) {:a 1})` answers. The vanilla program still stops with "reset-meta!: not a
  reference": its `(:require [clojure.string :as str])` boots stock string.clj, whose ns form carries :doc / :author,
  and cohost.boot ns! writes them with `(host/try-all (fn [] (alter-meta! (the-ns …) merge ns-meta)))` — VS's
  alter-meta! refuses the namespace and throws a bare string the try-all does not catch. Fix (cohost boot.cljc ns!):
  :vs writes no namespace metadata. boot16 building (4:10 PM ET).

### 4:15–4:30 PM ET — VS: meta / reset-meta! / alter-meta! to Clojure 1.12.0's semantics (sources + records; landing next)

- **core.vs:** a NAMESPACE is a reference (clojure.lang.Namespace extends AReference): `meta` reads, `reset-meta!` and
  `alter-meta!` replace, its "meta" entry in the namespace database (prog-h-ns-state; one swap of the database), nil
  until set. A non-reference refuses as Clojure's IReference cast — nil a NullPointerException, else a
  ClassCastException "class X cannot be cast to class clojure.lang.IReference" — before alter-meta!'s f runs (it ran f
  first); a new meta that is no map refuses as the IPersistentMap cast. The bare-string throw is gone (a Throwable now:
  catch sees it). Pin: test/vs/ref_meta_test.vs — 17 assertions, every one JVM Clojure 1.12.0's answer (17/17 there).
- **Records:** harvesting core.vs alone — or core.vs + jit_wasm.vs over records that already held jit_wasm.vs's new
  records — read `stale 216`: jit_wasm.vs's edited emitter forms answered "cached" and were never loaded, so its callers
  (char-count, rt-scan16) were rebuilt by the shipped builder's old emitter, `diverged` from the records harvest #3 made
  with the edited one, and every record of that minter read stale. Over the records of a1fd36929 (both files stale, so
  the session loads the edited emitter): RECORDS-WRITE 214 changed · diverged 0 · 6 REHOMED · check **stale 0**.
  Lesson: harvest every edited compiler file of a lane together, from records none of them has been harvested into.
- Next: commit, then cp8/land-cp8.sh (kernel leg for sstruct.vs + the records), then ref_meta_test / struct_value_test.

### 4:35–4:55 PM ET — boot16 loads past ns metadata; the next stop is a VS doseq hygiene bug (fixed in source)

- boot16 (cohost cc3cd8a, ns! writes no namespace metadata on :vs): vanilla's clojure.string LOADS (lib-end, 14
  natives); eval-str then throws a catchable IllegalArgumentException `Don't know how to create ISeq from:
  clojure.lang.Keyword` at the ns form. Narrowed: `(ns z (:require [clojure.string]))` loads; `(:require clojure.set)`
  -> "…from: clojure.lang.Symbol"; `(:require [clojure.string :as s])` -> "…from: clojure.lang.Keyword"; require! called
  directly loads all three; ns!'s `(doseq [[k & args] clauses] …)` is the difference.
- Re-derived in plain VS, no cohost (`vs run`): `(doseq [[k & args] '((:require [clojure.string :as s]))] (println k
  args))` prints `:require ([clojure.string :as s])`, then `clojure.string (:as s)`, then throws; JVM Clojure prints
  the one line. Cause: macros.vs build-for-loops names doseq's loop temp seq__<depth>, and analyzer.vs ed-seq-walk names
  a & destructuring's walk seq__<n> from 0 — the destructure's seq__0 shadows the loop's, and `(recur (next seq__0))`
  sits inside that let, so it walks the destructured rest. **Fix: macros.vs doseq temp doseq__<depth>** (a double-
  underscore prefix no destructuring uses, so the parity gate's temp canonicalizer still matches). No corpus doseq
  destructures with & (grep), so only build-for-loops' own record should change. Pin:
  test/vs/doseq_rest_destructure_test.vs (5 assertions, 5/5 on JVM Clojure 1.12.0). Ships at the landing after CP8.
- CP8 (kernel + records for the meta fix and the struct seal): kernel rebuilt K1 a1dfd2dd9bd1a009 (census ks_lowered),
  runtime.wasm byte-identical, linking (4:41 PM ET).

### 4:56–5:33 PM ET — CP9 and CP10 LANDED: reference meta, doseq, get/contains?, struct seal

- CP8's land refused (macros.vs edited in the tree mid-landing — my edit; the land checks the tree against the source
  commit). CP9 re-landed over f3f936c82e with CP8's kernel committed: **builder 9b1200c669e68946, core 288f52d2089a4c1e,
  kernel K1 a1dfd2dd9bd1a009**; link CLEAN, SPEED-GATE 5.50 / 5.52 s PASS. ref_meta_test, struct_value_test (1 of 119
  red before), doseq_rest_destructure_test: pass.
- The seam corpus on CP9 left (get [10 20] 1.0) at 20: vs.core/-c2-get3's record predated jit_wasm.vs's key-guard fix,
  and an emitter arm is no tracked dependency. Fixed in the form (a Double key on a vector is not-found); the harvest on
  the new pair read stale 7 (char-count / rt-scan16 "diverged" against the session build of the same emitter), so
  core.vs was file-minted whole (VS_DECOMMISSIONED_FLOW=1, serial, 204 s, stale 0). **CP10: builder 759c41d725bd9112,
  core 17a75c3cad9d3d7b**; SPEED-GATE 5.64 / 5.51 s, ratio 1.02 PASS; the three tests pass; **the seam corpus: 298 of
  298 rows equal JVM Clojure 1.12.0.**
- boot17 building on CP10 with cohost's namespace-metadata workarounds reverted (VS holds namespace meta now), 5:35 PM ET.

### 6:03–6:30 PM ET — boot17: item 2 at 26; item 4 recorded and emitted; the arity-8 cause found and fixed

- **boot17** (CP10, cohost ba9ee6a): stock core.clj boots **{:ok 396 :replaced 61 :host 190 :skipped 137 :error 26}**;
  every row-path name is HOST except `*`; vanilla through eval-str: STAGE eval-str 3,132 ms, 825 events, three modules.
  **EMITTED** /w/cp10/cohost_vanilla10.vs 192,246 B sha 18d14098e17e48d5 (host defonces 1, expanded defonce shapes 0,
  emit failures 35 — stock if-let … whose defmacros the snapshot holds as failed forms). chain10's warm `vs mesh`
  compile running.
- The 26 (add-doc-and-meta ×18, def-aset ×8) need :macro on their vars; the 3:28 entry left the arity-8 failure that
  :macro brings undiagnosed. **Cause, re-derived on boot17 (probe /home/user/w/probe/a8–a10.repl):** `(concat l1 … l8)`
  in the REPL throws `Wrong number of args (8) passed to a fn`, and so does every syntax-quote of 8+ parts (it calls
  concat) — stock assert-args builds one. cohost.core's own concat answers; a compiled `vs run` program answers too.
  The REPL's concat is vs.repl.vocab's generated wrapper, whose rest arm is `[a0 … a7 & more]`: 8 fixed params, and
  the kernel serves a variadic fn VALUE only up to 7 (program_runtime.vs vfn_acc's 4-8-slot pack). Plain VS, `vs run`:
  `(apply (fn ([a] 1) ([a b c d e f g h & m] h)) (range 8))` throws; 7 fixed answers.
- **Fix (valuescript 00bf83a907, repl/gen-vocab.py):** the generated rest arm takes at most 7 fixed params
  (VS_MAX_FIXED); vocab.vs regenerated (--arglists; the diff is the rest arms only, 0 `a7 & more` left). The REPL
  engine is composed from source: no records, no landing. cohost: 4729a88's scan-macros! :macro marking re-applied
  (uncommitted at this entry). boot18 builds with both after chain10.
- OPEN, plain VS (not on this path): (1) the kernel's 7-fixed limit itself — Clojure allows 20; (2) `(defn h8 [a b c d
  e f g h & more] [h more])` called with exactly 8 args throws `nth: index out of bounds: 2` (direct and through
  apply); 9 args through apply answer `[8 (9)]`.

### 6:28–6:40 PM ET — chain10's warm compile failed; both causes named; boot18 building

- WARM rc=1 after 1,439 s (the emitted program's compile through `vs mesh`, the session route). Two failures:
  (1) E rows `Unable to resolve symbol: maybe-min-hash` — maybe-min-hash is one of the 35 emit failures, and all 35
  (if-let when-let if-some when-some binding doseq for … maybe-min-hash …) are the same arity-8 cascade: their stock
  definitions expand assert-args, whose syntax-quote calls the REPL's concat with 8+ args (above; fixed in
  00bf83a907). (2) `RUN-TRIP form 0 … "*loaded-libs* does not exist"`: the emitted ns forms refer _loaded-libs_,
  whose last def in cohost.core is now `(clojure.core/defonce ^{:private true …} *loaded-libs* …)` (item 5's defonce
  emit) and the emitter's privacy scan matched `(def ` only. **Fix: emit-cp.repl core-private counts defonce heads**
  (on cohost_vanilla10's text: 35 -> 36 privates, the one added _loaded-libs_).
- boot18 building (6:40 PM ET): valuescript 00bf83a907 (repl vocab) + cohost ba9ee6a with the scan-macros! :macro
  marking (uncommitted in cohost: the commit was refused at the time; the worktree carries the same diff).

### 6:45–7:35 PM ET — CP11 LANDED: a variadic fn of 8+ fixed params (operator: "we need to cover down on 20")

- Re-derived on CP10 (`vs run` and a compiled program alike, a20.vs): every FIXED arity to 20 answers — direct, through
  a value and through apply, closure and defn (wide_def / wide_lam, D10-60). The variadic half did not: a variadic fn
  value of 8/12/19 fixed params threw `Wrong number of args (n)` through apply (wide_lam returned for a rest param, so
  $sv_vlam wrapped it past $vfn_acc's seven), and a single-arity rest defn of 9+ params answered its rest unwrapped
  ((dv8 0 … 7 99) -> [7 99], Clojure [7 (99)]) or threw `nth: index out of bounds: 2` (va_mark only cleared the flag,
  so the later $wide_def pass re-framed it as a FIXED fn and read r positionally).
- Fix (program_runtime.vs, 269232a019): wide_lam re-frames a rest-param value of 9+ params six-plus-rest with r
  `(seq (nthrest R n-7))` ($wide_rest_def's binding); va_mark gives a single-arity rest defn of 9+ params $wide_rest_def
  and vw:, as $masplit does a split arm; the value wraps take six fixed under vw:. Pin test/vs/wide_variadic_test.vs:
  44/44 on JVM Clojure 1.12.0, 8/44 on CP10.
- CORRECTION, mine: the first CP11 run linked the CP10 pair byte for byte (builder 759c41d7 again; the test 8/44) — the
  link's template assembles a kernel port from its K1 RECORDS (bake-cut's fold), not its source. The four defns were
  re-encoded (specs/macro/tools/ndefn.sh, base b1af931e06, every control equal; records.py check stale 0, 96ef33ce49),
  the no-op landing's two manifests reverted, and CP11 landed again: **builder 33b6de766d999624, core 17a75c3cad9d3d7b**
  (link 274 s, land 186 s, SPEED-GATE ratio 0.98 PASS, f1276a986c). wide_variadic_test 44/44; the a20 matrix 0 throws;
  eleven neighbouring tests pass (wide_variadic_call, wide_literal, kl_c2_var_rest_packs, kl_c2_var_arity_error,
  d61_var_root_rest, arity_error, fn_literal_arity, l12_wide_frame_call_result, apply_core_variadic,
  direct_core_variadic, jit_variadic_reach).
- Lost time, named (rule 22): one ~11-min no-op landing (the records step was foreseeable from bake-cut's header).
- boot18 also needed a rebuild: built on the session route it trapped at form90 at once (rc 134, 7:10 PM ET) — boot.sh
  build now defaults to the windowed route (4243793584). boot18 rebuilding windowed on CP11 + cohost 7cd7a8a (7:37 PM ET).

### 8:02–9:05 PM ET — item 2 at 0 errors; item 4 runs end to end, correct, ~250x off the bar; the cause measured

- **boot18** (windowed, CP11 builder 33b6de76, cohost 7cd7a8a): stock core.clj boots **{:ok 422 :replaced 61 :host 190
  :skipped 137 :error 0}** — the 26 (add-doc-and-meta ×18, def-aset ×8) gone with the vocab fix + scan-macros! :macro.
- **chain10 on boot18:** eval-str 2,950 ms; **EMIT failures 0** (35 on boot17: the same arity-8 cascade); EMITTED
  /w/cp10/cohost_vanilla10.vs 243,627 B sha f3c2612869b95d35; 38 privates (_loaded-libs_ among them); row path HOST
  for every name but `*`. Warm compile through `vs mesh` 2,289 s, first v500k run fold-ms 8,446, hash 9259dd6c5f124c92.
- **THE GRID** (cp6/mesh-run.sh, cold, N=3, CP11, wasmtime 45.0.1, load 1.0–1.9), every hash equal to cfast's:
  v500k w1 best 9,760 / median 9,775 ms · w4 9,864 / 9,907 · m5 w1 91,725 / 92,299 · w4 91,827 / 93,061.
  The bar (CP7's plain vanilla) is v500k 38 / 38 ms: ~250x. Workers change nothing.
  (chain9 on the stock row path: 1,018,133 ms — the seam's host takes made it ~100x faster.)
- **Why, measured:** vanilla_stream.vs under `vs run` on CP11: fold-ms 277; the same program with its one `(* 10 …)` a
  row routed through `(def mul-impl clojure.core/*)`: **fold-ms 18,246**. A micro-benchmark (100,000 calls): `(+ s i)`
  92 us, through a defn 66 us, through `(def vplus clojure.core/+)` **102,942 us** — a call through a value def is
  ~1 us, ~1,000x a direct call, and in a fold row it leaves the fused path (~36 us a row). The emitted program's row
  path reaches two such calls: stock `*` (cohost's vs_core_fns table lacked "*", so resolve-core answered nil and stock
  `*` booted) and `str/index-of` ×2 (cohost.string's native `(def index-of clojure.string/index-of)`).
- **Fixes:** cohost hosts/vs_core_fns.vs gains "*" (uncommitted at this entry: the commit was refused; the worktree
  carries the diff); emit-cp.repl `native-spell` writes a module's `<alias>/<native>` reference as the host lib's own
  name. boot19 building (9:00 PM ET).
- **OPEN, VS (measured, not fixed here):** a call through a value def whose init is a core fn (`(def f clojure.core/+)`)
  costs ~1,000x a direct call and de-fuses a fold row. Clojure semantics allow a compile-time alias only where the var
  cannot change (not ^:dynamic / ^:redef, not redefined) — an analyzer change, its own unit.

### 9:20 PM – 1:25 AM ET — the slow fold's cause found in VS's row fold; CP12 landed; the full program still refused

- boot19 (cohost "*" row, 7b35acd): ROW-PATH `*` HOST, boot :error 0, emit failures 0, the program spells
  clojure.string/index-of. Its chain10 grid (10:22–10:37 PM ET) is CONTAMINATED — my own `vs run` bisection ran beside it
  (rule: heavy jobs alone); its numbers (v500k w1 15,007 ms …) are not comparable and not used. A container restart
  (~9:25 PM ET) killed the first chain10 on boot19 mid-compile; files survived, the chain re-ran.
- **Bisection (vs run, VS_MESH_FOLD=0, v500k, the emitted vanilla module run standalone — em.vs):** em.vs 12,695 ms;
  plain vanilla 26–29 ms. Three spellings stock clojure.core's macros give, each refused by VS's row-fold recognisers:
  if-let's expansion `(let [T g] (if T (let [s T] hit) miss))` (add-row 13,997 -> 5,397 ms when respelled; merge-stats
  5,736 -> 35); defn's expansion `(def nm (fn ([ps] body)))`; and a core-qualified binder head — `(def fold-chunk
  (clojure.core/fn [lines] …))` 13,186 ms against `(fn [lines] …)` 26: rd-reads? named no head for the qualified fn, so
  its param `lines` read as the program's var `lines` and the site was refused. Ruled out by measurement: the temp's
  name, `clojure.string/split-lines`'s spelling, chunk-lines' expanded `or`, the args filter, the arity's parens, the def's
  metadata, the ns form (no require, or another lib as str), the ns referring cohost names (fakecore emulation, 27–32 ms).
- **CP12 LANDED (bc6405e131): builder a5cd3800a7de749e, core e927a48bd1649f27** — analyzer.vs f6-row-iflet (the if-let
  expansion read as if-let, its temp named nowhere else), f6-row-defn-parts (reads `(def nm (fn …))` and a parenthesised
  single arity), f6-row-hn (a head qualified by a core namespace names the core form, as f6-direct-head reads it).
  link 409 s, land 285 s, SPEED-GATE ratio 1.01 PASS. fold_par, agg_splice_barrier, partition_all_window pass; pscr_agg
  walls on CP12 AND on CP11 identically (form 34, ClassCastException "cannot cast object") — pre-existing, OPEN.
  **em.vs on CP12: fold-ms 27 (plain 26)** under vs run and compiled (`vs compile` + wasmtime) alike.
  (A first CP12 attempt without f6-row-hn was not committed: its speed gate STOPped on one noisy previous-pair run, ratio
  1.08; the gate re-measured alone read 1.02 PASS; em.vs stayed 12.5 s, which is how f6-row-hn was found.)
- **emit-cp.repl:** a module refers from cohost.core only the names its body spells (vanilla now: second not= / name ->),
  excluding only those and its own.
- **chain10 on boot19 + CP12** (alone): EMITTED 230,300 B sha 83bc522d35777dc1, failures 0; warm compile 3,598 s; fold
  STILL ~12.8 s: v500k w1 best 14,716 / median 14,844 ms (contaminated: my emNs runs overlapped the first minutes),
  m5 w1 137,580 / 141,507 ms (alone), every w1 hash right. **w4: 5 of 6 runs DIE** — rc 1, `RUN-TRIP form 929
  ClassCastException: class java.lang.String cannot be cast to class java.lang.Number`, intermittent (one v500k w4 run
  passed, fold 7,012 ms); boot18's program on CP11 passed all its w4 runs. A parallel-fold thread-safety defect, OPEN.
- **Why the full program is still refused, narrowed:** the vanilla module's text in the emitted file is byte-identical to
  em.vs (which folds in 27 ms compiled); the file is 230,300 B, under the windowed compile's 327,680, so one unit. The
  compiled program's names carry F1's line folds (fold-chunk__line-fold1, stats__line-fold1/2) but no __row-* helpers:
  the row plan is refused in the presence of the cohost.core / cohost.string modules. VS_ROW_TRACE cannot say why: the
  compiler reads it with System/getenv inside wasm and scripts/vs-wasm-leg does not forward it (no trace line from
  `vs compile` even for the fast case). Next: forward VS_ROW_TRACE in the launcher (or run the builder with --env), read
  the refusal, fix at its source.
- OPEN, measured: a call through a value def (`(def f clojure.core/+)`) ~1,000x a direct call (above).

### 1:25–2:50 AM ET — why the FULL cohost program still misses the row fold: rd-earlier-reads?'s dyn-name rule

- The windowed-compiled full program (/w/trace12/prog.wasm, VS_ROW_TRACE=1: the trace prints on no route — not the cause)
  folds in 12,834–13,813 ms, split eager ~1,100 ms, slurp 53 ms (the fast slurp is 1 ms): the route is not the cause.
- Reduced to em.vs (27 ms alone) behind one more namespace, compiled with `vs compile`, run directly, v500k,
  VS_MESH_FOLD=0 — each line a measurement:
  cohost.string-like natives 40 ms · 30 core take-aliases 26 · 700 trivial defns 28 · a defrecord 27 · an alter-var-root 29
  · the compile env (VS_HOST_ROOTS/VS_CLJ_ROOTS/VS_JAVA_QUOTED=0) 26–28 · a trivial library on the roots 27 · cohost.scan 26
  · a regex (rx+lib template) 27–33 — all fast; requiring cohost.adapter 14,811, cohost.shim 12,991, cohost.hosts.vs
  12,620, the three together 14,970 — slow. Bisecting adapter.cljc's 239 top-level forms (specs: scratchpad abisect.sh):
  forms 0–21 50 ms, 0–25 13,228 ms; the forms between are member-call, **build-defaults** (the capability map: `(fn [form]
  (eval form))`, `ns-interns`, `intern`, `(binding [*ns* …])`) and `(def defaults (build-defaults))`.
- **The cause (analyzer.vs rd-earlier-reads?, :7757):** "may any earlier root form of this compile read nm, or look a name
  up from data" — a text/lines def is deferred (the file-range slurp, the deferred split-lines, the row fold's site) only
  when no EARLIER root form of the compile names it or holds a dyn name (rd-dyn-name?: eval resolve ns-resolve
  requiring-resolve find-var intern ns-interns ns-map ns-publics ns-refers load-string load-file load-reader load) ANYWHERE,
  a fn body included. cohost.adapter's capabilities and cohost.core's stock definitions hold several, so every cohost
  program, and any program that requires such a library, gets the eager slurp, the eager split and no row fold.
- The rule guards a real case (an earlier fn later `eval`s 'vanilla-1brc/lines and would see the deferred value), but by a
  symbol's presence anywhere. The sound fix moves the guard to the run: a dynamic lookup (resolve/ns-resolve/eval/
  ns-interns/var-get through the registry) of a deferred var forces it — then an earlier form's dyn names need not refuse
  the deferral. That is a runtime semantics change (core.vs's var lookup / deref paths + the analyzer gate) — NOT started
  in this entry; it is the next unit, with a pin test of `(eval 'ns/lines)` after a deferred def answering the lines.
- Other open, measured: 4-worker runs of the emitted program die intermittently on CP12 (`RUN-TRIP form 929
  ClassCastException String -> Number`, 5 of 6); pscr_agg_test walls on CP11 and CP12 (form 34); value-def call ~1,000x.

### Nov 21, 8:50 AM – 4:55 PM ET — the RUNTIME UNDEFER SPIKE (operator: "spike out this do-it-at-runtime bit")

Spike branch spike/runtime-undefer in /home/user/wt/vs-spike (LOCAL, not pushed); its diff over e7f4850e2f is
runtime-undefer-spike.patch beside this LOG; the semantics probe is undefer_probe.vs (vanilla 1BRC + four fns defined
ABOVE the deferred defs that read them only by run-time lookup: eval, @(resolve …), var-get of ns-resolve, @ of
ns-interns; a mode arg picks the path). Every number below: v500k, VS_MESH_FOLD=0, the pair named.

- **What the deferral is.** analyzer.vs §ROW v2 + DEFER (:6749): `(def text (slurp f))` / `(def lines (split-lines
  text))` hold stand-ins (a deferred-text, a file-range; a flat-map for the site) until something reads them; the analyzer
  inserts a force before every LATER root form that may read them, and refuses the deferral when an EARLIER form may
  (rd-earlier-reads?). The stand-in is observable from Clojure code wherever no force runs.
- **JVM Clojure 1.12.0** (the probe, the same file): every path answers PersistentVector 500000 / String 6856998.
- **CP12 (today):** the probe's earlier fns hold dyn names → eager: slurp 51–69, split 1,002–1,433, fold 4,259–5,791 ms;
  the four answers JVM's (eval needs --repl). Reduced cohost (adapter forms 0–25 + vanilla): fold 16,896–18,042 ms.
- **Spike (A) analyzer: an earlier form's dyn names no longer refuse; (C) core: deref of a Var and var-get force a
  deferred root (prog-h-var-get-forced, the root stored back as rd-force-form does).** Probe: slurp 1, split 0, fold
  39–56 ms; resolve / var-get / ns-interns answer JVM's; **eval (--repl) answered `vs.core.FileRange :neither`** — the
  stand-in leaks to Clojure code on the one path C did not cover: dropping the refusal ALONE breaks Clojure semantics.
  Reduced cohost: fold 43–65 ms.
- **Spike 2 (+ prog-h-repl forces every deferred var before eval / load-string / load-file / macroexpand; rd-binds
  reads map destructuring):** probe, all FOUR paths answer JVM's values, fold 43–53 ms. cohost.adapter / cohost.hosts.vs
  requires: 46 / 41 ms.
- **The full emitted program still refused — traced (VS_ROW_TRACE reaches the builder only when it is run directly; the
  launcher drops it).** A diagnostic (rd-earlier-reader-desc / rd-read-leaf) named, in turn: `{:keys [text pos]}` in
  cohost's io layer (fixed by rd-binds' map arm), then form 30935/33526 — stock **with-local-vars**' syntax-quote
  template `(let ((~@ …)) …)`: rd-reads? walked template data as code, and a let whose bindings are no vector reads every
  name. **Fix: rd-reads? reads a syntax-quote template as data but its unquotes** (as it already reads quote).
- **Spike 5, the full emitted cohost program (cohost_vanilla10.vs of boot19, 230,300 B), traced:** `text def text:
  deferred` · `lines def lines: the file-range of text` · `site: stats takes the streamed row fold over lines`.
  **Compiled by the spike builder (in-process route, VS_CLI_COMPILE=windowed; 1,455 s): fold 25 / 31 / 43 ms, slurp
  1–3, split 0, hash 9259dd6c5f124c92** — plain vanilla 26 (vs run), CP7's bar 38.
- **CORRECTION, mine:** the timed full-program runs on spikes 1, 2 and 5 (12.4–14.9 s) measured the WRONG compiler:
  `vs compile` of a macro-defining program takes THE SESSION, whose macro image is linked from the records of the tree
  bin/vs lives in (main's), not the spike pair's. Only the in-process compile above measures the spike.
- Not done: a 4-worker run; `vs mesh` (it compiles on the session route too — the spike must land first); the 4-worker
  ClassCastException on CP12 is unexamined.

### Nov 21, 4:00–5:15 PM ET — the runtime undefer LANDED (CP13) and merged to main

- Source 3d36db0157 (core.vs + analyzer.vs from the spike, comments made permanent; records harvested together, stale 0;
  pin test/vs/runtime_undefer_test.vs, 6/6 on JVM Clojure 1.12.0). **CP13: builder 77077c91dd84f4df, core
  f69c16de48393156** (638058130e) — the builder byte-identical to spike 5's. SPEED-GATE: the land's own reading 1.07 STOP
  (the previous pair's three runs 7.64 / 9.76 / 8.16 s), re-measured alone 1.03 PASS, the same bytes 1.00 PASS in the
  spike-5 land. Named tests pass: runtime_undefer, ref_meta, d61_var_root_rest, fold_par, agg_splice_barrier,
  partition_all_window, wide_variadic; unresolved callees CLEAN.
- **valuescript main fast-forwarded to cee795aa2e** (operator: "land it first, then get it all merged to main"): main was
  5e76f093be, an ancestor of this branch; 208 commits; the conflict-marker sweep reads main's own 21 prose files, none new.
- Next on item 4: the full chain on CP13 through `vs mesh` (the session route now compiles with this analyzer), the grid
  w1/w4, and the 4-worker ClassCastException (CP12, form 929) — unexamined.

### Nov 21, 4:58–6:32 PM ET — the stale compile cache; `vs mesh` on CP13: the cohost program fast and right on 4 workers

- The first `vs mesh` of the emitted cohost program on CP13 folded in 11.5 s: the compile cache served spike 5's module,
  compiled in THE SESSION's image linked from pre-CP13 records (same builder bytes), and neither cache key named the image.
  Fixed (8ee710e35a): scripts/mesh-fast _session_image_id in the compile cache key and the mesh run cache's switches for a
  session-route program; verified with the leg's own functions (a macro program's key differs per image, a plain program's
  is unchanged). The full self-test stalls in case 16 (the internal eve) past 30 min; its one FAIL was a stale
  expectation (case 6 wanted pr's ("one" "-x") from println; Clojure prints (one -x)) — fixed, 46529db92f.
- That stale module (the generic parallel path, no row fold) on 4 workers: 6 of 6 WRONG — 4 RUN-TRIP form 929
  ClassCastException String -> Number, 2 rc 0 with wrong hashes (195fd3abb2910ad9, 955af591f4a52166); 1 worker 3/3 right.
  Without cohost's libraries the same generic path is right on 4 workers: plain vanilla and em.vs with VS_F6=0, 6/6.
- **Fresh `vs mesh` on CP13 (macro image relinked from CP13's records; compile 2,813 s): w4 6/6 fold 22-37 ms, w1 3/3
  fold 21-24 ms, every hash 9259dd6c5f124c92** (wall 1.2-1.6 s, mostly the process).
- OPEN: the generic parallel path with cohost's libraries in the unit is wrong on 4 workers — latent for this program
  (the row fold carries it), not for one the row fold refuses. Narrowing it is the prerequisite to folding the mesh into
  `vs run` (operator, 2026-11-21: "Nobody wants a single threaded thing that for multi threaded requires `clj mesh`").

### Nov 21, 6:35–7:05 PM ET — the latent 4-worker defect: a 23-line plain-VS reproducer; blocks reclaimed under live references

Tree: claude/pensive-einstein-3n121g at 3c0675b86c, the CP13 pair; `vs mesh`, VS_MESH_FOLD=0, v500k, chunks of 50,000.

- **Reproducer, no cohost** (w4bug/plE.vs, w4bug/run.sh): vanilla 1BRC with add-row's count written
  `(+ (nth s 3) 1)`. The ROW fold refuses that spelling, so the stats site runs the fused LINE fold
  (fold-chunk__line-fold1) over LineRange chunks on the workers. 1 worker: right every time. 4 workers: 3–5 of every 6
  runs wrong. (cohost.adapter alone was right 6/6: the adapter never mattered; any program the row fold refuses takes
  this path.)
- The failures vary run to run: `page 0400…7c94a5083109f8b is not resident and no tier serves it` (a child slot whose
  region no longer carries its CID), `subs` "begin 3, end 2, length 2" (a line's bytes wrong), ClassCastException
  String -> Number, "Don't know how to create ISeq from: java.lang.Object", and once rc 0 with stations=408 (a corrupted
  key; the file has 407).
- Partials that reach the caller intact are clean (an instrumented merge: 407 keys, 50,000 rows each, every field a
  number); the throw lands mid-fold.
- **Reclamation timing moves the rate:** VS_TALLY_FLUSH=strict 5/6 bad; VS_TALLY_FLUSH_T=65535 1/6 bad. Blocks are
  reclaimed while another thread still reads them.
- **Ruled out, measured:** the deferred text (`(str (slurp f))`, a plain string in a var: still 3/4 bad); the keystream
  flag (address 480: shared, off); the globals image (all 1,078 of _start's sets are leg!intern constants); transient
  ownership (owner-checked; an off-owner write traps, it does not corrupt). Vector chunks (VS_F6=0) were right 9/9 at
  the default cadence.
- Gap found on the way, not this defect: transform.py's B7 exclusion of ThreadUnsafe_ globals reads names from the
  module's name section, and no artifact carries global names (valuescript.wasm names them g0…; the program module,
  none), so the exclusion can never fire and its assert passes vacuously.
- Next: the vector path under strict flush — is the free general to a worker's result handoff, or the line path's?

### Nov 21, 7:05–7:25 PM ET — the defect located: the tally's UNHELD counter, and a backtrace at its first tick

- **The vector path under VS_TALLY_FLUSH=strict: 6/6 right** (fold 12.5–13.4 s). The early free is the LINE path's.
- **THE COUNTER** (w4bug: header cell 840, TALLY_CNT_UNHELD_OFF — "a drop of a hold never taken, a hold of a freed
  block", counted always — read from the program with mmap/u8 before and after the fold): **1 worker 0 and 0; 4
  workers 120, 81, 12** — nonzero in the run that printed the right answer too. A deterministic signal: the
  accounting breaks on every 4-worker run, the output only on most.
- **THE BACKTRACE:** plC's cached prog.threads.wasm patched with `unreachable` after each of the 14 UNHELD increments
  (global 541 = 840) and run on 4 workers. Frames mapped by the compile's .names (program) and by body size against
  kernel.wasm's name section (kernel; offset ~755): 907 = tally_scope_close (626 B), 904 = tally_scope_toss (347 B),
  826 = tl_hold_one_d (kernel 1580), 835 = tl_drop_yd (1589). Trap 1: worker, fold-chunk -> leg:r.sc ->
  tally_scope_close -> … -> tl_drop_yd (a drop of a block already parked or dead). Trap 2: worker, fold-chunk ->
  prog--nth--2 -> leg:r.sc -> tally_scope_close -> … -> tl_hold_one_d (the handover's hold of nth's result finds it
  dead: an element of a stats vector the worker's own transient holds was reclaimed under it).
- Not the cause, checked: the mesh boot snapshot (workers run vs_worker_loop and adopt only the 1,078 interned
  constants; vs_restore is main's) — so the per-thread box memos ($tmemo, thread_word.vs) stay per thread.
- A diagnostic that does not work: a global epoch pin held across the fold (js/kr.retire_begin_read before `stats`,
  end after) deadlocks — 1 worker hangs past 60 s (rc 124) at the fold: a flush path waits on the safe epoch.
- Open: which block, and which thread's drop parked it. Next probe: the trap patch extended to report the block
  (address, page owner, flags word) before trapping, and the worker's task bracket (transform.py $vs_run_task
  task_open/task_close) read against THE STORER'S PIN (tally.vs:68-70).

### Nov 21, 7:25–9:20 PM ET — the 4-worker defect FIXED and LANDED (CP14): the flush round's claim was a check-then-act

Tree: claude/pensive-einstein-3n121g; CP14 = kernel 126a64acc3e17ea5 (K1), builder 9d4bc660559926e8, core
a789ccf271096893 (d927c93e35).

- **The block's identity** (the trap patch extended to print it, plC on 4 workers): the over-dropped blocks are INT32
  sum boxes, string leaves, map nodes — on pages of OTHER workers as often as the trapping one's (allocator id = mesh
  worker + 1); flags PUB|QUEUED|PENDED, count 0. The bug is not the pending path: a 64-entry zero queue (pending on
  every drop) on 1 worker reads UNHELD 0 and the right hash. Not main's merge: a trivial merge still reads UNHELD 5–36
  on 4 workers. 2 workers suffice (UNHELD 16).
- **The cause, measured:** a trap after the flush round's count CAS (0 -> CDEAD) when the block's flags did not still
  carry PUB+QUEUED fired on 4 of 4 runs on 4 workers (flags 0, or QUEUED alone), never on 1 worker. Two flushers held
  entries for one block; both read QUEUED; the first claimed and freed it (tl_forget puts the count back to 0); the
  second's CAS then claimed a free block and walked its stale slots — every child dropped twice.
- **The fix** (tally.vs, abafa695b0 + 099a286ca4): the claim TAKES the zero first — QUEUED cleared by one CAS of the
  flags word the pass read, so one flusher owns it; the zero it took is gated on its park stamp (2 behind ms) or put
  back; the count CAS follows; PUB is checked through the old word of the AND that clears it, and a forgotten block's
  count goes back. Patched into the merged module first: 6 of 6 right, UNHELD 0.
- **The speed gate caught the first build:** 1.05 in the land, 1.06 and 1.06 re-run alone (each tl_col_pg re-reads the
  page's class word through the keystream shim; that build located descriptor words 7 times a claim against the old 4).
  Rebuilt with the three words located once a entry: SPEED-GATE 0.99 PASS. Kernel rebuild 317 s, link 664 s.
- **On the landed pair:** plC 1 worker right, UNHELD 0 (fold 12,958 ms); 4 workers 4 of 4 right, UNHELD 0 (fold
  6,223–6,956 ms). Named tests: fold_par, parallel_futures, par_dispatch_drain, reduced_tag_tally PASS.
- **Pre-existing red, not this change:** retire_class15_proof 40/41 — `(>= (- (c15-alloc-bytes a1) (c15-alloc-bytes a2))
  (* k blob-size))`, audit `[1 13 771760 4 217840 1619 0 0 0 0 211588 989600 0 0]` — identical on the previous pair
  77077c91 (the receipt banked this file at 38 of 38, before the assertion existed). Queued as its own fix.
- **What 5.5–7 s is:** the GENERIC path (row fold refused by the `(+ … 1)` spelling). The row fold (analyzer.vs §ROW
  v2, 2026-11-15) is a hand-written 1BRC kernel substituted on a pattern match of 1BRC's shapes; the 21–38 ms numbers
  are its, not the generic product's. The generic path measured 4.0 s / 2.2 s (1 / 4 workers) on pair 6; ROW v2's own
  header records the SLURP lane's deferral at 17.6 / 13.9 on pair 5e80a2b4. Next: the bisect (task: the generic-path
  regression), then TATWD's U3 + cursor protocol (docs/transducers-from-the-ground-up.md §5.2, §7) so the generic
  path allocates nothing per element — operator, 2026-11-22: allocate nothing and reclaim nothing between io, disk and
  atoms; only the task's scope dependencies on the execution path.

### Nov 21, 9:25–10:30 PM ET — the generic-path "regression", measured like for like: two corrections, both downward

Program: specs/fold-fix/probes/vanilla_main.vs (main's per-line vanilla, the 2026-11-14 ladder's program), v500k,
chunk 20,000 (25 chunks), VS_MESH_FOLD=0, VS_F6=0 (row fold off; older trees ignore it); each commit's own tree,
launcher and pair (git worktree, /home/user/w/bis/one.sh); fold-ms from the program's phase line.

| commit (builder)                                                                     | 1 worker      | 4 workers     |
| ------------------------------------------------------------------------------------ | ------------- | ------------- |
| seed 040cea4ba5 (d96a5aa5, 11-14 7:47 PM)                                            | 39,663–40,436 | 19,766–19,796 |
| a5889e8d08 (981a7da1, 11-16)                                                         | 38,676–39,965 | 20,232–20,294 |
| R12 bd15e5ff37 (ee83717d, 11-20, the first committed pair carrying the race lineage) | 5,140–5,513   | 2,402–2,847   |
| HEAD CP14 6b3cda03e7 (9d4bc660)                                                      | 5,071–5,986   | 2,476–2,899   |

- R12 against HEAD, interleaved (5 rounds at 1 worker, 3 at 4): 1 worker R12 5,140–5,513 / HEAD 5,263–5,986; 4 workers
  R12 2,694–2,847 / HEAD 2,490–2,554 — mixed, inside the box's spread: no regression R12 -> HEAD.
- Pair 6 (fff078ba, 11-14, never committed; STATUS.md ladder on the lane's box of the same class): 4,228–4,481 /
  2,004–2,331. Pair 6 -> R12 is at most ~20–30 % and crosses boxes; the race lineage's pairs 7–R11 were never committed,
  so it cannot be bisected over committed pairs here.
- CORRECTION 1 (direction: overstated): I reported the generic path as ~3× slower than pair 6 (13.9 s / 5.5 s). Those
  were plC's numbers: a try/catch around the site, tally-cell reads, 10 chunks of 50,000. Like for like it is ~1.2–1.3×.
- CORRECTION 2 (direction: overstated): a refused row fold (`(+ (nth s 3) 1)`, default switches) is NOT slower than the
  generic path: 5,545–6,281 / 3,009–3,047 against VS_F6=0's 5,839–6,077 / 2,747–3,228.
- What stands: the generic path is ~150× the row fold (33–37 ms / 19–21 ms on the same program and box) — TATWD's gap.
- One HEAD 1-worker run in the interleaved A/B printed no fold-ms (its output was discarded by the A/B script);
  6 repeats clean; a 30 + 30 soak is running with every failure's output kept.

### Nov 22, 12:15–1:20 AM ET — the second 4-worker race (CP14, the VECTOR path): where it stands

Tree: claude/pensive-einstein-3n121g at 03edcbac20, CP14 pair. Program specs/fold-fix/probes/vanilla_main.vs, VS_F6=0.

- **Measured on CP14:** a 30 + 30 soak, 4 workers 4/30 wrong or thrown (page not resident; nth of an object; a main
  trap), 1 worker 0/30. My earlier "vector path clean" (9/9, 6/6, 6/6) was too few runs for a ~10–13 % rate.
- **Not this:** tl_hold_one_d's publish arm loses a holder's k when another thread's take-back lands between its
  flags-CAS and its count-CAS (fixed in source, b6cea25627, STALE) — real by the code, but the same logic patched into
  the module soaked 4/40 (10 %) against 4/30: no measured effect; not landed alone. Instrumenting main's merge (a
  check of every partial and of the accumulator) makes the failure vanish (0/40) — the walk keeps the entries.
- **The first drop, stamped** (diagnostic module patches, never landed: tl_forget stamps the EPOCH column with the
  freeing thread; tl_park_stamp_d stamps the spare SIDE column with the parking thread and whether the drop came from
  a flush round's child drop): in 3 of 3 traps the double-dropped block is a main-owned VECTOR NODE (0x7777…), parked
  at the current or a recent epoch by a FLUSH ROUND'S CHILD DROP (main's in one, workers 1 and 2 in others; freed by
  worker 3's flush in one), then dropped again when another flush frees a main-owned VECTOR ROOT (0x5555…) holding it.
  One node, two parent roots, one hold: structural sharing that was not counted.
- **Ruled out by the code:** partition-all's kind-5 window carrier (lines is held by the force closure; slot 5 is a raw
  word the tally never walks). Next: which main vector roots share trie nodes on this path (vec_slice shares the
  source's nodes for a range starting at 0, counted at the slice's publish walk), and whether a publish walk and a
  concurrent flush of the other parent can leave the shared node with one hold.

### Nov 22, ~11:20 AM ET — TATWD re-planned on the operator's rulings (auto-parallel, no spelling)

Rulings recorded in docs/transducers-from-the-ground-up.md (08e2b1b0cb): (b) the chunk chain; (c) retire the ->> hook;
(a)/(n) Clojure's eduction and re-seq; (g)/(g2)/(h) parallelism is automatic — the analyzer proves a reduction
splittable and the code splits at run time; no spelling. Measured state (a read-only map of the tree, this session):

- The ->> hook's parallel rewrite is already deleted (U2.2 HOOK: auto-par>>, the cost gate, -estimate-seed-size); the
  walk emits only the sequential auto>>. Dead beside it: macros.vs transducify-auto-par and its five helpers
  (2688-2815), purity-infer / inferPurity (7574-7742, so ^:pure / ^:impure reach no live gate), analyzer.vs
  purity-cache-name / purity-meta-verdict (12266-12288).
- Live automatic parallelism = recognisers F1 / F6 (P-A, P-B, S1, DIRECT, Route U) / ROW, emitting fold /
  prog-h-fold-site / __row-run, each choosing slices at run time. Too narrow: f6-classify takes only a literal vector,
  a string or (range <literals>); a bare reduce with no hint is refused; F6's purity is a 14-name roster
  (-f6-pure-fn?) not F1's inference; the combiner table is + * min max conj.
- `vs run` has W = 1 (prog--available-processors--0 answers 1 unless the program is meshed), so no split runs
  parallel there; making it the default (#10) waits on the 4-worker race (#15: 4/30 on CP14).
  Order: #15 (re-derived on CP16 first) -> #10 -> U4 (any source, the bare reduce over a table combiner, F1's purity,
  the wider combiner table, the dead hook code deleted, §5.5 corrected) -> U2's open rows -> U3 -> U6.

### Nov 22, ~12:10 PM ET — CORRECTION: the mesh-run cache served one tree's module to every tree (launcher defect, fixed)

The mesh-run cache keyed an entry by the PROGRAM PATH alone and validated a hit by stat-ing the files the entry itself
recorded. vanilla_main's entry was written at 02:22 by the R12 worktree (bd15e5ff37; its `paths` name that tree's
builder, core and launcher, which never changed), so every later `vs mesh` of that program — from the main tree on
CP14, CP15 and CP16, and from every bisect worktree — was served R12's compiled module. Consequences, each re-derived
or withdrawn:

- The CP16 soak at ~11:30 AM (2/30 failed) ran R12's module: WITHDRAWN as a CP16 measurement. The race at CP16 is
  unknown until the soak re-runs (now).
- The R12 -> HEAD bisect of Nov 21 9:25-10:30 PM ("no regression"): its runs alternated worktrees over one program
  path after the first entry was written — UNVERIFIED until re-run per tree.
- The CP14 soak (4/30, Nov 22 12:15-1:20 AM) ran before 02:22; which entry it read is not recorded: UNVERIFIED.
  Fix (scripts/mesh-fast, scripts/vs-wasm-leg): the key is the VS root (canonical, `cd -P`) then the program; a tree
  never reads another tree's entry. Checked: a miss then a hit (22 ms; 12 ms from another cwd), the entry named
  `%home%user%valuescript@@<program>`. The old entries are set aside (~/.cache/vs/mesh-run.stale-2026-11-22).

### Nov 22, ~1:00 PM ET — #15 closed on its bar; the mesh transform 1.9x faster

- **The 4-worker race, re-derived on CP16 with the keyed cache** (builder 3535c2e5 now in the entry's `paths`):
  vanilla_main VS_F6=0, v500k, chunk 20,000, two soaks of 30 at 4 workers: **0/30 and 0/30** (every answer digest equal
  to the 1-worker reference). The same program compiled by R12 (the stale entry's module): 2/30 (one throw, one silent
  wrong answer). So CP14's flush-round claim or CP15's tally lost-update fix closed it; this data does not say which.
- **`vs mesh`'s first run of a new program** (measured on hello): uncached compile 3.4 s + the thread transform 6.3 s +
  the embedder's first native compile 1.0 s (cached runs 10-22 ms). wasm-threads/transform.py: rewire's diagnostic
  note scanned the whole module text twice a rewire (9,633 findall, 2.9 s) — one scan now; the names file was read once
  a lookup (123 reads, 1.0 s) — indexed once. hello 6.3 -> 2.8 s, vanilla_main 7.6 -> 4.0 s; both outputs and their
  .tcb.json byte-identical to the old transform's.

### Nov 22, ~1:40 PM ET — #10: `vs run` / `vs <file>` multi-threaded by default (THE DEFAULT MESH)

Operator (Nov 21): "Nobody wants a single threaded thing that for multi threaded requires `clj mesh`." Done in
scripts/vs-wasm-leg (run_default_mesh, cli_mesh's fallback, the mesh verb's fallback) and bin/vs (the `run` / `*.vs`
fast path): workers = `--workers N` before the file, else VS_WORKERS, else the online CPUs; 1 is the one-thread run; a
program the mesh cannot take (no embedder builds, or the thread transform refuses it) runs on one thread, said once.
Checked (ap.vs: available-processors, args, a pmap sum): default `workers 4 args [x y] sum 4999950000`; --workers 1 /
VS_WORKERS=1 -> workers 1; --workers 2 -> 2; every answer equal; a compile error rc 75 with the same message either way.
Measured: a new program's first run 9.1 s (compile+link 1.9, the thread transform 3.6 — Python) against 4.6 s on one
thread; a cached rerun 1.1 s against 3.9-4.6 s (the one-thread run has no run cache). The first meshed run after a cache
is emptied took ~66 s twice — a one-time cost, not yet attributed.
OPEN, not done: the run path still spawns python3 — the thread transform on a program's first meshed run, and on EVERY
run the launcher's scripts/cljs-ns (gitdeps, requires, guarded) and scripts/core-modules (need), which predate this
session. Moving the thread transform into the link (a linked mesh module replacing the serial hooks by name, as $lk_repoint
replaces members) removes the per-program transform; the launcher's Python is its own work.
Kept, not deleted (operator, Nov 22): the dead auto-par code (macros.vs transducify-auto-par and helpers, purity-infer /
inferPurity) stays as reference until its behaviour is rebuilt globally.

### Nov 22 — PLAN ITEM G: the build is the library compiling itself (operator direction, recorded verbatim)

Operator, 2026-11-22: "Now that we've folded the linking in, we should probably fold the minting and everything else
in, and parallelize everything. This waiting loop is for the birds. VS is a library of itself, and is selfhosted, so
should compile like a library of itself."
What it replaces — the serial chain this landing is walking, each step a separate tool, waited on in turn (measured
today, this box): universe records mint 1,426 s (serial: the parallel planner, toolchain/pmint2.py plan_file, crashed
with IndexError on the incremental re-mint — a defect, open) · core.vs-only re-mint 317 s · a :redef dev-image link
~12 min (450-747 s) · the eve mint on that image (minutes; this landing's) · linkstream + byform-link + byform-land
~20 min · a probe pair ~8-11 min a lane. Every step re-reads the same per-form records; each waits on the one before.
G — one `vs` build verb that treats the language as a library of itself: per-form compile units (the records already
are content-addressed per form), a dependency graph over them (records' built/ stamps), every independent unit
compiled in parallel across the cores (the mesh the runtime now has by default), incremental by content (a form whose
span and dependency stamps are unchanged is not recompiled), and the mint, the eve family, the link, the land's
checks and the dev image as stages of that one graph — not separate tools waited on in turn.
Placement: after wave 2's landing (G needs the landed mesh link and a fixed pmint2 planner); its first unit is the
measurement (which stages share inputs, the critical path) and the pmint2 IndexError fix; it runs beside wave 3.

### Nov 22, 5:40-6:30 PM ET — CP17 LANDED: wave 2 (builder 9556c54e, speed gate 0.82)

Records: the universe re-minted by the CP16 builder 3535c2e5 (the re-mint CP16 owed: my miss), the eve family re-minted
through THE SESSION on a dev image of those records — 0 E rows (17 before: a range's reduce handed out float boxes,
8c958a3a14; a computed def in a macro-less namespace never loaded, 1546e41f2b) — and 7 orphan closure records of the old
mint deleted (they referenced only each other): records.py check 15,123 definitions, stale 0 · doubled 0 (0a2f28e926).
Link 391 s, land 322 s, SPEED-GATE 7.50 vs 9.19 s ratio 0.82 PASS, unresolved callees CLEAN.
Tests: reduce_range_long, tatwd_u3_view, auto_par_scan, aget_inline, nested_anon_fn, bit_door, pkt_a4_lazy, fold_par,
fold_site, par_dispatch_drain PASS on the landing; macro_reads_value_def WALLED once (its compile linked the new pair's
macro image, ~8 min, once a pair) then PASS in 11 s; tatwd_u2_kernel_rows WALLED: the test spelled a bare U+0301 as a
token (a symbol, not a char) — corrected to ́ — then 3 of its allocation bars read the REDUCER's Long boxes (32 B a
step past 65,535: 3,236,224 B for 100k chars; the same reducer over a vector of chars 6,282,656 B) not the walk's (3,360 B
at 100k with a non-boxing reducer): the bars now measure the walk at two lengths (growth < 1 KB) and re-seq's first match
against every match's (< 1/10); PASS. The reader's message for a bare combining mark is an internal
`vs.analyzer-scope/char-code-at-0` where Clojure says "Unsupported character" — a reader defect, open.
Tools on this box: no rsync, no xxd (the chain used cp -a; python for bytes).

### Nov 23, ~12:05 AM ET — C11 (wave 3 lane A): the generic path against the row fold on CP17, measured and attributed

Tree c14533952c, pair CP17 (valuescript.wasm sha256 9556c54e4560cc06). Program specs/fold-fix/probes/vanilla_main.vs,
v500k, chunk 20,000. Box shared with other lanes: load average 7.2–11.4 on 4 cores through every run (printed beside
each); timings are this box's, not a quiet box's. Probes: specs/fold-fix/probes/c11/ (gap2.sh is the table's driver).
**The gap** (fold-ms; `vs mesh --workers N`, cached module; 3 runs each):

| workers                                                                                                                  | default (ROW) | VS_F6=0 (generic)     |
| ------------------------------------------------------------------------------------------------------------------------ | ------------- | --------------------- |
| 1                                                                                                                        | 44 · 28 · 100 | 7,485 · 7,042 · 7,351 |
| 4                                                                                                                        | 32 · 55 · 36  | 5,685 · 7,943 · 5,328 |
| `vs run --workers 1` (the one-thread run, no mesh, compiles every run): default 236, VS_F6=0 7,101 (one run each). The   |               |                       |
| row fold also defers slurp and split; under VS_F6=0 the forced split is inside fold-ms.                                  |               |                       |
| **Where the generic path's time goes** (van_split.vs forces the lines before the timer; scale2.vs / merge.vs):           |               |                       |
| split 1,201–1,521 ms (serial, rt-cs-split via fr-materialise-lines: 646 B and ~2.8 µs a row); the per-chunk folds        |               |                       |
| 4.7–5.3 s on one thread, 2.6–4.0 s on four (25 chunks, 13 futures spawned); the merge `(reduce merge-stats {} …)`        |               |                       |
| 926 ms serial on main (10,175 steps, ~91 µs each). 4 workers barely move the total because split and merge are serial    |               |                       |
| and the box gives the workers ~1.5 cores.                                                                                |               |                       |
| **Per row inside a chunk's fold** (vs.memstat laps, one worker; bytes are exact, ns load-noisy): the fused fold-chunk    |               |                       |
| allocates 1,343–1,348 B a row — 2.05 class-7 blocks (1,181 B: the stats vector `[min sum max count]`, a 576-B root plus  |               |                       |
| a 576-B leaf, each carrying the 257-B ExtCID header: vec.vs VEC_TAIL_OFF 273 / VEC_NODE_CHILDREN_OFF 265, EXTCID_CORE 64 |               |                       |
| a slot) = 88 %; 3.8 class-3 boxes (122 B: negative temperatures and sums outside the raw-scalar range) = 9 %; 0.37       |               |                       |
| class-4 strings (24 B: the fused walk's window already keeps the names unmaterialised). The `[name t]` tuple is          |               |                       |
| elided in that shape; written as a separate reducing fn it costs another 1,152 B a row (fold-parse 1,491 B). Time: a     |               |                       |
| 4-element vector literal ~2.6 µs (vec.vs: 4,881 ns a row against an empty reduce's 2,291), the reducing-fn call          |               |                       |
| ~1.8–2.7 µs (the empty reduce itself), the rest parse, get and assoc!.                                                   |               |                       |
| **Per merge step:** a persistent `assoc` on the 407-entry map 7,142–7,177 B and 33–73 µs (one class-12 3,200-B HAMT      |               |                       |
| node a path copy, plus class 10/11), against a transient `assoc!` 1,016 B; `get` 508 B; `reduce-kv` over the map         |               |                       |
| 1,386 B an entry (its keys and values vectors).                                                                          |               |                       |
| **Not changed — the producers are not in core.vs.** The largest item, the stats vector, is the kernel's vector layout    |               |                       |
| (vec.vs root + leaf, each a class-7 block) built by the emitter's IRVector arm (jit_wasm.vs emit-wat-vector); the        |               |                       |
| merge's is hamt.vs's persistent path copy; the split's is program_runtime's cs_split; the per-call cost is the frame's   |               |                       |
| scope (L24). Removing any of them is a kernel layout or emitter change (a probe pair and a landing), not a core.vs       |               |                       |
| edit; no core.vs form on this path was found whose change moves more than the reduce-kv entry vectors (~1.4 KB an        |               |                       |
| entry, ~14 MB of the merge's ~90 MB). Next units, by size: the stats vector (a small-vector layout or the emitter        |               |                       |
| writing a transient's replaced value in place), the merge's persistent path copy, the serial split (lines as             |               |                       |
| partition-all windows over the text, as prog-h-line-chunks cuts them).                                                   |               |                       |

### Nov 23, ~1:00 AM ET — C11 lane A, unit 2: THE SMALL VECTOR (the stats vector as one block) — the change list (rule 22)

Frozen before the probe pair. Measured first on CP17 through user-level copies (specs/fold-fix/probes/c11/tup*.vs,
door.vs): a uniform tuple (U2.2's TUP rows, already landed) answers vector?, nth, get, count, assoc, conj, seq, str,
vec, rest, peek, pop, into, destructuring, map, reduce, empty, subvec, compare, sort, set, meta and a transient map value
as a vector — and `=` / `hash` / invoke / `type` recursed to "call stack exhausted" (vs.interop's deftype hooks read a
tuple as a PersistentVector instance), and a tuple map key trapped `unreachable` in the emitter's inline get arm (core's
-c2-get3 / frequencies). The hooks fixed at user level, = / hash / invoke answered. The build carries, and nothing else:

1. core.vs — prog-h-tup-class / -join / -key / -new and prog-h-tuple-lit1..6: the literal's door (one uniform tuple, int32
   fields when every Long fits — 6 fields in the 288-B class — else long or double fields; any other element, `vector`);
   a tuple key reads through rt-hm-get3 / rt-coll-map-has? (the kernel's own mint) at -c2-get3, vs-contains?,
   merge-with-map-get, map-get, map-has and the map printers, where the inline arms classify no struct block.
2. interop.vs — " vs-jequiv" / " vs-jhash" answer nil for a tuple, " vs-jinvoke1/2" its nth, class-name-of
   "clojure.lang.PersistentVector" before the struct arm.
3. analyzer.vs — tuple-lit?: a vector literal of 1..6 elements in a user namespace, every element a number literal, a
   numeric clojure.core call or a bare symbol, one at least of the first two, lowers to (vs.core/prog-h-tuple-lit<n> …);
   VS_TUPLE=0 off. [name t] (bare locals) stays IRVector for the scalar replacement.
4. test/vs/small_vector_tuple_test.vs.
   No kernel or emitter edit (the emitter's key arm is avoided at core's call sites, so no record is emitted differently
   and no universe re-mint is owed). Records: harvest of the three files (session-start.py, the shipped builder); the probe
   pair = linkstream + one byform-link, alone, background, logged.
   **Outcome (~1:45 AM ET): the fast-path gate refused the build; no probe pair was run.** The door, copied to user level
   with the shape cached as the core door caches it (probes/c11/door3.vs, door4.vs; one worker, chunk 20,000 of v500k,
   two rounds, bytes exact, ns at load 11–15): the fused fold with the stats vector 1,343 B a row (9.3–16 µs); with the
   stats tuple 3,138–3,147 B (32–46 µs). Per class: the tuple is one 288-B block where the VEC was 2 × 576 B, as designed,
   but (a) any CALL in the literal's place takes the fold out of the fused walk's 1BRC shape — `[name t]` is built again
   (2 class-7 a row); the same fold with `(vector …)` for the stats literal costs 3,396 B, so this is the call, not the
   tuple; (b) the tuple's reads box — nth ×4 of a tuple 485–506 B against a vector's 229 (door2.vs), ~19 more 32-B boxes a
   row in the fold (fold-tuple-inline, no `[name t]` at all: 1,853 B). So the analyzer lowering ships OPT-IN (VS_TUPLE=lit),
   not default. The real unit, named: the emitter builds the tuple in place of the IRVector AFTER the fused walk's
   recognition (emit-wat-vector + backend.vs d-* twin: a struct alloc and field stores when the elements are proven Longs),
   and tuple field reads that hand back a raw Long (an emitter nth arm for kind 4) — an emitter change, so the records it
   emits differently are re-minted at its landing.
   **Kept (correctness, measured):** a tuple — VS_TUPLE=force's and the typed ^T literal's, U2.2 — crashed `=` / `hash` /
   invoke / `type` ("call stack exhausted": vs.interop's deftype hooks), trapped as a map key (`unreachable`, the inline
   get arm), and answered nil for rseq, all on CP17 (probes/c11/tup2.vs, tup4.vs, tup7.vs). Fixed at the producers:
   interop.vs (the hooks answer nil / nth for a tuple; class-name-of PersistentVector first), core.vs (a tuple key through
   rt-hm-get3 / rt-coll-map-has?; rseq of a tuple). The harvest of the three files ran (17 min, session-start.py through a
   vs/ layout) and was NOT kept: it left 82 records STALE by provenance (vs.interop's records minted by 9556c54e with no
   record showing it reproduce the tree's builder of record 3535c2e5) and deleted vavs.interop/construct and /invoke.
   The sources are committed STALE; their records are owed at the landing's re-mint.

### Nov 23, ~2:10 AM ET — C11 lane A, unit 3: the tuple at the literal, measured on one probe pair — the change list (rule 22)

Where the literal becomes a tuple: the 1BRC shape is recognised at MACRO time (macros.vs -agg-row / -agg-splice-of read
the stats literal and splice away `[name t]`), the scalar replacement at IR time (sr_root, after analysis). So unit 2's
door-in-source copies (door3/door4.vs: the call written in the source) took the fold out of that shape, while
analyzer.vs tuple-lit? lowers the literal AFTER macroexpansion and leaves bare-local pairs as IRVector — the same
"after recognition" point the emitter would be, with the namespace in hand (the emitter has none: jit_wasm.vs /
backend.vs carry no user-namespace test). The unit uses that lowering, under its switch, and measures both arms on ONE
pair (VS_TUPLE is a guest switch: the mesh cache keys it). The build carries, and nothing else:

1. core.vs prog-h-tup-class: the int range by the sign word (bit-shift-right e 31 ∈ {0, -1}), no wide constant.
2. core.vs prog--nth--2: a tuple at an INT32 index right after the VEC arm (tuple-nth), not down the text / view / lazy
   arms (door2.vs: 4 nth of a tuple 485–506 B, 17–32 µs a row, against a vector's 229 B).
3. unit 2's sources as committed (431044a2a5): the doors, the tuple key / rseq / interop fixes, tuple-lit? (VS_TUPLE=lit).
   Records: harvest core.vs, interop.vs, analyzer.vs (the deleted vavs.interop/construct, /invoke restored from HEAD —
   their source is unchanged); then linkstream, one byform-link, byform-land; the nine files copied into the worktree for
   the runs only (not committed). Measured: vanilla_main VS_F6=0 fold-ms 1 and 4 workers, VS_TUPLE unset vs lit, load
   beside; attr3.vs fold-full B/row both arms; small_vector_tuple_test, door_tuple_test.
   **Outcome (~2:40 AM ET).** Probe pair b8e877961a6c3560 (core 50989eb5b322ac89), built from e2df753b4e: linkstream 5 s, byform-link
   9:50 (byform VALID, arm check CLEAN), byform-land 4:44 — its SPEED-GATE read 6.62 s against CP17's 6.35 s, ratio 1.04
   over the 1.034 tolerance, at load 6 (a probe is not a landing; the gate's STOP is recorded, not chased). The nine files
   were copied into the worktree for the runs only and restored to CP17 after. vanilla_main VS_F6=0, v500k, chunk 20,000,
   `vs mesh`, fold-ms (load beside):
   | pair · VS_TUPLE | 1 worker | 4 workers | |---|---|---|
   | CP17 | 5,835 · 5,893 (5.6–6.1) | 5,476 · 4,391 (5.8–6.0) |
   | probe, unset | 5,227 · 5,250 (6.1–6.8) | 3,552 · 4,424 (6.5–6.8) |
   | probe, lit | 5,438 · 5,252 (6.6–6.7) | 4,702 · 4,134 (6.8) |
   attr3.vs fold-full: 1,343 B a row on all three; the per-class allocations IDENTICAL (2 class-7 a row, 0 class-6) — the
   door never runs in this fold. The lowering fires (VS_TUPLE=lit, `(defn f [a] [(+ a 0) 2])` → rt-tuple? true), but the
   fused fold does not build its stats from add-row's literal: F5's row machinery (macros.vs -agg-row-step, tier 1's helper
   / tier 2's inlined probe machine over the PSCR table, PLAN §2.D) carries the row's values itself — so the 1,152 B a row is
   that machinery's, and the next unit is there (the helper's / promotion's value build), not at the literal.
   Tests on the probe pair: small_vector_tuple_test 61 passed, 2 failed — the long tuple: (bit-shift-right e 31) reads the
   low 32 bits only, so 4294967296 classed int32 and stored 0 (fixed in source: the compares, STALE); door_tuple_test 38
   passed, 4 failed — the same 38 / 4 on CP17 (pre-existing; one shown: `(= [1.5 2 3 4] :v)`, a misplaced paren in the
   test's own last assertion).

### Nov 23, ~3:00 AM ET — C11 lane A, unit 4 (the row machinery): re-derived before any change — the producer is a REFUSED site

macros.vs's row machinery for this shape already IS the in-place accumulator the ruling asks for: F5's PSCR table
(vs.ThreadUnsafePscr open! / add-row! / probe / ld64 / st64!, -agg-row-step tier 1 or tier 2), per-key fields as slots,
promoted to the persistent map once — in the CP17 pair (20 ThreadUnsafePscr rows in valuescript.names). But on CP17 the
vanilla fold does not take it: `VS_F5_TRACE=1` compiles of vanilla_main (VS_F6=0) and attr3.vs print no tier line, and
the fold allocates exactly what the as-written fold does — 1,343–1,348 B a row, 2.05 class-7 blocks a row (the stats VEC),
0 class-6 — for attr3's fold-full, which is pscr_agg_test.vs's own add-row / fold-chunk shape (parse-tenths in place of
parse-long). So the 1,152 B a row is the site as written, after F5 refused (or deopted) it; no macros.vs change was
made. The next step, named: read the site's verdict — vs.macros/agg-recognise / agg-explain over vanilla's site (the
L-AGG-STATUS session probes, lagg-probes/agg-probe2.vs / agg-probe3.vs) — in THE SESSION; then fix the refusal at its
producer, or the deopt at the helper's door, and measure the table's B/row. Unknown until read: whether it is the
verdict (:step-shape, :init-shape, …) or tier 1's per-row deopt (the rt-int32? / rt-long? door on t).

### Nov 23, ~3:30 AM ET — C11 lane A, unit 5: the verdict read — CORRECTION (direction: misattributed producer)

Read on CP17 (probes/c11/vrun.vs, pairs.vs, splv.vs, dop.vs; one worker, 20,000 rows, bytes exact):

- The site is RECOGNISED, tier 1: the session compile of vanilla's forms (session-start.py exec, VS_F5_TRACE=1)
  prints `VS_F5_TRACE vanilla-1brc/add-row tier 1`, and fold-chunk's lowering names vs.ThreadUnsafePscr/open!,
  add-row__agg, to-persistent!. Run as a program: open! answers a table, add-row__agg answers 0 (no deopt) for -15 / 20 /
  3, rt-int32? true for parse-tenths' values, the C-9 capture holds, fold-chunk's answer is the reference's.
- The stats are ALREADY in place: the same fold over PRE-BUILT [name t] pairs allocates 49 B a row (0.04 class-7).
- So the 1,152 B a row this lane attributed to the stats VEC since unit 1 is parse-line's `[name t]` ROW tuple: O6.2's
  splice (-agg-splice-of) does not take the stage. Not parse-tenths: a parse-line with no user call (parse-long inline)
  builds it too (1,308 B a row, 2 class-7), and so does one calling a trivial user fn. The CORRECTION: units 2–3's tuple
  work aimed at the wrong vector; its correctness fixes stand.
  Next, named: why -agg-splice-of refuses vanilla's stage — its gates in order: the stage entry's verdict "pure"
  (-fnth ent 3), the flags (:dynamic :twice-defined :macro :prim-hint), one plain parameter, -agg-splice-tails-ok?,
  -agg-splice-forbidden?, the reserved names, -agg-splice-scope-ok?, then the barrier (-agg-splice-barrier?). Read it with
  agg_stage_splice_test's positive-control stage spelled at vanilla's site, then fix the gate that refuses a semantically
  equal stage.

### Nov 23, ~4:00 AM ET — C11 lane A, unit 6: the splice refuses EVERY stage in a real compile, the test's control included

Bisection from agg_stage_splice_test's known-good stages toward vanilla's parse-line, at a real site in a compiled program
(probes/c11/spl2.vs, splv.vs; CP17, one worker, 20,000 rows, bytes exact; the stats already in the PSCR table, so a
spliced stage leaves ~49 B a row and an unspliced one builds [name t], 2 class-7 a row):

| stage at `(map g …)`                                                                                                       | B a row | class-7 a row |
| -------------------------------------------------------------------------------------------------------------------------- | ------- | ------------- |
| none (pre-built pairs, `pair-id`)                                                                                          | 49      | 0.04          |
| `(defn rowr [r] [(nth r 0) (nth r 1)])` — the test's first positive control                                                | 1,201   | 2.04          |
| `(defn row1 [line] [(subs line 0 1) 1])` — the test's barrier vehicle                                                      | 1,188   | 2.00          |
| parse-long inline, no user call                                                                                            | 1,308   | 2.04          |
| vanilla's parse-line                                                                                                       | 1,348   | 2.05          |
| So the refusal is not in parse-line's body: no stage splices at a real site. agg_stage_splice_test passes because its walk |         |               |
| rows hand vs.macros/agg-walk-form hand-built inputs (every def noted "pure", a synthetic census — walk-sc / census-of),    |         |               |
| never the analyzer's. The refusing gate is in what analyzer.vs feeds the walk at a real compile — the stage entry's        |         |               |
| verdict (agg-note-def! stores (agg-verdict-of q) from f1-verdicts), its flags, the census / shifts, or the poison — not    |         |               |
| in -agg-splice-of's shape checks. Naming which needs the compiler instrumented: -agg-splice-of is a private, direct-linked |         |               |
| callee in the shipped builder, so a session redefinition does not reach it; the vehicle is THE SESSION on a :redef dev     |         |               |
| image (one link, price row link-redef 524 s), then the fix, then the probe pair. No fix made; no build run.                |         |               |

## 2026-11-22 9:10 PM ET — every request of this session, nothing dropped

Operator, 2026-11-22 9:03 PM ET: "Well there's definitely no dropping shit. Undrop everything." Audit: every operator message of
this session (114, read from the transcript) against the tree at b80d5f3837. DROPPED marks an ask that fell out of my
11-22 sixteen-item list or was narrowed inside it. Owned by Claude.

| #  | ask (source)                                                                                                                                                                                                                                                | state                                                                                                   | carried by                    |
| -- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- | ----------------------------- |
| 1  | emitted cohost 1BRC program, measured on the mesh, made fast (handoff step 4)                                                                                                                                                                               | open                                                                                                    | W3-C (running)                |
| 2  | **sister runtime: TeaVM inside the VS module for JVM-only calls, the shared-memory mailbox (cohost.bodies over Eve), basilisp** (handoff "after that")                                                                                                      | **DROPPED** from the 11-22 list                                                                         | wave 4, after 1               |
| 3  | land, then get it all merged to main (11-21)                                                                                                                                                                                                                | main at CP13 169080da95; the push to main was refused by the session's permission check                 | operator approval of the push |
| 4  | **allocate nothing / reclaim nothing on every stream: io→disk, disk→io, io→io, disk→disk, io→atom, atom→atom, atom→disk** (11-22)                                                                                                                           | **DROPPED (narrowed)**: only string/list/re-seq cursors and the sequence/eduction view were built       | wave 4 unit                   |
| 5  | **U2 open rows: K7 transduce retention (106 B/elt, bar 4), map rows (2.1-3.2 KB/entry, bar 1 KB), the multi-arity call**                                                                                                                                    | **DROPPED**: not worked since 11-22                                                                     | wave 4 unit                   |
| 6  | U3 view meets its speed bars (sequence at 2-3x transduce today)                                                                                                                                                                                             | open defect                                                                                             | wave 4 unit                   |
| 7  | automatic parallelism over real programs (U4); the splice's purity verdicts at real sites                                                                                                                                                                   | U4 landed CP17; verdict "unknown" for add-row & helpers found                                           | W3-A (running)                |
| 8  | keep reference code until replaced (11-22)                                                                                                                                                                                                                  | the hook U2.2 deleted is restored as docs/reference/auto-par-hook.vs                                    | done this entry               |
| 9  | U5+U6 retire the ->> hook and dead families, only after replacements exist                                                                                                                                                                                  | open                                                                                                    | after 7                       |
| 10 | delete the hand-written row fold once the generic path matches it                                                                                                                                                                                           | open                                                                                                    | after 7                       |
| 11 | **perf brief findings: jolt/compile-forms exits 1, jolt/gc-arrays reads 0 ms**                                                                                                                                                                              | **DROPPED**: never worked                                                                               | wave 4 unit                   |
| 12 | F2 matmul n=500 memory; the java.lang prelude compile (~85 s per jolt bench)                                                                                                                                                                                | open                                                                                                    | W3-B (running)                |
| 13 | reds: pkt_a2_numbers compile wall; door_tuple_test 38/42; threading_qualified_heads_test "page not resident"; self-test core link + user macro breadcrumb; mesh-link sidecars FAIL x6 (item 9, the boot snapshot); reader message for a bare combining mark | open (rule 25: bugs are the work)                                                                       | wave 4 unit                   |
| 14 | build as a library of itself: parallel everything AND folded into VS, no Python (11-22)                                                                                                                                                                     | step 3 running; 4-7 open; **step 8 (the Python half) was DROPPED until b80d5f3837**                     | W3-D, then wave 4             |
| 15 | partitioned mint cannot merge a split file (order line)                                                                                                                                                                                                     | open                                                                                                    | W3-D                          |
| 16 | bank bench/STATUS.md with every landing                                                                                                                                                                                                                     | CP15-CP17 banked                                                                                        | each landing                  |
| 17 | wave 3 landing: re-mint STALE sources, link, land, named tests, quick smoke                                                                                                                                                                                 | open                                                                                                    | after W3 lanes                |
| 18 | fleet lint `bb lint`                                                                                                                                                                                                                                        | valuescript not adopted (PSA: no hand-adoption ahead of the formalization lane); cohost checked in W3-C | —                             |

Done this session, with receipts in the entries above: boot program, core.clj 0 errors, JVM check, defonce,
alter-meta!/meta semantics, 20 fixed params, runtime undefer spike (CP13), multi-threaded `vs run` by default with no
Python on the run path (CP17), 4-worker race, retire_class15, check-js, the eve mint (E 2852), ruling recorded verbatim.

### Nov 23, ~5:00 AM ET — C11 lane A, unit 7: why no stage splices at a real site — three producers, read in THE SESSION

Vehicle: THE SESSION (vs-embed --exec-load abi, `session exec lazy`) on the :redef dev image of CP17's records
(/home/user/valuescript/.work/dev-image/w19/link/byform.wasm), vs.macros/agg-walk-form called over the analyzer's real
inputs against agg_stage_splice_test's hand-built ones, one input swapped at a time (driver .work/ses/drive.py):

1. THE DEFN'S NAME META. agg-defs' entry of (defn rowr [r] …) holds a name symbol carrying {:arglists ([r])}: macros.vs
   defn-name-meta attaches it onto the SOURCE's symbol (vs.reader/__vs-attachMeta), after agg-note-def! noted the form —
   (defn q2 [x] x) read nil name meta before expand-defn and the arglists after. -agg-splice-spine-ok? then refuses
   every defn as one written with name metadata. Swapping only that entry's form for the read one: KEPT -> SPLICED.
2. THE CENSUS'S SECOND :DEF. agg-census-root! walks the (def name (fn name …)) expansion as another root: two :def
   events of the name, so clause C (exactly one census :def per closure name) refuses. Hand-built census + the expansion's
   event: SPLICED -> KEPT.
3. CLAUSE D. -agg-barrier-interval-ok? refuses ANY def in a root between the stage's and the site's, so a stage defined
   above its step (vanilla: parse-line, add-row, fold-chunk) never splices: (defn pc …) with parse-line's body, written
   after add-row, spliced at its site; parse-line above add-row did not.
   With all three changed in the session (clause D's session copy kept at its 3-arity, the image's caller being direct), a
   fresh namespace of vanilla's forms compiles parse-line__aggcap (and rowr's, pa's … pd's) — every stage splices.
   The change list (rule 22), the build carries this and nothing else:

- macros.vs defn-name-meta / defn-core: the meta on a fresh symbol of the name (the source's own reader meta copied
  first), the expansion written with it; the source form untouched.
- analyzer.vs agg-census-expansion? / agg-census-root!: the defn's own expansion adds no census event (its root counts).
- macros.vs -agg-closure-names? / -agg-barrier-interval-ok? / -agg-splice-barrier?: clause D refuses a def between
  only of a name the inlined body can mean (a closure name: the unit's def of it or the qualified name it spells);
  shifts and macros still refuse.
- core.vs prog-h-tup-class's compares (934faa9295, STALE) ride the same harvest.
- test/vs/splice_real_site_test.vs: a REAL site (stage above its step): the capture def exists, the answer equals the
  generic fold's, and class-7 blocks over 4,000 rows stay under 400 (kept: ~8,000).
  **Outcome (~6:30 AM ET).** Probe pair 38eb2ee80d2321b0 (core 23dfb9c09440db8b) from a6a18ff424: link 6:57 (byform VALID,
  arm check CLEAN), land 3:53 (SPEED-GATE 7.28 s against 6.98, ratio 1.04 over 1.034 at load 6.4 — a probe, recorded).
  Its nine files copied into the worktree for the runs only, CP17 restored after. attr3.vs fold-full (one worker,
  20,000 rows, bytes exact): **1,343 -> 191 B a row** (class-7 40,893 -> 893). vanilla_main VS_F6=0, v500k, chunk 20,000:
  | pair | 1 worker fold-ms (load) | 4 workers fold-ms (load) | |---|---|---|
  | probe 38eb2ee8 | 9,042 (7.7) · 7,520 (8.3) | 8,366 (7.6) · 6,749 (8.5) |
  | CP17, right after | 12,910 (15.1) · 14,627 (15.9) | 8,977 (15.1) · 11,355 (16.9) |
  The box's load doubled between the two sets, so the ms are not a like-for-like ratio; the bytes are. Every run's answer
  (the two output lines) hashes 9259dd6c5f12 on both pairs. Tests on the probe pair: splice_real_site_test,
  agg_stage_splice_test, fold_par_test, fold_site_test PASS; pscr_agg_test WALLED (form 34, ClassCastException "cannot
  cast object") — identically on CP17 (pre-existing, the 2026-11-14 note's "stops at a ClassCastException in one form").

### Nov 23, ~7:30 AM ET — C11 lane A, unit 8: pscr_agg_test's wall, and the generic path's time on probe pair 38eb2ee8

**pscr_agg_test (rule 25).** Re-derived on CP17: the file walled at load ("RUN-TRIP form 34 … ClassCastException cannot
cast object"; deftests run as they load). Form-boundary bisection (prefixes of 16 / 20 / 25 forms load, 30 walls), then
the two deftests apart: deopt-and-keys. Its "deopt after 413 keys" row folded (concat (lines-of 413) [["oslo" 12.0]])
through fold-chunk, so row-of met the PAIR ["oslo" 12.0] and str/index-of threw — as Clojure's .indexOf of a
non-CharSequence does. The producer is the test: the row now folds pairs (fold-pairs / generic-pairs). Unwalled, two rows
failed: permuted-operand-upd expected {"oslo" [12 -2 9 3]} (a min/sum answer, one key of three) where Clojure's answer is
{"oslo" [5 5 9 3] "bergen" [3 3 7 2] "troms" [0 0 0 1]} — the fold's answer; the row now asserts that and the generic
spelling's equality. Left: with-redefs-runs-the-original-form ({"oslo" [1 1 1 1]} expected, [5 5 5 1] answered) — the C-9
check does see the redefinition and runs the original form, but the original (reduce add-row …) binds add-row directly
(the 2026-11-14 note: "VS binds an already-compiled caller directly"), so with-redefs is invisible to it: a language
defect of direct binding, not F5's. 164 passed, 1 failed after the fix (2cb6b627b1).
**The breakdown on 38eb2ee8** (brk.sh: van_split + scale2, VS_F6=0, v500k, chunk 20,000; box load 15.5–17.2 on 4 cores,
so every ms is inflated against the 6–8-load figures of unit 1 — the ratios hold, the absolutes do not):

| workers                                                                                                                | split (serial) | chunk folds (doall-pmap) | fold + merge | merge alone (serial) |
| ---------------------------------------------------------------------------------------------------------------------- | -------------- | ------------------------ | ------------ | -------------------- |
| 1                                                                                                                      | 2,507          | 7,251                    | 8,217        | 1,216                |
| 4                                                                                                                      | 2,277          | 5,584                    | 6,578        | 1,326                |
| The chunk folds stay the largest even at 191 B a row; the serial split is second. No change made in this unit: at this |                |                          |              |                      |
| load a per-row change is not measurable against the noise, and the row fold's 40 ms is a byte-level SWAR scan the      |                |                          |              |                      |
| generic per-line path is two orders from.                                                                              |                |                          |              |                      |

### Nov 22-23, 6:54 PM-11:05 PM ET — F17 (wave 3 lane C): the cohost 1BRC program on CP17, its compile cut 4,008 -> 1,247 s

Tree: detached c14533952c (CP17, builder 9556c54e4560cc06), cohost-main 7b35acd (boot19.wasm), wasmtime 45.0.1, NK1 v500k.

- **Re-record + re-emit** (boot19, record-emit10.repl pointed at /w/f17): 248 s, 833 events, emit failures 0; the program is
  byte-identical to CP12/CP13's (83bc522d35777dc1). Reference vanilla_main: w1 fold 26 ms, w4 30 ms, hash 9259dd6c5f124c92.
- **Before, CP17 as shipped:** `vs mesh` compile + first run 4,008 s (load 6-9): THE SESSION (one process, 3,304 prelude +
  935 program forms) 3,520 s, renumber ~100, link 93, mesh link 90. Cached: w1 fold 24-33 ms, wall 1.5-2.0 s; `vs run
  --workers 4` 37-47 s a run (fold 22-37 ms). Path: ROW ("site: stats takes the streamed row fold over lines"). Every hash right.
- **Cause 1 — a false macro route:** the program defines no macro; a comment in src/java/lang/Double.vs and cohost/io.cljc's
  #?(:clj …) defmacro sent it to THE SESSION. Fix 7ed64258a2 (macro_live). Windowed instead: 3,324 s, fold 26-47 ms.
- **Cause 2 — every window walked the whole file:** 11 windows of ~300 roots each analyzed + IR'd all 4,121 (15-16 min a
  window). Fix 6ce9f63ef8 (boot.vs `start` stops a `pair` window at its end; last window launched first). Probe pair
  f83dbb0251ff3b38: window outputs byte-identical to CP17's (vanilla_main, 2 windows). Cohost compile **1,247 s** (lock held,
  mean load 7.3), windows 79-693 s; answer 9259dd6c5f124c92, fold 32 ms. Not landed: the boot.vs change needs a landing.
- **Cause 3 — `vs run --workers N` skipped the run cache:** fix 7ed64258a2 (bin/vs): 1.40-1.51 s.

### Nov 23, 12:00-12:10 AM ET — F17 unit 2: the bar, up1_compiler_macro, and where the cohost compile goes (measured)

Tree 78196f6f4b (CP17 9556c54e), every compile alone under /home/user/w/heavy.lock, VS_COMPILE_CACHE=0.

- **The bar:** vanilla_main cold `vs compile` 83 s (load 1.4, one window).
- **up1_compiler_macro_test: slow, not hung.** Its ^:vs/repl ns composes the REPL engine in front of it: 1,008 forms,
  586,999 B, 5 windows. Compile 196 s at load 1.8 on CP17 (compose 28 s · windows 138 s · link 11 s · source map 16 s),
  151 s on the probe builder (6ce9f63ef8: windows walk 238/542/703/772/1008 roots instead of 1008 each). The 240 s
  bound walls it at load ≥ 5 on either route. Its prelude — src/java/io/*, clojure/java/io, java.util.Date/TimeZone,
  vs.cljs.json, vs.host, vs.fetch, vs.term.io, vs.repl.* — is outside toolchain/eve-closure.txt, so no served stream
  covers it (E15b serves only the Java math prelude).
- **The cohost compile, per namespace** (THE SESSION's T rows of the 4,008 s run; µs summed, 1,464 s in all): the
  composed libraries 1,259 s (86 %) — cohost.shim 612 s / 1,179 forms, cohost.adapter 114, cohost.io 90,
  unicode-ranges 54, thread 48, http 47, atom 36, memory 28, VS's java.* shims ~150 — against the program's own 205 s
  (stock core.clj as cohost.core 136 s / 762 forms, vanilla-1brc 41 s). The stock core.clj forms are not the cost.
- **The cut both need:** serve the library prelude as a record stream instead of compiling it per program — (a) the REPL
  engine and its java.io prelude joining the vendored closure (eve-mint), (b) an external root's libraries (cohost's
  src) minted once per builder + source digest from a dump. Not built in this round.

### Nov 23, 12:44-2:50 AM ET — F17 unit 3: THE LIBRARY STREAM (31f3d05ddb) and the compose memo (21e12e9e5e)

CP17 builder 9556c54e (installed; the boot.vs window stop is not landed), every compile under the heavy lock.

- **up1_compiler_macro_test:** compile cold 237 s (mints 5 runs, 1,015 forms) -> served 61 s (2 windows, 30 forms);
  `vs test` 62 s, inside its 240 s bound (was walled). Run output identical cold vs served: 11 passed, 5 failed — the
  same 5 in the unserved build (load-string `require … :as` "No such namespace: st8/st9"; three defmacro-in-load-string
  rows "Syntax error"): pre-existing defects, open.
- **cohost 1BRC program:** cold 2,089 s (mints; 12 windows, last first) -> served 412 s (2 windows, 851 forms: shapes +
  the program); `vs mesh` w4 served compile + run 513 s. Answers 9259dd6c5f124c92 on cold, served, and 3 cached w4 runs
  (1.48-1.61 s, fold 33-36 ms).
- **Compose:** 44.5 -> 16.5 s per composition after the memo (a compile composes twice); the served compile not re-measured.
- Gap to the bar (83 s + the program's 205 s): the served compile's two windows each analyze all 851 forms on this
  builder (the window stop needs the landing), plus ~33 s of composing. A served compile attaches no source map.

### Nov 23, 2:56-6:00 AM ET — F17 unit 4: served source maps, up1's rows, the served cohost compile re-measured

CP17 builder 9556c54e, heavy lock. Commits 4fcb6d4795 (join's one base, attach on for served compiles, do unrolled in
load-string, the stream key without the tool's sha) and 6c5e379e31 (REPL defmacro's Var :macro, `resolve`).

- **Source map on a served compile:** the attach spun because served-stream join grew its base per program run while
  windows carry whole-file form indices (the second window's labels form1051..1070 past the last, 1044). One base now;
  the served cohost compile attaches its map (map-attached), its answer 9259dd6c5f124c92.
- **Served cohost compile end to end (21e12e9e5e in, map on):** `vs compile` 410 s (load 2.4); `vs mesh` w4 compile +
  run 512 s. Cold mint 1,432 s (load 1.4). Run: fold 23-33 ms.
- **up1_compiler_macro_test:** 11 -> 14 of 16 (JVM Clojure 1.12.0 answers checked: "A" "A" 7 :defined [true true]).
  Open: c0174 (:defined) — the template's `~@(map …)` is lazy, realized on the JVM during the second def's analysis after
  the first def interned the var (`~(…)` answers :undefined on the JVM too); VS prints the expansion at macro return.
  c0292 (7) — after a REPL defn with an attr-map, (meta (var f)) is {:ns :name} only (scratchpad probe2/mprobe.vs).
- pkt_c2_eval_repl 29/29, hi_repl_refusals 20/20, hi_repl_methods 32/34 (string `.indexOf`/`.lastIndexOf`: `Unable to
  resolve symbol: vs.core/prog--string?--1` — not touched by these changes). up1_ns_reflection 0/10 with the stream off
  too (a static artifact's load-string).

### Nov 22, 10:15 PM – Nov 23, 6:30 AM ET — C11 lane A2: THE BYTE ROW built, correct, and measured SLOWER — gated off

Tree 8a4df47b17 + this lane's commits; old arm = probe pair 38eb2ee8 (the splice), CP17 builder for every harvest.
**Built (macros.vs, "THE BYTE ROW"):** a spliced site whose ONE stage reads its line only through str/index-of (one
ASCII char), subs (a literal start over an ASCII prefix, or an index of the same window), parse-long, first, =, not and
Long arithmetic — its closure defns (sd item 5, each under the site's C-9 guard) inlined — is compiled at macro time to
byte reads of the line's own bytes: pass 1 -wc-norm (A-normal form, binders renamed, numeric ifs pushed to tails), pass 2
-wc-comp (window / index / Long descriptors; rt-scan16 for index-of; an 18-digit loop for parse-long), the key probed by
its bytes (vs.ThreadUnsafePscr/probe), the fields read and written as the slot's own words, the key string made once a
key on a miss (tier 1's helper). Every row it does not model DEOPTs from that row (a non-ASCII byte before a literal
offset, `+`, >18 digits, no `.`, a `:`-led key, a value past int32). Anything else keeps today's row. Answers: the session
(dev image w19) and both probe pairs equal the no-fuse reference on v40k, multibyte and edge rows; vanilla_main's output
hashes 9259dd6c5f12 in every run below.
**Measured (specs/fold-fix/probes/a2/lr1.vs / lr2.vs, one worker, chunk 20,000 of v500k, bytes exact):**

| pair                                                                                                                         | vector arm B/row · µs/row | LineRange arm B/row · µs/row |
| ---------------------------------------------------------------------------------------------------------------------------- | ------------------------- | ---------------------------- |
| 38eb2ee8 (old, spliced row)                                                                                                  | 190 · 5.6–5.9             | 318 · 8.2–8.5                |
| ead13b7e (byte row, ld64/st64! calls)                                                                                        | 1,659 · 24.6–28.9         | 3,164 · 59–65                |
| 28e7c53d (byte row, no numeric if, slot words inline)                                                                        | 2,204 · 31.0              | 3,699 · 64.2                 |
| Per class on 28e7c53d: 51.3 class-3 (INT32 box) blocks a row, 0.05 class-7 — the row runs (no [k v], no deopt) but every     |                           |                              |
| byte read, offset and digit is a box: the fused fold's frame is not a rung frame (jit_wasm.vs w5-why-veto: a frame holding   |                           |                              |
| a numeric call the rung cannot class is boxed whole), so no form-level spelling unboxes it. The row fold's __row-scan is its |                           |                              |
| own defn of long-cast operands — a rung frame.                                                                               |                           |                              |
| **vanilla_main fold-ms, 4 workers, interleaved 5 rounds (load 1.4–2.3, 5:38–5:41 AM ET), best · median:** old 38eb2ee8       |                           |                              |
| VS_F6=0 2,371 · 2,538 · new 28e7c53d VS_F6=0 2,415 · 2,495 · VS_ROW=0 (F6 on, arm A' on) 2,391 · 2,535 · VS_ROW=0            |                           |                              |
| VS_F6_LINES=0 2,439 · 2,514 · default (the row fold) 22 · 24. No generic configuration moved (within noise); gap to the row  |                           |                              |
| fold ~105x. Not measured here: whether vanilla's chunks reach the byte row at all under the mesh (its rows may not be flat   |                           |                              |
| leaves — line-range-leaf? — so the window arm keeps the old row); lr2's per-row cost says it would not help if they did.     |                           |                              |
| **Also found:** vs.ThreadUnsafePscr/add-row-w! (11 args) and add-row! (9) are not callable from a compiled program — the     |                           |                              |
| session answers `E … add-row-w!` / `E … add-row!`, pair 38eb2ee8 `RUN-TRIP form 13 vs.ThreadUnsafePscr/add-row-w!`           |                           |                              |
| (bytewin_test's §8 rows call it). VS_ROW=0 added (rd-row-on?: the row fold's A/B switch, a guest switch).                    |                           |                              |
| **Kept:** the byte row OFF unless VS_BYTEROW=1 (macros.vs byterow-on?), arm A' back to off. Lost time (rule 22): two probe   |                           |                              |
| pairs (~16 min of builds each, plus ~1 h queue each on the shared lock) — the first carried the uncallable add-row-w!        |                           |                              |
| (found only on a pair), the second the boxing (found only on a pair). Next unit, named: the byte row as its own defn — a     |                           |                              |
| rung frame whose operands are long-cast, its kernel answers cast to long — checked with VS_RUNG=why before any pair.         |                           |                              |

## 2026-11-23 9:10 AM ET — streams 2, 3, 7 handed to one agent (handoff WIP)

The local lanes for streams 2, 3 and 7 (docs/handoff/streams-2026-11-23.md) are stopped; everything they held is on
claude/pensive-einstein-3n121g. The receiving agent starts from the branch tip at or after this entry.

- **Stream 2 (A2), WIP `1f9eda6e23`** (merged `13fe8a0ad6`): each line fold gets its own `<stage>__bloop<k>` walking a
  whole LineRange chunk; the line arm calls it once per chunk; `VS_BYTEROW=trace` prints a BYTEROW line per chunk.
  Session-checked only: VS_RUNG=why shows no RUNG-OFF for the generated function (a SCOPE-OPEN per iteration at the
  probe call); answers = reference on v40k + edge rows. Not done: harvest, probe pair, B/row and time, the mesh trace.
  Next: harvest macros.vs, one probe pair; vanilla with `VS_ROW=0 VS_F6_LINES=1 VS_BYTEROW=trace` (count BYTEROW lines);
  lr2.vs with `VS_BYTEROW=1` vs unset (B/row, µs/row); interleaved A/B. The 9-arg call defect (`add-row!` ArityException;
  `add-row-w!` 11 args) is diagnosed, producer likely boot.vs `st_resolve`/`st_callable` — not fixed.
- **Stream 3 (W3-B), WIP `44ba53b833`** (merged above): w5-holds? no longer answers true for var refs, quotes, nested fns;
  interop is read like an aget. Static attribution of the 1.06: the gate probe `hex`'s message loop (line 44, 250k
  iterations) and output loop (line 86) opened marking scopes though neither holds an aget value; smaller costs: the
  mark's open (22 instructions vs 6), two toss tests, one extra descriptor lookup per store. Unminted, unmeasured. Next:
  mint jit_wasm.vs, one probe pair, the 5-round gate alone, micro loops, matmul 200/500 at 1 and 4 workers.
- **Stream 7 (D2, D3):** nothing local; D2's temporary probe-rows commit is `specs/handoff/patches/`.

## 2026-11-23 ~9:33 AM ET — streams 2, 3, 7 (one agent): the probe pair's change list, frozen (rule 22)

Tree 35e18f91bd (branch claude/gracious-babbage-0odvl3 over 5708556a81), shipped pair CP17 (builder 9556c54e, kernel
ad3b0e7f). Box: 4 cores, 15 GB, this agent's alone (load ~1). Built in a worktree (/home/user/w/bt) so the tree's
records/ stay as committed; the pair's files are never committed.
**Measured first, on CP17** (`vs run`, 20,000 ops, specs/fold-fix/probes/s7/*.out, load 1.0–1.3):

| op                                                                                                                         | B/op | where (rows lapped alone)                                                                               |
| -------------------------------------------------------------------------------------------------------------------------- | ---- | ------------------------------------------------------------------------------------------------------- |
| `swap! a + 1`                                                                                                              | 673  | the `+` read 256 + the pin's cell 32 + rt-atom-peek's 64-B copy + the CAS's five 64-B copies 320        |
| `swap! a plus-var 1` (a def'd var)                                                                                         | 417  | the pin 32 + the peek 64 + the CAS 320                                                                  |
| `reset! a i`                                                                                                               | 481  |                                                                                                         |
| read `+` as a value                                                                                                        | 256  | lookup-value: vr_reg's 64-B registry copy (x2: vr_lookup, vr-get-tail) + hm_get_or_off's 64-B buffer, … |
| read a user defn as a value                                                                                                | 897  | make-fn-value/1 (not attributed further)                                                                |
| **CORRECTION (stream 2):** the "9/11-argument call defect" is a phantom. On CP17 a compiled program's                      |      |                                                                                                         |
| `(vs.ThreadUnsafePscr/add-row! tab "oslo" 5 5 5 1 0 0 0)` answers 0 and `add-row-w!` at 11 args answers 0; user defns of   |      |                                                                                                         |
| 9 and 11 params answer 45 / 66 (specs/fold-fix/probes/s2/arity9.vs, .out). The failures came from bytewin_test §8, which   |      |                                                                                                         |
| calls a retired PSCR API: `open!` with 4 args (it takes 5), `add-row!` with 6, `add-row-w!` with 8, and `promote` /        |      |                                                                                                         |
| `probe-and-update!`, which exist nowhere in the tree. The producer is the test (retargeted below); no linker change.       |      |                                                                                                         |
| **CORRECTION (session):** THE SESSION on the :redef dev image of CP17's records (69da4cc0) traps (`unreachable`) compiling |      |                                                                                                         |
| `fold-chunk` once unit 7's census forms make the splice engage (with or without VS_BYTEROW) — cause not found here; a      |      |                                                                                                         |
| suspected `(declare x)` unbinding a value def is disproved ((def zz (atom 5)) (declare zz) @zz → 5, bound? true). So the   |      |                                                                                                         |
| VS_RUNG=why check runs on the probe pair's own compile instead (rule 7: changed tactic after two failures).                |      |                                                                                                         |
| **The build carries, and nothing else:**                                                                                   |      |                                                                                                         |
| kernel leg (kernel-rebuild, KERNEL_KEYSTREAM=1, fresh dir, window 160):                                                    |      |                                                                                                         |

1. thread_word.vs — ThreadUnsafe_THW_CAS_SCRATCH / _PIN_TAB / _PIN_TOP / _ATOM_SCRATCH / _HM_SCRATCH appended; thw_memo k 5, 6;
   thw_pin_top(_set), thw_atom_scratch, thw_hm_scratch (stream 7).
2. atom.vs atom_cas_x — its two prepared copies in THE ATOM SCRATCH (stream 7).
3. hamt.vs hm_get_or_off — its buffer in THE HAMT GET SCRATCH (stream 7); + D3's map step (d324a671a2).
4. tally.vs / alloc.vs / eve_core.vs / header-map.vs — F2 as merged (805abc582f … 36c64fd59c, 05062b22e9) (stream 3).
5. runtime.vs — the unsigned memory-end compare (fde23ec814) (runtime leg).
   kernel ports (specs/macro/tools/ndefn.sh --all, K1 records re-encoded by the CP17 builder's kernel-encode):
6. program_runtime.vs — F2's imports and rows; stream 7: katom_now via tally_atom_now, THE CAS SCRATCH (kcas, kcas_id,
   kwrite), THE PIN STACK (rt-epoch-pin / -unpin), vr_find_user's probe in the scratch; D2's key scratch, write-line;
   D3's map cursor; af332ff172's redef scan.
7. vars.vs — vr_reg via tally_atom_now (stream 7).
8. boot.vs — the tree's (D4's breadcrumb + boot snapshot, F17's window stop) — re-encoded because its records are stale.
   corpus (session-start.py harvest, CP17 builder): core.vs, analyzer.vs, analyzer_scope.vs, interop.vs, macros.vs (A2's byte
   loop 1f9eda6e23; unit 7's splice), jit_wasm.vs (F2 + 44ba53b833 w5-holds? + the callee walk), wasm/backend.vs,
   jit/runtime_abi.vs — as the tree has them. Known limit: core's records are emitted by the CP17 emitter (no universe
   re-mint on a probe), so core's own inline agets carry CP17's scope opens.
   Then linkstream · byform-link (K1) · byform-land (its SPEED-GATE vs CP17). No second link.
   **Measured on the pair, each A/B interleaved against CP17 with the load beside it:** speed gate alone (5 rounds);
   matmul 200 peak RSS and 500 at 1 and 4 workers; vanilla_main fold-ms (VS_ROW=0 VS_F6_LINES=1, VS_BYTEROW unset / 1 /
   trace) and lr2.vs B/row, µs/row; the VS_RUNG=why compile of the byte loop; probes/s7 B/op; tests d2_stream_alloc,
   d2_line_source, tatwd_d3_bars, tatwd_u2_kernel_rows, tatwd_u3_view, byte_row, reduced_tag_tally, retire_class15_proof,
   fold_par.

### Nov 23, 9:36–10:46 AM ET — streams 2/3/7: the probe pair built (builder 0d0b694b, core 83d1ca5a, kernel e18ec631)

Tree 44787573b8 + the two build fixes below (local input commit d5862b0a49), built in /home/user/w/bt; nothing of the
pair is committed. Steps and walls (this box alone, load 0.5–4): K1 kernel-rebuild 467 s (1,811 bodies, 12 windows) ·
the three ports re-encoded K1 in 3.5 min by batched encodes (`specs/macro/tools/ndefn-batch.sh`; one defn a process
had done 241 of 3,034 in 631 s) · the corpus harvest 1,341 s (8 files, 0 E rows; `records.py check` stale 510, every one
provenance — CP17-builder records under the CP16 builder of record — doubled 31 → 0) · runtime leg 97 s · linkstream 6 s ·
byform-link 690 s (VALID 17,936,905 B, arm check CLEAN) · byform-land 280 s.

**Defects met on the way, fixed at their producers (committed on the branch):**

- `scripts/kernel-rebuild` sourced `art_table` without `art_sha_prime` / `_ART_SHA_OF` (the launcher's 21e12e9e5e): every
  `art_table` call read `_ART_SHA_OF: unbound variable` under `set -u` (`05bf4515b6`).
- `core.vs` called `prog-h-hof-xfdone` (D3's ae9d6e990c) above its defn with no declare: the harvest refused
  (`E … Unable to resolve symbol: prog-h-hof-xfdone`, form 1085) (`dd086231ff`).
- A layout link `vs -> /abs/path` is not followed under WASI's `/` preopen: the land's sha256 tool read nothing; the link
  must be relative, as the landing scripts make it (`vs -> ../..`).

**Stream 7 — what a write costs, CP17 → this pair** (`specs/fold-fix/probes/s7/{fnval,swapparts}.vs`, 20,000 ops, one
worker, bytes exact, load 1.5–2): `swap! a plus-var 1` 417 → **1** B · `reset! a i` 481 → **1** B · `swap! a + 1` 673 →
129 B (the `+` read's one 128-B block left) · read `+` as a value 256 → 128 B · a user defn read as a value 897 → 641 B ·
peek + CAS 385 → 1 B (3,049 → 663 ns) · pin + unpin 32 → 0 B (615 → 129 ns) · rt-atom-peek 65 → 1 B. Tests on the pair:
d2_stream_alloc and d2_line_source pass (CP17: d2_line_source 24 passed, 3 failed); tatwd_u2_kernel_rows, the l07 swap /
validator / watch set, lazy_atom, lazy_seq, mm_g1_registry_atoms, swap_non_atom_pin, future_pins, deref_semantics,
reduced_tag_tally, retire_class15_proof pass; kcas_displaced_old 10 passed, 2 failed as on CP17 (its identity-CAS fix,
f29c7aa841, is not in this pair).

**Stream 3 — F2 on this pair.** Speed gate alone: 1.08 (the land's 3 rounds, 7.62 vs 7.03 s), 1.13 (3 rounds, 7.58 vs
6.72), 1.11 (5 rounds, 7.40 vs 6.69); load ≤ 1. STOP: 5–10 % over 1.034. Attribution (specs/fold-fix/probes/s3, /home/user/w/s3):
the probe's `hex` compiles to the same 10,917 instructions on both pairs (4 of its scope opens marking); the micro loops,
interleaved 3 rounds, load ~1: an `aset` of a boxed int +10.5 %, of a fresh string +16 %, the schedule loop's shape
+17 %, a small-int `aset` +5 %, pin + unpin −23 %. The cost is the overwritten box's release (CP17 run-kept it: a leak);
the producer is the box itself — `int-array` / `double-array` elements are value words, so every int past the raw range
and every double is a heap box that a store must release.
matmul: 500 at one worker still traps on this pair (2,039 MB, 207 s; CP17 2,130 MB, 250 s). What an overwriting `aset`
leaves live (`release.vs`, the third of three churns): a plain loop CP17 +20,000 → this pair −468 (all released); but
matmul.vs's own shape at n=150 keeps all 3,429,694 of its stores on BOTH pairs, here in 1,366 full 10-KB floor-chain
blocks — the read floor files them under a depth that stays open across the whole of `matmul`. Not the depth-0 mark (a
literal n and no read before `matmul`: unchanged — two of my suspects disproved). Naming that depth needs a row that
reads the thread's RMASK / DEPTH / FLR, a kernel change: the next build.

**Stream 2 on this pair** (`specs/fold-fix/probes/s2`, /home/user/w/ab-rows.out, 20,000 rows, one worker). The 9- and
11-argument calls (add-row!, add-row-w!) are a PHANTOM: both compile and answer right on CP17 (`s2/arity9.vs`); the one
red, bytewin_test §8, was the test calling the retired 4-argument shapes (retargeted, 05bf4515b6). The line arm of `lr2`
(VS_F6_LINES=1) 318 B / 13.9 µs a row against the vector arm's 192 B / 9.6 µs; the byte loop (VS_BYTEROW=1) 3,886 B /
80.9 µs a row, ~100 class-3 boxes a row; answers equal (407 stations) on every arm. The producer: the row runs a
SCOPE-OPEN per row at the `vs.ThreadUnsafePscr/probe` call, and `probe` takes boxed Long arguments and answers `cbox_i32`
of an address — the row's words are boxed at a call the loop makes per row. Not built: a probe the rung lowers to a raw
op (no call, no box).

### Nov 23, 11:53 AM–12:10 PM ET — pair 2: the cross-thread trip is the boot port's; println loses its newline (fixed)

- **Pair 1's cross-thread regression.** On pair 1 a core fn value invoked on a worker trips: `(pmap inc …)`,
  `(fold 50 + + …)`, vanilla on the mesh (`RUN-TRIP form 17 throw {nil nil}`, `worker 1 trapped`); CP17 runs all three.
  Pair 2 is pair 1's records relinked with ONE change, CP17's `vs.kernel.wasm.boot` records instead of the re-encoded
  ones (/home/user/w/relink-boot.sh; mine kept in /home/user/w/b237/boot-probe): `pmap` (1 2 3 4), `fold` 4950, `future`
  45, vanilla w4 runs — the trip is in boot.vs's changes since CP17, which the landing re-encodes: D4's boot snapshot
  (3314983067) and F17's window stop (6ce9f63ef8). Not yet attributed between them; the next landing must not carry the
  re-encoded boot port until it is. Pair 2's land: SPEED-GATE 1.09 (7.73 vs 7.09 s) STOP.
- **println of a string writes no newline** (D2's 904d518d26, stream 7's writer): `/home/user/w/fp/nl.vs`, six
  printlns, CP17 six lines, pair 2 ONE line of 42,000 B. The leaf and the newline were two iovecs of one `fd_write`;
  wasmtime 45's preview1 `fd_write` writes only the first non-empty iovec and answers its count (the OOM writer at
  program_runtime.vs ~89030 records the same). d2_stream_alloc passed because `with-out-str` writes a StringWriter, not
  this path. Fixed at the producer: the write finishes a short write from where it stopped (c763f64935; the defn
  encodes K1); it reaches an artifact at the next pair. The vanilla A/B's "DIFF" answers on pair 2 are this defect: the
  line-1 hash covers the whole run-together output; the station lines themselves equal cfast's.
- **Vanilla on pair 2** (/home/user/w/ab-van2.out, w4, interleaved, load 1.0–1.6): row 25–33 ms (CP17 24–31); generic
  3.2–3.5 s; byte loop 3.3–4.0 s. CP17 has no generic switch, so its "gen" runs took the row fold (22–40 ms).
- **matmul** (`vs run`, compile included; /home/user/w/ab-mm.out): n=200 CP17 28.2–37.8 s / 438 MB, pair 1 37.1–41.4 s /
  470–562 MB, answers equal (-18.9179166625); n=500 traps on pair 1 at w1 (2,039 MB, 207 s) and w4 (2,356 MB, 184 s).

**Gaps, with the reason named:** stream 3's gate 1.08–1.13 against ≤ 1.034 — the release of the overwritten box in an
int/double array (CP17 leaked it); matmul 500 still out of memory — its stores park in floor-chain blocks under a depth
open across `matmul`, not yet named. Stream 2's generic fold 3.2 s against the row fold's 25 ms — a boxed call per row in
the byte loop. Stream 7: `swap! a + 1` 129 B (the `+` read's block), a user defn read 641 B, the 1,155 B map entry —
not reached this round. Next build's change list: the newline fix, the swap!/reset-vals! identity CAS (f29c7aa841),
CP17's boot records (or the trip's producer fixed), a row reading RMASK / DEPTH / FLR.

### Nov 23, 12:05 PM–1:00 PM ET — streams 2/3/4/7: five producers re-derived from pair 1/2's own outputs; pair 3's change list

Every item below was watched failing at this pin (pair 1/2 over d5862b0a49, CP17 beside it) before its fix was written.
None is proven on a build yet: pair 3 carries them all.

- **println of a string wrote no newline** (c763f64935). `/home/user/w/fp/nl.vs`, six printlns: CP17 six lines, pair 2
  one line of 42,000 B. D2's rt-write-line wrote the leaf and the newline as two iovecs of one `fd_write`; wasmtime 45
  writes only the first non-empty iovec and answers its count (program_runtime.vs's OOM writer records the same). The
  write now finishes a short write from where it stopped. The vanilla A/B's "DIFF" answers on pair 2 were this.
- **Every sequence view's first pull trapped in `quot`** (398a8bea37). `(def s (sequence (comp (map g) (take 3)) [1 2
  3 4 5 6]))` → `RUN-TRIP form 3 quot`, g never called (CP17: [10 20 30], g on 1 2 3); fold_par_test (form 12) and
  tatwd_u3_view_test (form 151) walled the same way on pair 1 and pair 2. D3's prog-h-xv-resume divided the run record's
  raw length with `quot`; it now counts the stages in the loop that already walks them.
- **The cross-thread trip was the boot snapshot emptying the globals image** (49b0586a58). Discriminator: the mesh
  link's sidecar. Pair 1 (D4's 3314983067): `"image_globals": 0` with a snapshot; CP17 1,237 and pair 2 1,241, no
  snapshot; the TCB clears the data in both (16,966,048 over 16,949,664). lk_mesh_image keeps a global the driver sets
  unless another reached body sets it; vs_boot / vs_run / vs_restore set them all, so every image global left and no
  worker adopted main's. The image test now skips the snapshot's three functions as it skips the driver. F17's window
  stop (6ce9f63ef8) touches no runtime path.
- **matmul 500's memory was the top-level let's open mark** (3996d91fdf). Read from the pair's own compile of
  bench/plb2/matmul.vs (wasm2wat): every loop iteration of matmul opens and closes its own scope, the k and j
  iterations marking, so their releases are bounded per k iteration. What stays open across matmul is the top-level
  let: its region holds `(println (aget (aget c mid) mid))`, so it opened marking depth 1 before `(matmul a b n)` ran,
  and every overwritten box was kept at depth 1 until the let closed (3,429,694 values in full floor blocks at n=150;
  2,039 MB at n=500). A let whose binding inits may run user code and whose region has no loop the walk enters now opens
  plain, its reads taking the row (prog--aget--2 → acc_slot → tally_floor_mark), which marks at the read.
- **The byte loop never ran in the rung** (bdf5375edc, stream 2). lr2/parse-line__bloop1 shipped as the boxed
  fallback: one body of 9,677 instructions, no i64 op, 873 box-i32 and 475 num-add/2 calls (3,886 B / 80.9 µs a row).
  VS_UNI_FRAME=why: the rung frame (SCOPE-OPEN fn/6) then `UNI-GAP vs.wasm.encode: local l1145` — rt-scan16's v128
  needle local, declared only when w5-body-scan16? finds the call, whose walk reads ir-count of a node (0) and never
  does. VS_UNI_FRAME=bytes: the program link died rc 81 on 0xfd (`R 439 253 15 33`, i8x16.splat; lk_inext has no SIMD
  arm). The loop now scans for the row's end with the line arm's scalar loop. NAMED, NOT FIXED: w5-body-scan16?'s walk
  — fixed alone it turns a silent fallback into rc 81 until the program link decodes 0xfd and the hoist keys v128.

Re-derived and left: the speed gate's 5–10 % (1.08–1.13 on pairs 1 and 2) is the release of the boxed int words the
probe (toolchain/speed-probe.vs, sha256's schedule) overwrites; every F2 commit was already in pair 1 (0c103cc618,
9645ce9ec8, 805abc582f, 23b155ba3f ancestors of d5862b0a49), so pair 3 is not expected to move it. The producer is the
representation: int/double array elements are value words. Stream 7: a core fn read by name (`+`, `inc`) allocates
and frees one 128-B block a read (alloc trace: site 1 then site 3 at one offset; a var holding the same value: none);
identity holds (`(identical? held-read later-read)` true on CP17 and the pair). Located to lookup-value's bare-name
miss path (vr-cached → var_or_fnval → var_lookup → vr-find-str / vr_find_user / vr-get-tail → fnval's memo); none of
those reads allocates on inspection — not found here.

### Nov 23, 12:55 PM–1:55 PM ET — probe pair 3 (builder f5fbecfa, core 60aaf9e9, kernel e18ec631) over bdf5375edc: the fixes proven

Built in /home/user/w/bt3 (/home/user/w/build-p3.sh): pair 1's records and K1 kernel reused (no kernel source changed
since), the two ports re-encoded (program_runtime 400 s, `f_wline` alone changed; boot 40 s, 369 records), the corpus
harvested (core, analyzer, jit_wasm, macros: 1,214 s, 0 E rows, 55 records written; its rc 1 is records.py's new
provenance verdict — 538 records "minted by 9556c54e, which diverged from the tree's builder of record 3535c2e5" — the
pair-1 situation, not a refusal), linkstream 5 s, byform-link 611 s (CLEAN), byform-land 337 s. The harvest was restarted
once (12:53 PM ET) to carry macros.vs (rule 22's restart, not a rebuild). Checks, each against CP17 (/home/user/w/m3-*.log):

- nl.vs: 6 lines, lengths 5 100 5000 20000 16890 5 = CP17's (c763f64935 proven).
- sequence + take: `(10 5 3)`, g called on 1 2 3 only = CP17's (398a8bea37 proven); tatwd_u3_view_test PASS (walled on
  pairs 1 and 2).
- 4 workers: `(pmap inc (range 4))` (1 2 3 4), `(fold 50 + + (range 100))` 4950, `@(future (reduce + (range 10)))` 45
  (all tripped on pair 1), with D4's boot snapshot in the link (49b0586a58 proven). The sidecar now reads
  "image_globals": 9090 (CP17's vanilla 1,237): vs_boot, cut from the untrimmed `_start` before the trim and saving every
  mutable global, keeps every boot relocation live. scope_threads_test — the test the comment in lk_mesh_image names
  for an untrimmed image's wrong answers — PASS, and pmap_release_test PASS. Finding, not fixed: the snapshot should be
  cut from the trimmed `_start`, as transform.py splits the final module.
- Tests (two at a time, load 2.7–8.3): d2_stream_alloc, d2_line_source, tatwd_u2_kernel_rows, byte_row, bytewin, l07
  c10 / c1 / c4, retire_write_leak, lazy_atom, lazy_seq, future_pins, reduced_tag_tally, retire_class15_proof,
  mm_g1_registry_atoms PASS. fold_par WALLED on its 60 s compile bound at load 2.7 (reruns alone).
  kcas_displaced_old 11 passed, 1 failed (CP17 and pairs 1–2: 10 / 2): the identity CAS (f29c7aa841) made the
  identity-contract row pass; the swap! :equal memory row leaks 4,013 live blocks over 2,000 rounds (CP17 2,015) —
  class 3, the 2-element vectors x / y, ~1 a round on CP17 and ~2 on pair 3: the identity CAS's lost first attempt adds
  a second peeked-and-marked version per round, and both survive the round. Open, named: where the swap loop's
  keeps land (a scope that never tosses per round); the leak itself predates this branch (CP17's ~1 a round).
- The land's speed gate: 0.90 (8.83 s vs 9.77 s, PASS) at load ~2.2 beside the cohost boot profile — reruns alone.

### Nov 23, 1:48–1:55 PM ET — stream 2 on pair 3: the byte loop runs in the rung (bdf5375edc proven)

lr2.vs on pair 3 (/home/user/w/lr2-p3.log; 1 worker, 20,000 rows, load 5–6 — the cohost baseline build beside it):
VS_UNI_FRAME=why prints no gap for the byte loop (the two left are the ns forms, `NNS `); its frame now carries a rung
body — 21,658 i64 ops in 116,237 instructions, where pair 1's had none. The byte loop: **115 B / 1,676 ns a row**
(pair 1: 3,886 B / 80,860 ns), answers equal (407 stations); the line arm 318 B / 7,608 ns; the vector arm 192 B /
5,718 ns. Left a row: one scope open (SCOPE-OPEN fn/6 first-impure=call:vs.ThreadUnsafePscr/probe, 31 sites) and ~2
class-3 boxes — `probe`'s boxed call. Next unit: `probe` as a raw-typed leg import the frame appends when its body calls
it (the r.pb / r.qe block pattern, runtime_abi.vs), lowered as a pure rung op — no box, no scope.

### Nov 23, 1:31–3:45 PM ET — stream 4 item 1: CORRECTION — the boot's slowdown is not 6c5e379e31; probe pair 4; matmul re-derived

**CORRECTION (direction: misattributed producer).** The handoff attributed "core.clj boot 279 s vs 47 s, eval-str 31 s
vs 4.6 s" to the defmacro-Var change (6c5e379e31). Re-derived with two boot programs built on one tree (c98e77a65), one
builder (CP17 9556c54e), one cohost (7b35acd), one script (`specs/fold-fix/cohost-parfuse/boot/record-emit11.repl`:
record-emit10 with cohost's boot profiler on):

| boot program                                                  | core.clj boot | eval phase | codemod | eval-str | emit     |
| ------------------------------------------------------------- | ------------- | ---------- | ------- | -------- | -------- |
| the tree (src/vs/repl at c98e77a65), load 2–3 (a link beside) | 350 s         | 251 s      | 84 s    | 37.6 s   | > 33 min |
| REPL before 6c5e379e31 (src/vs/repl at 4fcb6d4795), alone     | 282 s         | 199 s      | 71 s    | 33.3 s   | ~ 45 min |

Both: 0 errors, 833 events, emit failures 0, the same 230,284-B program. The three REPL commits cost at most the load
difference; the regression lies between boot19 (the F17 measurement: record + emit 248 s, built on the CP11/CP12-era
builder before THE LIBRARY STREAM) and 4fcb6d4795 — its builder or its compile route (the library stream, 31f3d05ddb).
The discriminating build (the same tree, VS_LIB_STREAM=0) is running. Side finding: the whole-program compile cache's
key carries no VS_LIB_STREAM (a VS_LIB_STREAM=0 build was served boot-cur's module in 38 s), so the A/B needs
VS_COMPILE_CACHE=0. What runs slow is REPL-evaluated code generally — the stock forms' eval, the vanilla program inside
eval-str (2,000 rows: fold 2.6 s), and emit-cp.repl (minutes for what was seconds) — not one REPL arm. 21a7b4fdd8's
library-stream mint fix is proven by these builds: "libraries kept for the next compile" (it was never kept before).

**Probe pair 4 (builder 1033535f, core 779dd846; /home/user/w/build-p4.sh)** = pair 3 + 5089b01c91 (THE LAZY MARK in every
emitter: 3996d91fdf had reached only the byte emitter's lets, so pair 3's mm3 census was unchanged and its form4 still
opened marking). Its land gate read 1.17 at load 2.5–5; pair 3's 0.90 under like load — the gate probe's two functions
(hex, msg-byte) compile byte-identically on both pairs (10,919 and 582 instructions, the same opens and calls), so both
readings are load; the gate reruns alone. matmul on pair 4 (memory, load-independent):

- mm3.vs (n=150, census after matmul): 120,988 live class-3 (pair 3: 3,429,690), 349 floor blocks (1,366): the lazy
  mark took (form2 / form4 open plain, their reads through the row).
- bench/plb2/matmul.vs n=300: peak 1,496 MB (pair 3: 1,497); n=500 still traps (2,040 MB, 126 s). Its first binding,
  `(if (seq *command-line-args*) (js/parseInt (first *command-line-args*)) …)`, reads an acc-backed list (pargv's
  plist_acc) through acc_slot, which marks the let's depth at that read — before matmul runs. mmlit.vs (n a literal):
  872 MB.
- A second producer, open: mm3's shape at n=300 keeps 14,632,345 live class-3 values after matmul (~54 % of its 27M
  stores; c5 48,355, floor blocks 565) where n=150 keeps none, the epoch advancing and min-safe = current (no reader
  pinned) — mm5.vs (a census inside matmul) shows it growing ~48,000 a row of i. Not found here.

### Nov 23, ~3:50 PM ET — the second matmul producer located to a count: ~145 k-iterations a row of i

mm3.vs's shape on probe pair 4 at four sizes (census after matmul, class 3 / class 5 live): n=150 120,988 / 601; n=200
2,278,974 / 11,136; n=256 7,643,352 / 29,443; n=300 14,632,345 / 48,355. The kept values fit n² · (n − 145) (2.0M, 6.9M,
13.5M) and the class-5 blocks ~one per n of them: in every row of i, the first ~145 k-iterations release their j-loop's
stores and every k-iteration after keeps all n of its releases and one 128-B block, past matmul's return, with the
epoch advancing and no reader pinned. Something counted per i-row with room for ~145 k-iterations (a keep chain, a
scope's records) overflows and then holds instead of releasing. Not fixed here; the next unit's first measurement is that
count's owner (a census of keep blocks and floor blocks per k-iteration at n=146 vs 150 vs 160).

### Nov 23, 4:30–6:15 PM ET — stream 2: why vanilla's generic fold never reaches the byte loop (probe pair 4, measured)

Probe pair 4 (builder 1033535f, /home/user/w/bt3), `vanilla_main.vs` and `probes/s2/vanilla_nodoc.vs` (its
parse-tenths docstring deleted) under `VS_ROW=0 VS_F6_LINES=1 VS_BYTEROW=trace`, v500k, chunk 20,000:

- **Under the mesh, 4 workers** (load 0.9): answer 3b3841e5f97b = cfast's, fold-ms 1,985 and 1,897, **no BYTEROW
  line** — no chunk reached the byte loop.
- **The loop itself works:** `fold-chunk` called directly on one LineRange chunk (`prog-h-fold-line-chunks text 20000`:
  25 chunks, text a flat leaf) ran 35 ms — 1.75 us a row, one BYTEROW line answering -1 (every row in the table) —
  against 108 ms on a 20,000-line vector.
- **Three producers stand between the site and the loop:**
  - parse-tenths' docstring refused parse-line's splice as a closure name of its body (`-agg-splice-spine-ok?`);
    admitted in 286b2eeac1, UNPROVEN until the next pair.
  - The windowed compile dropped every `VS_ROW_TRACE` / `VS_F5_TRACE` line (only RUNG-OFF / SCOPE-OPEN / UNI-GAP were
    forwarded); fixed in 8a81a6ac67 (bash, proven by this entry's trace). The trace then reads: `text def text:
    deferred` · `lines def lines: the file-range of text` · `site: VS_F6=0 or VS_ROW=0, the site stays as written` ·
    `force vanilla-1brc/lines before a form that may read it`.
  - **That force refuses arm A'.** It is `(alter-var-root (var lines) (fn [x__row] …))` in stats' own root form
    (analyzer.vs rd-rewrite / rd-force-form). The census (agg-census-root!) reads alter-var-root as a meaning shift
    after lines' def, so `f6-direct-lines-of` refuses lines as a line source and A' is not emitted: the module holds no
    `__f6cap` var (a runtime `resolve` of text / lines / fold-chunk `__f6cap`: none, while add-row / parse-line /
    parse-tenths `__aggcap` exist). The site runs over partition-all windows — the 1.9 s. Exempting the force from the
    census is not enough: A''s caps are prepended to the walked root form, before the force, so `lines__f6cap` would
    hold the file-range and the forced var the materialised vector, and A''s identity check would send every run to the
    written form.
- **Next unit (named, not built): the defer hook and arm A' agree on lines.** Either the hook leaves lines unforced
  where the site takes A' (A' reads text, never lines), or the census and the cap placement read rd's force as no
  shift and capture after it. Measured inputs for what A' would then cost: the cutter 22 ms (its byte loop), a chunk 35
  ms in the loop; 25 chunks over 4 workers is ~220 ms plus the cut, still ~10x the row fold's 22 ms. The rest is the
  row: 1.75 us against the row fold's ~0.18 us (500,000 rows in 22 ms at 4 workers) — the raw probe leg unit (no box,
  no scope a row).
- Not explained, recorded: one wasmtime instance (no mesh) folds in 4,477 ms; the same program with a probe root form
  before stats (calling the cutter) folds in 15,358–15,447 ms, with no BYTEROW line either.

### Nov 23, 5:00–5:25 PM ET — stream 4 item 1: the builder is not the boot's slowdown (CP11 vs CP17, measured alone)

The REPL's evaluator and cohost's codemod are compiled code built from a handful of runtime operations, so a builder
that made the boot 10x slower would make some of them slower. `specs/fold-fix/probes/s4/repl_ops.vs` times them (200,000
passes each, ns a pass), compiled by CP11 (33b6de76, boot18's builder; worktree at f1276a986c) and CP17 (9556c54e), run
alone and alternating, two rounds each, load 0.8–2.1:

| op (ns a pass)          | CP11 r1 / r2  | CP17 r1 / r2  |
| ----------------------- | ------------- | ------------- |
| env chain lookup, 10    | 5,607 / 6,064 | 2,877 / 2,777 |
| env extend, 2           | 10,569/11,676 | 10,592/10,242 |
| atom swap!              | 9,461 / 9,637 | 8,918 / 8,841 |
| map assoc (10 keys)     | 16,472/15,594 | 15,663/15,786 |
| map get (10 keys)       | 7,622 / 7,818 | 7,378 / 7,788 |
| 2-vector                | 5,035 / 5,181 | 4,710 / 4,666 |
| try around a call       | 3,800 / 4,022 | 3,348 / 3,428 |
| apply over [a b]        | 8,788 / 9,507 | 8,516 / 8,237 |
| binding 2 vars + read   | 46,241/45,755 | 43,186/47,553 |
| with-meta (a list)      | 44,447/42,859 | 42,648/46,076 |
| into {} of 2 pairs      | 29,482/28,559 | 28,897/29,818 |
| a defn form's walk (x1) | ~1.0 ms       | ~1.0–1.3 ms   |

Every op equal or faster on CP17. The same inside a future (a unit, `repl_ops_unit.vs`): unchanged (map get 6,770,
assoc 15,004), so the run's scope is not the cost either. And beside a large live heap (`repl_ops_big.vs`: a million
small maps held and read first — built in 44,450 / 44,419 ms on CP11, 43,388 / 43,477 on CP17): every op unchanged on
both. The builder is cleared. The REPL engine changed by 20 lines between boot19's tree (0914734840) and
4fcb6d4795 (`src/vs/repl/session.vs`). What remains is to re-derive the baseline itself: the boot program in boot19's
configuration (CP11 builder, the tree at 0914734840, cohost 7b35acd) is building (5:25 PM ET), to run
record-emit11 alone.

Recorded beside it, not this item's: every one of these ops costs microseconds on both builders (a map get ~7 us, a
2-vector ~5 us, a bare loop pass with a string compare ~0.8 us, a small map built in a `for` ~44 us) — the general
cost of code the rung does not type.

The guest profiler (`wasmtime run --profile=guest`) wrote no profile on this box for any of these modules, a normally
exiting one included; `perf` is not installed.

### Nov 23, 5:25–7:00 PM ET — stream 4 item 1: FOUND — CP13's runtime undefer swept every var on every eval (4dbb32bdfa)

- **The baseline re-derived** (the phantom rule's first step): the boot program rebuilt in boot19's configuration — CP11
  builder 33b6de76, the tree at 0914734840, cohost 7b35acd — 2,304 s (`/home/user/w/s4b/build-b19.log`), then
  record-emit11 run alone (load 1.7): **core.clj boot 47,019 ms**, eval-str 4,125 ms, emit failures 0, the whole run 211 s;
  the emitted program byte-identical to the current tree's (sha 83bc522d35777dc1). The current tree's: boot 282,432 ms,
  eval-str 33,306 ms, the run 3,119 s. Phases fast -> slow: codemod 4.2 -> 70.8 s, eval 30.2 -> 198.9 s, reading 3.5 ->
  3.3 s, scan-macros 5.3 -> 5.1 s.
- **One script, both programs** (`specs/fold-fix/cohost-parfuse/boot/ops.repl`, alternating, two rounds, load
  0.6–0.8), us a call: `(eval '(zz 3))` **3,118 / 3,287 fast against 95,260 / 95,867 slow**; eval of a defn 23,877 /
  22,979 against 115,474 / 123,692; read-string, macroexpand, symbol, keyword, with-meta, binding, assoc, str and an
  interpreted loop equal within noise.
- **The producer:** core.vs `prog-h-repl` — the hook every `eval`, `load-string`, `load-file`, `macroexpand` and
  `macroexpand-1` goes through — called `prog-h-undefer-all!` (CP13, 3d36db0157): `ns-interns` of every namespace and
  every root tested, on every call. In the boot program that is 93 namespaces and 3,249 vars; `ns-interns` of every
  namespace alone costs 34 ms there (both programs, measured), the roots' tests the rest of the ~92 ms. The cohost boot
  evaluates every stock form (and its codemod macroexpands), so every form paid it.
- **Fix (4dbb32bdfa):** the deferred roots live only in compiled program vars, which the REPL reads in one place,
  `vs.repl.eval/program-value` (and the mirrored-def fallback); both now read through `prog-h-var-get-forced` — CP13's
  own per-var rule, one type test a read — and `prog-h-repl` sweeps nothing (`prog-h-undefer-all!` deleted).
  UNPROVEN: the core half takes effect on the next probe pair; its checks are runtime_undefer_test, the eval path's
  `undefer_probe.vs`, and the boot timed alone.
- **Ruled out on the way, measured alone** (`specs/fold-fix/probes/s4/`): the builder — every REPL / codemod runtime op
  (env chains, atoms, maps, vectors, try, apply, binding, with-meta, into, mapv, a form walk, symbol / keyword making,
  read-string, gensym) equal or faster on CP17 than CP11, on a small heap, inside a future, beside a million live maps;
  the two programs' code (cohost 1.03x, core 1.01x, the analyzer 1.00x the bytes). Not this item's: these ops cost
  microseconds on both builders (a map get ~7 us, a small map ~44 us), and keyword making grows with the table (50 ->
  66 us over 100,000 new keywords) on both.

### Nov 23, 6:45–8:00 PM ET — probe pair 5 (builder 197d2048, core e134e586, kernel e18ec631): stream 4 item 1 PROVEN

Change list (frozen, `/home/user/w/build-p5.sh`): core.vs — prog-h-repl sweeps no var, the REPL reads a program var
through prog-h-var-get-forced (4dbb32bdfa); macros.vs — the splice admits a docstring (286b2eeac1). Everything else pair
4's. harvest 376 s (0 E rows; rc 1 the provenance verdict, 548 records minted by 9556c54e), linkstream 5 s, byform-link
599 s (CLEAN), byform-land 216 s: SPEED-GATE 1.06 STOP (7.20 vs 6.79 s, load ~1.1) — stream 3's named residue (boxed
int array elements' release), not this pair's two changes.

- **The undefer contract** (alone, load 0.8–1.7): runtime_undefer_test `VS-TEST: files=1 pass=1 fail=0`; the eval path's
  `undefer_probe.vs` compiled `--repl` (249 s), v500k: eval / resolve / ns-interns of lines -> PersistentVector 500000,
  var-get of text -> String 6853754 (v500k's bytes) — JVM Clojure's answers on every path.
- **The boot** — the boot program rebuilt on pair 5 from the branch tip (1,741 s), record-emit11 run alone (load 1.9):

| boot program                   | core.clj boot | codemod | eval    | eval-str  | whole run |
| ------------------------------ | ------------- | ------- | ------- | --------- | --------- |
| boot19's configuration (CP11)  | 47,019 ms     | 4.2 s   | 30.2 s  | 4,125 ms  | 211 s     |
| the tree before the fix (CP17) | 282,432 ms    | 70.8 s  | 198.9 s | 33,306 ms | 3,119 s   |
| **pair 5 (the fix)**           | **45,946 ms** | 3.5 s   | 31.4 s  | 3,991 ms  | **188 s** |

The same boot (421 ok, 61 replaced, 191 host, 137 skipped, 0 errors), 833 events, emit failures 0.

- **The emitted program changed in 16 lines and still answers right.** Pair 5's emit (sha 67268e1f) writes
  core.clj's definline bodies (`booleans` and its kin) as the reader's `(clojure.core/syntax-quote …)` form where the
  sweep-era emit wrote its expansion `(clojure.core/seq (clojure.core/concat …))` — the swept var reads had realised the
  REPL's lazily expanded macro forms as a side effect. Compiled and run on the mesh by pair 5 (the cohost prelude served,
  VS_HOST_ROOTS = cohost 7b35acd), 4 workers, v500k chunk 20,000: compile + first run 1,216 s, **fold-ms 28 and 33,
  answer 3b3841e5f97b = cfast's** both runs (load 0.5–1.1).
- Open in stream 4: item 5's served compile (1,216 s here, compile + first run, against the target ~83 s + 205 s);
  up1_ns_reflection reruns alone (it walled at its 60 s compile bound at load 5 beside a build).

### Nov 23, 8:00–9:00 PM ET — stream 2 on probe pairs 5–7: the docstring proven; vanilla's chunks reach the byte loop, and the site is 7x slower for it

- **The docstring splice (286b2eeac1) PROVEN on pair 5:** vanilla_main.vs as written (parse-tenths keeps its docstring)
  under `VS_ROW=0 VS_F6_LINES=1 VS_BYTEROW=1` compiles `vanilla-1brc/parse-line__bloop1` (2 name rows); on pair 4, none.
- **The defer hook and arm A' agree on lines (9496cd4c61 + f4a1d945b7), PROVEN on pair 7** (builder a943066f, core
  937d4eb5, kernel e18ec631; land gate 1.07 STOP — stream 3's residue). The trace reads `site: arm A' cuts the chunks from
  the text's leaf; lines stays deferred`; the module holds the three `__f6cap` vars (pair 4: none). LOST TIME, rule 22:
  pair 6 (builder 27aa1397, ~16 min) carried 9496cd4c61 alone and its compile of vanilla trapped (`memory fault at wasm
  address 0xffffffff`, nsc-defs-has? under f6-direct-line-fn? under rd-aprime-site?): the walk's predicates read the
  walk's namespace from f6-walk-ns, which only f6-direct-top sets — the defect was mine; f4a1d945b7 sets it for the
  hook's call.
- **Measured on pair 7 under the mesh, 4 workers, v500k chunk 20,000, alone (load 1.0–1.1), every answer 3b3841e5f97b =
  cfast's:**

| run                                               | fold-ms                  | BYTEROW lines |
| ------------------------------------------------- | ------------------------ | ------------- |
| generic, `VS_BYTEROW=trace`                       | 13,254                   | 25 (of 25)    |
| generic, `VS_ROW=0 VS_F6_LINES=1 VS_BYTEROW=1` x3 | 13,050 / 13,937 / 13,080 | —             |
| the row fold (default) x2                         | 25 / 22                  | —             |

Every chunk now reaches the byte loop, and the site is slower for it: 13.0–13.9 s against the 1.9–2.0 s the same
program folded in over partition-all windows on pair 4. The loop is not the cost — one 20,000-row LineRange chunk
folds in 35 ms called directly; 25 chunks over 4 workers is ~0.25 s — so ~0.5 s a chunk goes to the chunk itself on
its way to a worker. That is the measured reason arm A' was switched off (analyzer.vs, VS_F6_LINES' note: every
LineRange chunk stores the 6.85 MB text in a struct slot, which hashes the whole text, 41 ms a chunk; the arm "comes
back on when its chunks are number triples walked by a twin of the chunk fn that takes the leaf as an operand"). The
slice cache is not it (prog-h-fold-cache is nil unless fold-cache-arm!). The arm stays OFF by default (VS_F6_LINES
unset), so nothing changes for a program that does not ask.

- **Next unit, named:** split the ~0.5 s a chunk between the chunk's construction (line-range over the leaf) and its
  hand-off to a worker, then the shape the note names — chunks as [lo hi lim] numbers, the leaf an operand of the chunk
  fn's twin. After that the row itself (1.75 us against the row fold's ~0.18 us a row: the raw probe leg).

### Nov 23, 8:55–9:05 PM ET — stream 4 item 4: up1_ns_reflection no longer walls on its compile; it trips at run

- **The compile bound was the library stream never kept.** Under `vs test` the composed program (the REPL engine in
  front of the test, a `^:vs/repl` ns) walls its 60 s compile bound before the step that keeps the library stream, so
  no run ever served it (two walls today, load 0.7 and 5). A plain `vs compile` of the test file (no bound) minted it
  once: 217 s, `libraries kept for the next compile: …/lib-stream/56d871728865cfc1e6579a03`. `vs test` then compiled
  served: 52 s in all.
- **Then it trips at run:** `WALLED(run: form 1052 vs.core/eve-vector-raw)`; the program run directly (the minted
  module) reads `RUN-TRIP form 1031 vs.core/eve-vector-raw`. That trip is a known class, written down in core.vs
  (FRFOLD, 2026-11-15): a closure environment of 7 slots or more goes through vs-vector -> eve-vector-raw, which is
  unbound in a compiled program. A form of the composed REPL program makes such a closure. Not fixed here; the next
  step is the form (1031's source) and then the producer — bind the row in programs, or keep a wide environment off
  vs-vector — not a workaround at the one site. Tree: the branch at 5826fd6020 (REPL source with 21a7b4fdd8), CP17's
  pair, cohost not involved.
