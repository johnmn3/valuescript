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

## 2026-11-23 12:17 PM ET — stream 8 (lane D4) handed over: Clojure-semantics reds

Everything is on the branch through `88ad4dce5a` (lane-d4 worktree clean: nothing uncommitted, build outputs removed). No
fix below is proven on a pair yet. Each one is a source edit; the corpus edits need their records re-minted and the
kernel-port edits their kernel records, then ONE probe pair carrying all of them.

### The fixes written

| fix (merge)                                                                                                                                                                                                            | file(s)                                                     | proves it: test → expected                                                                             |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `runtime_is_slab_form` compared signed and wrapped at a 2 GiB memory (every REPL-mode program under the mesh); compile-forms needs `^:vs/repl`; gc-arrays' guard (`e47840dfc2`)                                        | `kernel/wasm/runtime.vs`, bench/jolt                        | ships in CP18; jolt `compile-forms` end to end → exit 0 with a `mean:` line; `gc-arrays` → non-zero ms |
| qualified/aliased `clojure.test` heads (`clojure.test/is`, `t/is`, `cljs.test/…`) get the built-in expansion (`146d93fb2a`)                                                                                            | `analyzer.vs` (clj-test-head?)                              | `vs test qualified_macro_heads` → all pass (session-checked)                                           |
| non-ASCII unresolved names give Clojure's "Unable to resolve symbol" (`f4b1475917`)                                                                                                                                    | `analyzer.vs`, `analyzer_scope.vs`                          | `vs test analyzer_nonascii_name` → all pass                                                            |
| `with-redefs` reaches callers of the names it binds; other calls stay direct (`f4b1475917`)                                                                                                                            | `program_runtime.vs` (dfs_redefs), analyzer                 | `vs test with_redefs_reaches_callers` → 9/9 (= JVM 9/9)                                                |
| self-test `core link` row accepts the core+lib link (`f4b1475917`)                                                                                                                                                     | `scripts/vs-wasm-leg`                                       | `scripts/vs-wasm-leg --self-test` → no `core link` row                                                 |
| door_tuple's 4 reds: lngp/lngv read longs exactly past 2^53, lit-typed-fields' Ratio and layout-id comparison, the test's misplaced paren (`4e725276fc`)                                                               | `program_runtime.vs`, `analyzer.vs`, test                   | `vs test door_tuple` → 42/42                                                                           |
| macro breadcrumb: the session emptied the IR position table while a deferred fn was still pending (measured: root module 3 marks, the deferred `user/inc2` 0); session compiles attach their source map (`5d5a919d20`) | `boot.vs` (ses_npend, ses_unit, ses_emitall), `vs-wasm-leg` | `scripts/vs-wasm-leg --self-test` → no `user macro breadcrumb` row                                     |
| the boot snapshot (docs/mesh-in-the-link.md item 9): `vs_boot`/`vs_run`/`vs_restore` in the link; TCB placed after the data trim by transform.py's formulas; base/bump inits patched in the output (`5d5a919d20`)      | `boot.vs` (lk_mesh_snap, lk_mesh_final, lk_mesh_patch)      | `scripts/check-mesh-link` → sidecar rows 6/6; `dsl-port-gate boot` already EMITTED 478/478 defns       |
| fleet lint on this branch's files: cljfmt 63 files (whitespace only), kondo 10 errors + 9 warnings → 0/0 (`88ad4dce5a`)                                                                                                | bench/jolt, bench/runs-2026-11-23, membench binary_trees    | `bb lint-kondo` 0/0, `bb fmt-check` clean, `bb lint-docs` red only on vendor/eve-text/README.md        |

Expected residual on the sidecar check: transform.py's `n_snap` also counts the prims globals it appends itself
(vs_tid, vs_adopted, vs_cur_task, vs_has_task, …), so the `snap` count can differ by those while `tcb_base`,
`tcb_size` and the area match. The link's data end is the max over its trimmed runs; merged foreign modules' segments
are not in it.

### Open

- `pscr_agg_test`'s `with-redefs-runs-the-original-form` (test/vs/pscr_agg_test.vs:86): not re-derived by this lane.
- `pkt_a2_numbers` 240/4 (as docs/handoff/streams-2026-11-23.md:128 states it): not re-derived by this lane.
- jolt `compile-forms` end to end, after CP18 (needs CP18's unsigned-compare fix).
- `bb lint-splint`: not run (Maven Central HTTP 429 on clojure-1.12.5.pom, twice). `bb carve-report`: not run
  (`carve` is not installed on this box).

### The probe pair (procedure.md §1 step 7 and §3's rows, no land)

Rebase onto CP18 first. Every step runs under `flock /home/user/w/heavy.lock`, one at a time, each with a log. `R` is
the dev-image root holding `vs -> ../..`.

1. Corpus records: in THE SESSION on CP18's dev image,
   `python3 vs/toolchain/session-start.py harvest $R/vs/src/vs/analyzer.vs=src/vs/analyzer.vs $R/vs/src/vs/analyzer_scope.vs=src/vs/analyzer_scope.vs`.
2. Kernel records, for each of `boot` and `program_runtime`:
   - `vs/bin/vs compile vs/toolchain/kernel-encode.vs -o $W/ke.wasm` (once);
   - `KERNEL_KEYSTREAM=1 bash vs/toolchain/kernel-census vs/src/vs/kernel/wasm/<port>.vs k1 $W/ke.wasm $W/<port>`;
   - `python3 vs/toolchain/kernel-records vs/src/vs/kernel/wasm/<port>.vs <its ns> $W/<port> $W/<port>/encode.out <minter sha16> vs/records`.
3. `python3 vs/toolchain/records.py check`: stale 0.
4. `python3 vs/toolchain/records.py linkstream vs/records $D/stream` (from `$R`).
5. `KERNEL_KEYSTREAM=1 vs/toolchain/byform-link $D/link $D/stream` (from `$R`).

Over `$D/link`'s pair, run: `scripts/vs-wasm-leg --self-test` (breadcrumb row), `scripts/check-mesh-link` (sidecars
6/6), and `vs test door_tuple with_redefs_reaches_callers analyzer_nonascii_name qualified_macro_heads` (42/42, 9/9,
pass, pass). Then jolt `compile-forms` end to end.

Provenance: steps 2–5 are assembled from the tools' own headers (`kernel-census`, `kernel-records`, `records.py`,
`byform-link`) and procedure.md §3. This lane has not executed them on this tree.

**Coordinator correction to the stream 8 handover above (2026-11-23):** its "Splint (HTTP 429) and Carve (not
installed)" open item is resolved — both installed on this box, and `bb lint` passes end to end on the branch at
`150a8e19e6` (kondo 0/0, Splint 0 over 140 files, Carve, cljfmt, dprint).

## 2026-11-23 12:55 PM ET — stream 5 (plan item G, the build as a library) handed over

State on claude/pensive-einstein-3n121g at or after this entry, the worktree's last commits:

- **Determinism, proven:** a split eve mint equals the serial mint byte for byte. eve files 1-60 and 1-75, serial
  against a 4-group split, bases without their records: **0 files differ, 0 cross-copy disagreements, 0 E rows** (before:
  523 files, 459 cross-copies). Walls: 556 / 294 s (60), 1,410 / 613 s (75). The 75 hold eve.core/caching-hash's gensym
  `h__f1272908738_0__auto__`, byte-identical: the per-form gensym numbering holds. Commits f03f88fbb1 (compiler gensyms),
  635fffd0c1 (boot.vs one-flavor framing), 9b7559a59d (records.py --forms homing), merged at 95802b37ed. Receipts:
  `/home/user/w/gS/proof5/p60.verify7`, `p75.verify7` (logs only; the trees were cleaned).
- **Lever 2, the sliced emit, OPEN:** 185638e464 (core.vs declares prog-h-hof-xfdone — the tip did not compile from
  source: harvest `E … Unable to resolve symbol: prog-h-hof-xfdone`), abcee0a11d (boot.vs slices by six_hash of the
  entry's name and frames the roots its own framing added; eve-mint-par keeps a record's fullest copy; byform-link's two
  checks side by side; records.py `RECORDS_FORMS_POS=1`). Its probe, built at the tip (harvest of the seven compiler
  files whose records were stale there, boot re-encoded K1 479 defns parity clean, one :redef link 622 s): VALID
  4f383a04, `/home/user/w/gT/L/link/byform.wasm`, tree `/home/user/w/gT/t`. The proof on it (serial / sliced / split,
  eve 1-75, pos ON) was QUEUED behind a timed measurement at handover: `/home/user/w/gT/proof.log`, outputs
  `/home/user/w/gT/proof/`. The index-sliced first version measured 370 files apart (60 files).
- **Position files, OPEN:** D4's ses_npend (5d5a919d20) is in the probe; the proof above writes pos (RECORDS_FORMS_POS=1).
  If `sliced.verify` and `split.verify` read 0 with pos, drop the --forms pos suppression in records.py write_unit.
- **Full eve wall, NOT measured:** the exclusive slot was held by landings. COMPUTED: ~0.58 of serial at 4 slices.

Next, in order:

1. The proof (one heavy slot): `/home/user/w/heavy-run bash /home/user/w/gT/tools/proofT.sh > /home/user/w/gT/proof.log
   2>&1` (if the queued one died) — bar: `sliced vs serial` and `split vs serial` VERIFY 0 differ. A miss: write again
   without re-running sessions, `eve-mint-par <list> <out> <work> --root /home/user/w/gT/t --slices 4 --write-only …`.
2. Full eve wall: `/home/user/w/timed-run` over `proofT.sh`'s runner with `full` = `/home/user/w/gT/t/toolchain/eve-closure.txt`,
   serial (`--groups 1`) then `--slices 4`; the serial eve mint was 5,081 s on CP16's image.
3. Position files: as above.
4. build-as-library.md change list steps 5-8: byform-land's concurrent checks (the speed gate stays alone), `vs build`
   over records.py check's stale set, named tests `--jobs 4`, and step 8 — the build in `.vs`
   (records.py / session-start.py / pmint2.py / mint-records into `src/vs/toolchain/`, each deleted at byte-identical
   records).
   The landing owes: boot's K1 records re-encoded on the tree (the probe's live in `/home/user/w/gT/t/records`), the
   seven compiler files' records harvested, the eve family re-minted (records.py's --forms homing changes its records).

Probe and proof scripts: `/home/user/w/gT/tools/` (probeT.sh, proofT.sh, meter.py, clean.py).

## 2026-11-23 1:30 PM ET — stream 6 (D1, sister runtimes) handed over

Lane D1 (worktree `vs/.claude/worktrees/lane-d1`) stops here; everything is on its branch at the commit carrying this
entry, merged with `claude/pensive-einstein-3n121g` at `00c077868a`. The atom.broker TeaVM work lives in a local clone
with no remote (`/home/user/w/d1-wip25/repo`, branch `d1/sister-unit2` at `eb5b792`, base `b4ff5be` on
`lane-m/teavm-u-repl-j6-wip25`); its commits are banked as `specs/sister/atom-broker-patches/0001`–`0005`.

**State.**

- **The TeaVM sister inside the VS module — GREEN.** `test-hosts/sister/inmodule_test.py`:
  `HOST-TEST: sister-inmodule checks=5 pass=5 fail=0` — one process (`hosts/teavm-sister/vs_host.py`), the sister
  booted by the first pump of VS's await and serving on the second, `VS-CALL "101010"` = JVM Clojure 1.12.0's
  `(Long/toBinaryString 42)` (`6730b3df5e`). The process binding too: `test-hosts/sister/slice_test.py` 4/4
  (`9461ea7f82`). The Python embedder is `hosts/teavm-sister/` (gcwasm.py adapter, late.py, region.py, sister.py).
- **vs.eve-disk join! — GREEN** (`2029ef1b59`): `test-hosts/eve-mmap/registry_test.py` 9/9.
- **eve.host defcore on the macro route — GREEN** (`test/vs/eve_host_macro_route_test.vs` 9/9, `d314859f32`).
- **wip25 gate on `91795e1`** (patches 0001–0003, full run 09:07–09:14 ET): MINI 168, FNSIZES x3, EVEFILL 13/13,
  OPEN 40/40, EXC 28/28, DIVCHECK x2, COHOST-PAST-NS-EVAL YES, PREFLIGHT-COHOST 1699/1699, PREFLIGHT-REPL 1372/1372;
  red COHOST-EVAL 3/4, BATTERY 166/221. With 0004 (the clone's state, `eb5b792`): the cohost mini's battery 221/221,
  COHOST-EVAL 4/4, and PREFLIGHT-COHOST back to its pin25 red 1692/1699 (measured 10:02 and 10:44 ET; the full gate
  was not re-run at `eb5b792`).
- **basilisp on CPython-WASI — runs** (`f40053f50c`): CPython 3.13.18 (python.org source, its own
  `Tools/wasm/wasi.py build`, wasi-sdk 24 as its CI pins) + basilisp 0.5.1 and deps from PyPI (sha256-verified):
  `LPY 42 <class 'int'>`. Every URL + sha256: `specs/sister/lpy/SOURCES`.

**Open, in order.**

1. **EveBackedVector in-image on the TeaVM seat.** Both ways of resolving the preflight's last refusal (patch 0001's
   Comparator.reversed bridge key; patch 0005's late-compiler rule, which adds no key) let cohost.memory-eve's
   EveBackedVector COMPILE in-image, and then the cohost seat's boot breaks: battery 166/221,
   `COHOST-BOOT-ERR destructure "Unable to resolve symbol: quote"`, 139 boot errors. Keys that leave it refused
   (List/SequencedCollection only) stay 221/221. The JVM seat is 221/221 with it. Find what the in-image EveBackedVector
   does differently (its reversed() bridges dispatch through Comparator; start there), fix it, then apply 0005: that
   gives PREFLIGHT-COHOST 1699/1699 with battery 221/221.
2. Re-run the full wip25 gate end to end on the result; rebuild the sister image from it (the kept image below was
   built WITH 0001) and re-run both sister tests on it.
3. **basilisp mailbox leg:** eve's `:lpy` adapters need what WASI CPython lacks — region (ctypes, mmap), process
   (mmap, threading), thread (ctypes, threading), journal-file (fcntl), crypto (ctypes libcrypto). A WASI adapter set
   (region over os.pread/os.pwrite — sound under the one-thread binding's alternation), then the same
   cohost.bodies call shape as the TeaVM sister, checked against JVM/basilisp.

**Kept on the box.** The sister image `/home/user/w/d1-wip25/build-narrow/out-sister/classes.wasm` (+
`classes.wasm.py.cwasm`, the embedder's serialized compile); `/home/user/w/d1-call1.wasm`, `/home/user/w/d1-call2.wasm`
(the slice programs, compiled at CP17's landing records); the clone with its built fork jars; CPython-WASI at
`/home/user/w/d1-lpy` (`run.sh`, `lpy.sh`, `site/`, `pypi/` + MANIFEST).

**Next commands.**

```
# the TeaVM tree from the patches (no remote: a fresh clone of the base, then the patches)
git -C <atom.broker> fetch origin lane-m/teavm-u-repl-j6-wip25          # b4ff5be
git clone --branch lane-m/teavm-u-repl-j6-wip25 --depth 1 file://<atom.broker> $W/repo   # or reuse /home/user/w/d1-wip25/repo
git -C $W/repo am <vs>/specs/sister/atom-broker-patches/000{1,2,3,4}-*.patch            # 0005 only with open item 1 fixed
# the gate (JDK 21, node 24 on PATH; prep builds the fork jars when absent)
/home/user/w/heavy-run env WORK=$W PIN=$(git -C $W/repo rev-parse --short HEAD) BRANCH=x bash $W/repo/multi-bodied/teavm/late/jobs/wip25.sh
# the sister image (seed build.sh's lib set first: its own fetch omits jzlib)
mkdir -p $W/build-narrow/w-sister/lib && cp $W/libsrc/*.jar $W/build-narrow/w-sister/lib/ && touch $W/build-narrow/w-sister/lib/.done
/home/user/w/heavy-run env OUTLINE=1 bash $W/repo/multi-bodied/teavm/jobs/p3-sister/build-p3.sh $W narrow
/home/user/w/timed-run python3 -I hosts/teavm-sister/sister.py $W/build-narrow/out-sister/classes.wasm --precompile
# the slice programs: compile at the landing's records (HEAD's lane-A records read STALE): check out 28dc8f141f's
# src/vs/{analyzer,core,interop}.vs + records (delete records files absent there), then with
# VS_CLI_SESSION_IMAGE=~/.cache/vs-hosts/dev-image/9556c54e4560cc06-366658fcb03191dd/byform.wasm:
bin/vs compile specs/sister/probes/call2.vs -o /home/user/w/d1-call2.wasm     # and call1.vs; restore HEAD after
# the tests
SISTER_IMAGE=$W/build-narrow/out-sister/classes.wasm CALL2_WASM=/home/user/w/d1-call2.wasm python3 test-hosts/sister/inmodule_test.py
SISTER_IMAGE=$W/build-narrow/out-sister/classes.wasm CALL1_WASM=/home/user/w/d1-call1.wasm python3 test-hosts/sister/slice_test.py
```

### Nov 22, 11:45 PM ET — CP18 (wave 3 landing), CHANGE LIST FROZEN (rule 22)

Tree: detached d9b2467e9c (the branch tip; 4eb1eceea1, the per-form gensyms, is NOT an ancestor — kept out). Installed
pair CP17: builder 9556c54e, core b2d4555b, kernel ad3b0e7f, runtime 7173432c. `records.py check` at the tip: 15,351
definitions · stale 210 · doubled 9 (vs.interop 89, vs.core 73 + 9 doubled, vs.macros 22, vs.analyzer 8, program-runtime
4, java.lang Math 3 / StrictMath 3, jit-wasm 2, backend 1, 10 closures; most of them "minted by 9556c54e, which diverged
from the tree's builder of record 3535c2e5"). Minter and encoder throughout: the installed CP17 builder 9556c54e.

1. Kernel leg: `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild` (fresh KERNEL_REBUILD_DIR, window 160) → wat2wasm → census
   (`ks_lowered` present, else stop). Kernel sources since CP15's kernel: tally.vs (F2 THE READ FLOOR), alloc.vs (cell
   924, tid >= 2), eve_core.vs (ec_aget marks), header-map.vs (row 924). Runtime leg: `KERNEL_KEYSTREAM=1
   kernel-module-build runtime` (kept when byte-identical).
2. The program_runtime port re-encoded WHOLE (census k1 · dsl-emit · wat2wasm · parity · kernel-records, the CP5 reenc
   recipe): F2 added three imports, so every body moves in the port's index space. boot.vs is already re-encoded (lane C,
   6ce9f63ef8: start + module-form).
3. The universe (the thirteen corpus files) minted by 9556c54e INTO the existing records tree, file-parallel (pmint2's
   whole-file sessions, jobs 4 — mint-records' default unit; written by records.py write into the tree as the serial
   path writes, so cutoff=/diverged= provenance is kept: mint-records' cold path copies a fresh-root tree over the
   existing one, which keeps no cutoff and leaves superseded built/ stamps behind).
4. The eve family: a :redef dev image of the step-2/3 records over the step-1 kernel (linkstream + byform-link
   BYFORM_LINK_POLICY=redef) → `toolchain/eve-mint toolchain/eve-closure.txt` (130 sources: vs.interop, eve, java.lang
   Math / StrictMath among them) by 9556c54e into the tree; orphan closure records deleted if the check names any.
5. `records.py check`: stale 0 · doubled 0. Commit sources + records + kernel.wasm (+ runtime.wasm if it moved).
6. linkstream → byform-link (KERNEL_KEYSTREAM=1) → byform-land (SPEED-GATE vs CP17, tolerance 1.034; a STOP is
   re-measured ALONE with toolchain/speed-gate, the tolerance never raised) → the nine pair files →
   check-unresolved-callees → kernel-provenance.json (kernel leg / template leg / census / runtime leg).
7. Named tests: splice_real_site, agg_stage_splice, pscr_agg, fold_par, fold_site, small_vector_tuple, door_tuple,
   d2_stream_alloc, pkt_a6b_java_io, eve_host_macro_route, reduced_tag_tally, retire_class15_proof, bit_door,
   aget_inline, tatwd_u2_kernel_rows, tatwd_u3_view, auto_par_scan, reduce_range_long, nested_anon_fn; the quick smoke
   vs CP17; vanilla_main v500k hash 9259dd6c5f124c92 at 1 and 4 workers; F2's acceptance: matmul 500 completes, matmul
   200 peak RSS vs CP17's 540 MB.
   Every heavy step under `flock /home/user/w/heavy.lock`, leashed at 2x its prices.tsv row (kernel-rebuild 2,472 s,
   mint-universe 938 s; link-redef / link / land by price-guard); the re-encode and the eve mint have no row: 2x their
   receipts (CP5b re-encode 619 s → 1,238 s; W3-D eve mint 5,576 s → 11,152 s).
   Named residual, not this landing's to chase: the corpus and eve records are emitted by 9556c54e, whose L4 aget inline
   predates F2's floor mark — an inline aget in those records reads a slot uncounted WITHOUT marking its depth until the
   next landing re-mints them with CP18's builder (procedure §1.5). The corpus has 7 aset sites (macros 3, analyzer 1,
   core 2, jit_wasm 1).

- **AMENDED before the kernel leg (coordinator, 11:55 PM ET):** the tree is e47840dfc2 (fast-forward from d9b2467e9c),
  carrying fde23ec814 — runtime.vs runtime_is_slab_form compares the memory end UNSIGNED (the signed compare wraps at a
  2 GiB memory: every REPL-mode program under the mesh failed "page … is not resident"). Step 1's runtime leg must now
  MOVE runtime.wasm (the driver stops if it is byte-identical). Named tests add threading_qualified_heads_test and the
  jolt compile-forms bench (`bin/vs run bench/jolt/compile_forms.clj`, expected to pass the page fault and stop at the
  known qualified-deftest blocker). The chain (steps 1-6) runs as ONE `flock /home/user/w/heavy.lock` (CP18_HELD=1, no
  nested lock), and the tests as one more.
- **AMENDED again before the lock (coordinator, 12:10 AM ET Nov 23):** the tree is 0a0a91e369 (fast-forward), adding D3
  (core.vs stage runner; analyzer.vs F1 eduction/sequence/into fusion + the C9-before-F1 fix; its branch-side records are
  re-minted by step 3 with the rest of the universe; no kernel source). Named tests add tatwd_d3_bars_test and
  canonical_form_test (66 passed / 17 failed on CP17, pre-existing). The two-hour bound of a background task cuts the
  one-lock chain into three locked segments (kernel..dev image · eve mint, check, commit · link and land).
- **AMENDED a third time before the lock (coordinator, 12:20 AM ET):** the tree is 7f1bde70c4 (fast-forward): W3-B's
  records.py fix (span-less closure records refused eve's served stream), vs.interop/register-class!'s rest arity restored
  (re-minted through eve-mint), F2's release PER THREAD (23b155ba3f: tally.vs, the program_runtime port, alloc.vs's 924
  store removed, header-map row 924 now TALLY_UNITS_OFF — carried by steps 1-2 unchanged), pkt_a2's subset following record
  sources, vendor/eve-text. Named tests add blob_enc, shape_list, net_walk, tl_01b_blob_roundtrip, src_registry,
  pkt_a2_numbers. The chain's segments run under their OWN lock, /home/user/w/landing.lock (the heavy queue is ~20 deep
  and flock is not FIFO): the box is shared with at most one other heavy job, so a price-guard trip is read with its load
  and re-measured alone, that step only.
- **12:09 AM ET — step 1 stopped at its first fragment, a tooling defect fixed at its source:** `scripts/kernel-rebuild`
  sources lib_chain's helpers out of vs-wasm-leg by name, and L3 wave 2 (a9fa7bee3f, CP17) made ns_requires read through
  two helpers the list did not name (`read_dialect`, `ns_read`; lib_path also probes `eve_stream_has_ns` /
  `eve_stream_has_file`). MEASURED: `read_dialect: command not found` · `ns_read: command not found`, the driver compiled
  over an empty prelude, fragment `count` → `RUN-TRIP form 2 vs.wasm.transpile/build-module-ctx` (28 s). No kernel had
  been rebuilt since CP15, so nothing met it. Fixed: the four helpers added to the sourced list; the prelude walk now
  reads 38 files with no missing command. Not a change to the kernel's inputs: step 1 re-runs as frozen.
- **12:47 AM ET — step 3 done, step 4 NARROWED by the check (rule 22: an amendment from a measurement, made before step 4
  ran):** kernel-rebuild 326 s (load 4.3; K1 ac32fb38, 401,532 B, F2 exports present — a first stop at 12:15 was my
  driver's census line, `grep -q` on a pipe under pipefail SIGPIPEs wasm-objdump, a false stop; fixed, the kernel kept);
  runtime leg 69 s (runtime.wasm cba89232, ONE byte from CP17's 7173432c: fde23ec814); program_runtime re-encode 1,077 s
  (load 6.1; 3,017 -> 3,020 records, 2,373 bodies moved); universe mint 724 s (sessions 565 s, 2,239 s summed, jobs 4;
  macros 536 · core 530 · analyzer 483 · jit_wasm 404 s). Check after it: 15,368 definitions · stale 91 · doubled 0 ·
  minter 3535c2e5 11,728 "shown equivalent per file: 9556c54e" — the 9556/3535 divergence is gone, and EVERY stale record
  is src/vs/interop.vs's (84 vs.interop + vavs.interop + 10 of its closures: unverified, 4 spans D2 moved, 1 layout). No
  eve-family record is stale: the universe re-mint moved no eve stamp. So step 4 mints vs.interop alone through eve-mint's
  closure route (it is the closure's first source: it mints alone in its own context, as 960308f11d did), on the :redef
  dev image of these records — not the whole family (~5,100 s). If the check after it names any eve record, the family
  mint runs.
- **12:59 AM ET — step 4 (vs.interop alone through eve-mint, the :redef dev image d22d39ac of these records, linked
  630 s): session 39 s, V 89 · E 0, records changed 18, diverged 0 — and the check read stale 101 (was 91), every one
  `minted by 9556c54e, unverified: no record of src/vs/interop.vs shows it reproducing the output of the tree's builder of
  record 3535c2e5`. A check defect, fixed at its source (records.py cmd_check): the evidence set paired a record's minter
  with each cutoff but never two cutoffs with each other, and vs.interop/__form0 (/__form29, 56, 59, 79) reads `minter
  a5e9… cutoff=3535…,9556…` — 3535c2e5 and 9556c54e each reproduced its bytes, so they are shown equal FOR THIS FILE.
  No mint could give the old pairing what it wanted: CP17 shipped vs.interop minted by a5e9058a (cutoff 3535), so no
  3535-primary interop record has existed since, and a re-mint only adds a cutoff. After: 15,368 definitions · stale 0 ·
  doubled 0 · minter 3535c2e5 11,818 (shown equivalent per file: 9556c54e). The eve family is not re-minted: no eve record
  reads stale (the CHANGE LIST's "if the check after it names any eve record" did not fire).

### Nov 23, 1:01-1:30 AM ET — CP18 STOPPED at THE SPEED GATE (ratio 1.12, re-measured alone): not landed

Source commit aab08ae66c (records + kernel.wasm ac32fb38 + runtime.wasm cba89232 + the two tool fixes; check stale 0 ·
doubled 0). linkstream 5 s · byform-link 419 s (byform VALID 157f8457a9582706, 17,540,044 B; unresolved callees CLEAN; arm
check CLEAN) · byform-land 218 s: SYMTAB-VERIFY OK on both, then `SPEED-GATE: new 157f8457a9582706 7.23 s · previous
9556c54e4560cc06 6.57 s · ratio 1.10 (tolerance 1.034) -> STOP` (load 2.5; runs new 8.50/7.78/7.23, previous 7.78/6.57/7.36).
Re-measured ALONE (`toolchain/speed-gate <link>/land src/vs/kernel/wasm <w>`, landing lock, load 2.0, one harvest beside
it): new 7.51/7.68/7.87 s, previous 6.83/6.69/7.02 s, **ratio 1.12 -> STOP** — every round slower, so not noise. Nothing
installed: the pair in src/vs/kernel/wasm is still CP17's, and aab08ae66c (kernel.wasm/runtime.wasm beside CP17's pair) is
a landing source commit, not a tree to ship on its own. Receipts: cp8/cp18-attr/ (sg1.txt, land-speed-gate.txt, attr.txt).
Attribution, measured (cp8/cp18-attr/attr.sh: aget-only and aset-only loops, 5M steps, each pair compiling and running its
own, alternating, load 1.3-2.1):

- The probe's hex function, compiled by the candidate, carries exactly 22 more calls than CP17's — one per `aget` site —
  each to `vs.core/rt-floor-mark` -> kernel `tally_floor_mark` (depth global, clamp to 31, OR a bit into RMASK): F2's
  read-floor mark, through the emitter's in-place arm (805abc582f items 10-11).
- aget-only: CP17 208/217/218 ms · CP18 233/231/248 ms — the mark costs ~5 ns an aget (+11% on a pure aget loop); the
  probe's ~5 M aget reads make ~25 ms of its ~0.8 s gap.
- aset-only (values past the wide table, so every store releases a box): CP17 10,528/10,369/10,425 ms · CP18
  10,590/11,062/11,432 ms — +2-10% (tally_store_rel's floor chain); the probe's ~1.1 M asets make ~0.05-0.2 s.
- ~0.6 s of the gap is NOT attributed by these two loops. Other candidates in the tree, not measured: the corpus now minted
  by 9556c54e (L4 inline / U4 run-time split decisions in core's own code, where CP17's corpus was 3535c2e5's), D2's
  invoke call cache, D3's stage runner, the splice fix.
  The gate is a STOP: the tolerance is not raised and the land is not re-run. What it needs is a producer change to cut F2's
  per-read and per-store cost (or a gap attribution down to the remaining ~0.6 s by probe pairs), then this landing's
  relink: its records, kernel and dev image stand (/home/user/w/cp18).

### Nov 23, 1:15-1:50 AM ET — CP18's speed-gate gap attributed: all of it on F2's per-byte path (Lane B's), none elsewhere

Static first (rule 6): the probe compiled by each pair with `vs compile` (names tables), names attached (toolchain
attach-names), every function reachable from vs.tool.speed-probe/hex and /msg-byte walked in parallel, call lists aligned,
bodies normalized (call targets by name, global indices) — 1,771 function pairs (cp8/cp18-attr/pwalk2.py, pwalk2-probe.txt).
Changed and on the per-byte path, every one F2's (805abc582f / 23b155ba3f):

- hex: +22 calls, one per inline aget, to rt-floor-mark -> tally_floor_mark;
- rt-acc-set (the aset row): pstore -> tally_store_rel (#2847) -> #912, the old release (#839) plus #898 and #904
  (the floor keep: RMASK ctz, an `i32.atomic.rmw.cmpxchg`, a chain append) where CP17 called the release (#2838) alone;
- tally_scope_toss (#913, reached from leg:r.sc, 14 sites in hex — every loop iteration's toss): now calls #909,
  tl_floor_toss (96 instr: clears RMASK bits >= d, walks the floor chain, frees the kept boxes of depth >= d);
- aget1's row mark (#910); #903 (release by bottom) one compare more.
  Changed but NOT on the per-byte path: vs.core/-c2-get3 (the tuple arm), coll-get-rest, coll-lazy?, coll-node?, prog--nth--2,
  vs-first, the printers — reached only through count, nth at init, the cast-error and print paths, once a run. So the corpus
  re-mint, D2's invoke cache, D3's stage runner and the splice put no changed code on the probe's loop.
  Micro-benchmarks, landing lock (the heavy queue 15 min without the lock), 5 alternating rounds, min: tossl (a loop, no
  array) 11 vs 7 ms — nothing; sched (the schedule loop's shape) 4,736 vs 4,738 ms, 1.000; **tossa (an aget, an aset and the
  iteration's toss) 4,256 vs 4,588 ms, 1.078 min / 1.091 median, CP18 slower every round** — the probe's 1.10-1.12 shape:
  read marks the depth, the store releases into the floor chain, the toss frees it (CP17 run-kept the box and never freed
  it: the memory F2 exists to reclaim). The aget-only loop's +11% is the marks alone. (Two loops of mine, rounds.vs and an
  overflow control, threw `integer overflow` on both pairs — my int ranges, not a pair difference — and were dropped.)
  The gap goes to Lane B (F2's design). This landing relinks ONCE from /home/user/w/cp18 when F2's producer change lands.

### Nov 23, 2:00 AM ET — CP18 RELINK, CHANGE LIST FROZEN (rule 22): lane B's floor fix on the CP18 state

Tree: a2d25eb544 = this lane's 77261e1b15 + 0c103cc618 (lane B: 9645ce9ec8 THE READ FLOOR AT THE SCOPE — no mark call on an
inline aget, the scope-open row marks; 0c103cc618 the cheap arms — a plain release with no mark open, the innermost mark the
scope's own keep, the floor chain only for an outer mark, the gate's CAS only once another thread exists (header cell 928),
the toss tested inline). Both tool fixes (kernel-rebuild's helpers, records.py's cutoff pairs) kept. Lane B's port gate
(.work/b/dslgate3.log) has not run (queued on the heavy lock since 1:27 AM ET, empty); its earlier run (dslgate2) emitted
3,020/3,020 before 9645ce9ec8. Step 2's re-encode runs the same emit (dsl-emit of the whole port, wabt, encode parity) and
stops the chain on any failure.

1. kernel-rebuild (fresh dir, K1, census + F2 exports incl. tally_scope_open_mark) · runtime leg (≠ CP17's 7173432c).
2. program_runtime re-encoded whole.
3. core.vs, jit_wasm.vs, wasm/backend.vs, jit/runtime_abi.vs minted by 9556c54e into the tree (whole-file sessions, jobs 4).
4. records check stale 0 · doubled 0 (if eve records read stale, the chain stops: the family mint is then its own segment).
5. commit · linkstream · byform-link · byform-land (SPEED-GATE vs CP17, tolerance 1.034, never raised).
6. THE BAR BEFORE INSTALL: cp18-attr/tossa.vs (aget + aset + toss) and ag.vs, 5 alternating rounds, CP17 pair from git
   (28dc8f141f) vs the candidate: tossa min ratio <= 1.01, else stop and report, nothing installed.
7. install the nine files · unresolved callees · kernel-provenance.json; then the named tests, the smoke, the hashes, matmul.
   One landing lock for 1-6 (~55 min by this session's walls: 326 + 69 + 1,077 + ~700 + 13 + 5 + 419 + 218 + ~150 s).

- **2:25 AM ET — step 3 stopped, a producer defect fixed at its source:** kernel-rebuild 337 s (K1 c76d88a8, 401,763 B,
  F2 exports + tally_scope_open_mark present) · runtime leg 10 s (cba89232 again: byte-identical to the first build) ·
  program_runtime re-encode 957 s (census/emit/wabt/parity clean — the port gate lane B had not run; 2,371 bodies moved) ·
  the four-file mint 419 s: core / backend / runtime_abi E 0, **jit_wasm.vs E 1 `Unable to resolve symbol: w5-floor-row in
  this context`** — 9645ce9ec8's w5-aget? (line 5869) names w5-floor-row, defined at line 10667; a session that already
  held it never saw the forward reference, a whole-file mint does. do_files writes nothing on an E row, so no record moved.
  Fixed: `(declare w5-floor-row)` beside jit_wasm.vs's other declares (a new statement form; no other form's span moves).
  The chain re-runs from step 3 over the same kernel and port records.
- **2:33-2:50 AM ET — the relink STOPPED at THE SPEED GATE again; not installed:** four-file mint 379 s (all E 0 with the
  declare), check 15,375 definitions · stale 0 · doubled 0, source commit 21abaaa057, linkstream 5 s, byform-link 412 s,
  byform-land 209 s: SYMTAB OK, `SPEED-GATE: new 55c3cb9cdfb3aa87 7.31 s · previous 9556c54e4560cc06 6.54 s · ratio 1.12 ->
  STOP` (load 3.9). Re-measured ALONE (load 5.8 -> 4.9): new 8.65/8.35/7.70 · previous 7.68/6.82/6.80 -> **1.13 STOP**.
  The micro bar PASSES (tossa min 0.988 / median 1.020; aget-only 0.937) — lane B's fix cured the loop that reproduced the
  gap, but not the probe. Static walk of the probe on this candidate (cp18-attr/pwalk2-relink.txt): hex's 22 floor marks are
  6 rt-scope-open-mark calls now (scope opens 8 -> 2); still on the per-byte path, all F2: the aset row -> tally_store_rel
  (#2848); #903 -> #904 -> #905 (66 instr, the release by bottom); every iteration's toss #914 (201 instr with the inline
  test) still reaching the floor toss #910 (96). The probe's loops open MARKING scopes (their reads of w, h and k-table), so
  their stores take the floor arms the micro does not.
  Coordinator, 2:50 AM ET: lane B found a soundness gap in its fix (cell 928 set by the worker at startup: main can skip the
  CAS before a late worker sets it). F2 is NOT landed (nothing installed); this relink's kernel predates that fix.

### Nov 23, 3:00 AM ET — CP18 WITHOUT F2, CHANGE LIST FROZEN (rule 22; coordinator's decision: F2 lands at CP19 when it passes the gate on its own)

Reverted (one commit): 0c103cc618, 9645ce9ec8, 23b155ba3f, 805abc582f (805abc582f carries no E15b change — its other hunks
are F2's own bench/STATUS.md and docs/memory-model.md prose — reverted whole) and this lane's `(declare w5-floor-row)`.
Measured after the revert: tally.vs, alloc.vs, header-map.vs, eve_core.vs, program_runtime.vs, runtime_abi.vs, backend.vs,
jit_wasm.vs byte-equal to 805abc582f^; core.vs differs from it only by the other lanes' hunks (D2, D3, tuple; no floor
symbol anywhere in src/vs). Kept: E15b, D2, D3, D4, W3-A, W3-C, the runtime.vs unsigned compare, both tool fixes.
Against CP17's commit 28dc8f141f the kernel tree now differs ONLY in boot.vs (a port, lane C's K1 records) and runtime.vs
(runtime.wasm cba89232, built twice this landing, byte-identical): NO kernel-rebuild input changed, so per procedure §3
("only when a kernel source changed") the kernel leg does not run — kernel.wasm is CP17's ad3b0e7f (K1, CP15's build)
restored from 28dc8f141f — and the program_runtime port, byte-equal to CP17's, takes CP17's K1 records back from
28dc8f141f (records.py check holds them to the port's bytes) instead of a re-encode.

1. restore kernel.wasm + records/vs.kernel.wasm.program-runtime from 28dc8f141f; runtime.wasm stays cba89232 (census K1).
2. mint core.vs, jit_wasm.vs, wasm/backend.vs, jit/runtime_abi.vs by 9556c54e into the tree (whole-file sessions, jobs 4).
3. records check stale 0 · doubled 0 (an eve record stale stops the chain).
4. commit · linkstream · byform-link · byform-land (SPEED-GATE vs CP17, 1.034; a STOP without F2 is a different producer:
   stop and attribute) · install · unresolved callees · kernel-provenance.json.
5. named tests, the quick smoke vs CP17, vanilla_main hashes at 1 and 4 workers, matmul 500/200 RSS (reported; not a bar).

### Nov 23, 2:51-7:10 AM ET — CP18 LANDED WITHOUT F2 (builder a1e26109, core 9f218e05, kernel ad3b0e7f unchanged, runtime cba89232; speed gate 0.98)

Source 204d9ec934 (the F2 revert 8a49849654 + core / jit_wasm / backend / runtime_abi minted by 9556c54e: 411 s, E 0;
records.py check 15,365 definitions · stale 0 · doubled 0). linkstream 4 s · byform-link 420 s · byform-land under the
landing AND heavy locks (heavy lock held 3:48:47 AM ET after 2,548 s in its queue; the land 277 s): SYMTAB OK both,
`SPEED-GATE: new a1e26109de831770 6.36 s · previous 9556c54e4560cc06 6.52 s · ratio 0.98 -> PASS` (load 2.66 -> 1.14);
unresolved callees CLEAN; landed af4b6d1feb (the nine files + kernel-provenance.json). A driver edit of mine truncated the
running mint phase's script (an in-place write; the mint had finished and written) — resumed from the check, nothing lost.
After the land: six ORPHAN vs.interop statement records deleted (2ea56086e9) — __form29/56/59/62/65/79, each an exact
duplicate (span + module sha) of __form30/58/61/64/67/81 under an older form numbering, their meta.wasm gone since
960308f11d (W3-B's interop re-mint): every Java-prelude and eve stream build died on them (FileNotFoundError
__form29/meta.wasm) — on the branch tip too (another lane's tree logged it at 9:00 UTC). `write --forms` never deletes, so
a renumbered statement's old record stays; records.py check does not see a record naming a missing module (open).
Named tests on CP18 (vs test, one at a time, landing lock):

- PASS: splice_real_site, fold_par, fold_site, d2_stream_alloc, reduced_tag_tally, retire_class15_proof, bit_door,
  aget_inline, tatwd_u2_kernel_rows, tatwd_u3_view, auto_par_scan, reduce_range_long, nested_anon_fn, tatwd_d3_bars.
- FAIL, pre-existing: pscr_agg 166/1 (the with-redefs row; 164/1 on W3-A's probe), door_tuple 38/4 (= CP17),
  pkt_a2_numbers 240/4 (walled its 60 s compile on CP15-CP17; compiles now through E15b).
- WALL, this landing's change exposes a deeper defect: small_vector_tuple — 934faa9295's compares class Long/MIN_VALUE
  as long (5) and the code-5 field door refuses it (`rt-long?` false: literals past 2^53 already read inexact —
  -9007199254740993 -> ...992, 4611686018427387903 -> ...904), ClassCastException at load. Producer fix: prog-h-tup-class
  returns 5 only when (rt-long? e), else 0 (a vector) — a core.vs change and a relink, NOT made here.
- WALL (compile 60 s): agg_stage_splice, pkt_a6b_java_io, threading_qualified_heads, canonical_form, eve_host_macro_route
  (600 s), blob_enc, shape_list, net_walk, tl_01b_blob_roundtrip, src_registry. The eve ones measured: THE SESSION's
  install of eve's bundle answers `E 6 0 5 … vs.interop/register-class!` (stage 5: a top-level form's run threw) and the
  session then waits to its leash (1,800 s) instead of failing. The SAME E on the CP17 pair with CP17's dev image over this
  tree's records: a RECORDS defect, not the pair. At the branch tip the stream could not be built at all (the orphans).
  Bench: vanilla_main v500k hash 9259dd6c5f124c92 at 1 and 4 workers (fold 26-31 ms) · quick smoke vs CP17 0.906 (matmul
  0.36; nqueen 1.01, sudoku 1.16, bedcov 1.12, fib 1.06, transients 1.09; fresh compile+run, load ~2) · matmul 200 29.1 s,
  peak RSS 572 MB (CP17 540 MB) · matmul 500 traps `unreachable` at 2,024 MB, 118 s (CP17's defect; F2 is out) · jolt
  compile_forms: the REPL-mode compile finished (2,353 s, mesh linked) and stopped at "the source map was not attached"
  (the source-map tool's session image trapped `unreachable`), rc 1 — past nothing to judge "page not resident" by.

### Nov 23, 7:15-8:45 AM ET — the eve install's `E 6 0 5 … vs.interop/register-class!`: re-derived and bisected

Every eve program fails at THE SESSION's install of eve's bundle (`inst`), then the session hangs (the prelude's `load
5` never answers) until the compile's bound. Re-derived per Phantom defects:

- TREE: the bundle alone (`inst` + `quit` into one image, no program): CP17's records (28dc8f141f) 0 E; W3-B's 9f9be81863
  (orphans removed) and this tree 1 E — the same row; CP17's records also clean in CP18's dev image: NOT the pair.
- 127 of 130 closure sources swapped back to CP17's records: E stays; Math/StrictMath on W3-B's records: E stays; all 66
  same-span vs.interop records on CP17's: E stays. Prefixes in closure order: vs.interop alone 0 E; + java/util/TimeZone
  (the first caller of register-class!) 1 E. vs.interop re-minted alone with D2's or C11's interop.vs change reverted:
  E stays. vs.interop + TimeZone minted together: E stays. The one clean producer is the whole closure minted in ONE
  session (CP17's records); every vs.interop minted through a sub-list (W3-B's 960308f11d, this landing's step 4) fails.
- Found on the way, both fixed at the producer here: (1) 8 lifted closures named by java.util.AbstractMap's records and
  carried by no record (CP17 carried them in vs.interop/invoke, invoke*, -read-builtin; a vs.interop-only re-mint rewrote
  those without them) — records.py check now reports a named-but-uncarried closure as STALE (it read stale 0 here; it
  reads stale 6 now); (2) the session compile now ends at its first E row (scripts/vs-wasm-leg compile_session: a
  watcher kills the embedder; the compile already failed on any E row, it only ran on to the bound).
- The fix: the eve family re-minted in ONE session (toolchain/eve-mint over the whole eve-closure.txt, CP18's dev image,
  minter CP18's builder a1e26109) — then check, the bundle install test, the ten walled tests. Records only: the pair
  does not link eve's records, so no relink.

### Nov 23, 9:00 AM-12:15 PM ET — the eve install's `E 6 … register-class!`: ROOT-CAUSED to E15b's java.lang.Math / StrictMath in eve's closure

Bisected on the bundle alone (`inst` + `quit`, CP18's dev image unless noted), every step a measured install:

- CP17's records (28dc8f141f): 0 E, in CP17's image and in CP18's. CP17's tree + this tree's interop.vs (C11 431044a2a5,
  D2 a2ba00de61, each and both), vs.interop minted alone by CP18's builder: 0 E. So neither the builder, the minting
  context nor interop.vs.
- The same records with java/lang/Math.vs OR java/lang/StrictMath.vs added to the closure (E15b, 73818d8cf8): 1 E; with
  both: 1 E; their records re-minted in the full family: byte-identical, 1 E; their duplicate closure copies dropped:
  1 E. This tree's own records with the two out of the closure: **0 E** (8,549 loads).
- Spent on wrong theories, recorded so they are not re-run: the closure-carrier move (W3-B's note), the sub-list mint
  context, a full family mint by CP18's builder (5,036 s session, 0 session E rows; its records then read stale 164 —
  CP18's builder diverges from the builder of record — and were discarded), D2's and C11's interop changes.
- The mechanism inside the install (why a vs/lang namespace's records at the closure's end trip `register-class!` for
  every program, while the same call from a plain program runs) is NOT pinned: an open item for E15b's owner (W3-B).
  The fix, at the producer (E15b's closure addition), records only — the pair does not link eve's records, so no relink:
- toolchain/eve-closure.txt: StrictMath.vs and Math.vs removed (128 sources); their 203 records removed (records.py
  linkstream refuses records of a source outside the corpus). A program whose Java prelude needs Math compiles that
  prelude again instead of being served (E15b's speedup, lost until the install defect is fixed).
- The 8 lifted closures java.util.AbstractMap's records name and no record carried (CP17 carried them in vs.interop's
  invoke, invoke*, -read-builtin; vs.interop's sub-list re-mint dropped them): restored from 28dc8f141f byte for byte as
  lifted-closure records `_/<cid>` (source AbstractMap.vs, unchanged since CP17; their minter lines kept).
- records.py check (30bfc48670) now refuses a named-but-uncarried closure; the session compile ends at its first E row.
  After: records.py check 15,164 definitions · stale 0 · doubled 0; linkstream clean.

### Nov 23, 2:20 PM ET — HANDOVER (landing lane, stream 1): CP18 state, what passed, what is open, the next commands

**State.** Worktree `/home/user/valuescript/.claude/worktrees/lane-land`, detached, NOT pushed. CP18 landed at af4b6d1feb
(without F2): builder `valuescript.wasm` a1e26109de831770 · core 9f218e056fc18496 · kernel ad3b0e7f423d5238 (CP17's,
unchanged) · runtime cba89232d69736b6 (fde23ec814's one byte). After it: 2ea56086e9 (six orphan interop statements),
00785bbe8c (tests banked), 30bfc48670 (records.py closure guard; session compile ends at its first E row), 52dfdf36d4
(Math/StrictMath out of eve's closure, AbstractMap's 8 closures restored), this entry. records.py check: 15,164
definitions · stale 0 · doubled 0. Land SPEED-GATE 6.36 vs 6.52 s, ratio 0.98 PASS; unresolved callees CLEAN.
**Passed on CP18** (VS-TEST: files=1 pass=1 fail=0 walled=0): splice_real_site, fold_par, fold_site, d2_stream_alloc,
reduced_tag_tally, retire_class15_proof, bit_door, aget_inline, tatwd_u2_kernel_rows, tatwd_u3_view, auto_par_scan,
reduce_range_long, nested_anon_fn, tatwd_d3_bars. vanilla_main v500k hash 9259dd6c5f124c92 at 1 and 4 workers. Quick smoke
0.906 vs CP17. Failing as on CP17/the probe: pscr_agg 166/1, door_tuple 38/4, pkt_a2_numbers 240/4 (before 52dfdf36d4).
**The eve compile wall is PRE-EXISTING, measured (timed-run, VS_TEST_TIMEOUT=1800, a row probe each 60 s):** blob_enc on
CP17's pair + records 1,817 s WALLED, shape_list 1,818 s WALLED; blob_enc on CP18 1,815 s WALLED — the same row profile
(bundle install to ~8,560 rows in ~2 min, ~9 min with no new row, then the prelude's forms a few rows per minute). No E
row now (52dfdf36d4). The ten walled named tests (blob_enc, shape_list, net_walk, tl_01b_blob_roundtrip, src_registry,
eve_host_macro_route, agg_stage_splice, pkt_a6b_java_io, threading_qualified_heads, canonical_form) cannot finish at
their bounds on CP17 either; receipts /home/user/w/cp18/keep/meas-cp17.log, meas-cp18.log, /home/user/w/cp18/meas/*/probe.log.
**Open, in order:**

1. Collation: the branch tip (claude/pensive-einstein-3n121g 42486bcc4f) does NOT merge into this tree — a trial merge
   conflicts in 3,508 files, among them src/vs/kernel/wasm/tally.vs and src/vs/wasm/backend.vs (the branch carries F2;
   this tree reverts it: a semantic conflict, procedure §2 — not resolved here) and the records. The coordinator decides
   which side's F2 state and records CP18 ships with; the pair here was linked from THIS tree's records.
2. The eve session compile's slowness (pre-existing): the ~9-minute flat stretch after the install and the minutes per
   prelude form, in THE SESSION (vs-embed --exec-load abi, `session lazy macros`) — measure where (VS_SESSION_KEEP=1 keeps
   the rows) before any change.
3. CP19: E15b's java.lang.Math / StrictMath in eve's closure make the install trip `E 6 0 5 … vs.interop/register-class!`
   for every eve program (bisected: either source alone triggers it; their records are what the compiler emits; a plain
   program making the same call runs). Restore them to toolchain/eve-closure.txt (and re-mint their records with
   toolchain/eve-mint over the whole closure) only with that install fixed. pkt_a2_numbers loses E15b's speedup until.
4. CP19: small_vector_tuple — core.vs prog-h-tup-class returns 5 only when (rt-long? e), else 0 (Long/MIN_VALUE and longs
   past 2^53 are not rt-long?: the code-5 field door throws ClassCastException at load).
5. F2 (lane B's floor fix + the cell-928 soundness fix) lands at CP19 on its own speed gate; this tree's records are
   minted without it.
6. Source-map tool trap after jolt compile_forms (lane C): attach_end (scripts/vs-wasm-leg 2537-2570) `unreachable` with
   r0 among the windows; repro `VS_SESSION_KEEP=1 bin/vs run bench/jolt/compile_forms.clj` (~40 min).
   **Next commands** (in the worktree): `python3 toolchain/records.py check records` (expect stale 0 · doubled 0);
   `bash scripts/check-unresolved-callees`; an eve install alone: build `python3 toolchain/served-stream records records
   <d>/s $PWD`, then `{ printf 'inst 6 8\neve.vsrb'; printf 'quit 4 0\n'; } | term/hosts/c/vs-embed --exec-load abi --dir
   <d>/r0::/ ~/.cache/vs-hosts/dev-image/a1e26109de831770-<HEAD:records16>/byform.wasm session lazy macros x.vs` with
   eve.vsrb copied into <d>/r0 (0 E expected). Kept for the next agent: /home/user/w/cp18/cp17pair (CP17's nine pair files,
   for A/B), /home/user/w/cp18/keep/ (logs), /home/user/w/cp18/meas/ (probe logs), the dev images
   ~/.cache/vs-hosts/dev-image/a1e26109de831770-* and 9556c54e4560cc06-366658fcb03191dd. Drivers:
   specs/fold-fix/cohost-parfuse/cp8/land-cp18.sh, cp18-tests.sh, cp18-provenance.py, cp18-attr/. dprint: no config in this
   tree (it comes with the branch's lint merge, item 1), so this LOG is not dprint-formatted.

## 2026-11-23 2:30-6:30 PM ET — streams 1 and 5 (one agent, fresh box): the tree at stale 0, the sliced and split eve mints PROVEN, eve's install traps root-caused

Branch `claude/zealous-lamport-t99phl` (from `claude/pensive-einstein-3n121g` db433ce18d; main 2ff1489375 merged at
e486259671). Box: 4 cores, 16 GB, fresh (`term/hosts/c/build`, the pinned lint tools; `bb lint` rc 0).

### The tree

- `records.py check records` at the start: 15,164 definitions · stale 67 · doubled 0 (re-derived). Now: 15,258 · stale
  0 · doubled 0 (5cb7bcc3aa). The seven stale compiler files harvested on CP18's builder (1,105 s, 0 E); boot and
  program_runtime re-encoded K1 (parity 479/479 and 3,031/3,031 equal). These records carry F2 (the sources do).
- The tree's program_runtime records need kernel exports CP18's kernel lacks (`bake: kernel.hm_cur_init not a kernel
  export`): every pair from this tree needs the kernel leg (K1 rebuild: 288 s here; cc4bbbed80e69ea2, 402,859 B).
- Fixed on the way, each at its producer: `kernel-records` took a sha16 minter that check rejects (480 boot records
  stale; 08de13021c); `byform-link`'s side-by-side checks raced on a cold `$TOOLS` (`Bus error`, THE ARM CHECK FATAL
  over a VALID pair; 09622c68da); `kernel-census` reused a stale span plan after a port edit (56 of 479 defns failed;
  354a2c88f2) and now runs its chunks on N jobs (boot 332 → 70 s, encode.out byte-identical; 0b131180f); `kernel-records`
  kept a removed defn's record (5cb7bcc3aa).

### Item 1 — PROVEN: sliced and split eve mints equal the serial mint

Probe 2 (68fdc7689570d17e), eve files 1-75, position files off: sliced vs serial 0 files differ, split vs serial 0;
E 0 everywhere; walls serial 1,186 s · sliced 788 s · split 546 s. Three producers fixed (late-body `order`; a rest arm
judged per session → RECORDS_VANAMES; body-qualified closures in eve-mint-par). Details and the correction of a wrong
first mechanism: `docs/build-as-library.md` §5. Full-eve serial vs split: at CP19 (below).

### Item 2 — eve's install traps: ROOT-CAUSED

Re-derived on the probe: 547 of eve's 2,045 install statements trap, 97 in `vs.interop/register-class!`; every thrown
name is a record loaded without a row. Producer: link-flavored fn records (no invoke.d0-d3) — 58 of vs.interop's 60, 102
of eve.atom's 134 — from fast-loop harvests (a2ba00de61) and mints before 635fffd0c1; the ABI loader gives them no row,
their Var never publishes. After the install `vs.interop/registry` is an empty atom. Math/StrictMath only exposed it: the
embedder answered a request with its LAST form, and Math.vs's register-class! was the stream's final module — moved off
the end, the same 549 traps read E 0. Fixed (c0612ab479): the harvest refuses eve-closure sources; eve's bundle refuses a
link-flavored fn module; vs-embed answers the FIRST trapped form. (A macro-time "hang" I reported was a phantom: the
second defmacro's compile, > 5 min at 99% CPU, is the eve compile wall — item 3, unexplained.) The bisect: a delegated
session, 4 installs; census reproduced here.

### CP19 — change list (rule 22), and the one open input

1. Kernel leg (K1): stream 7's kernel exports the tree's program_runtime records need; with F2's kernel edits.
2. The records at 5cb7bcc3aa (the corpus incl. small_vector_tuple's fix cae6a6460 and stream 8's fixes; boot,
   program_runtime).
3. `.unresolved-callees`: delete `vs.analyzer-scope/char-code-at-0` (the probe link: 1 STALE).
4. `toolchain/eve-closure.txt`: java/lang/StrictMath.vs and Math.vs back at 129-130; the eve family re-minted on CP19's
   dev image (loader flavor) — serial and split, diffed and timed (the full-scale proof of item 1).
5. Validation: SPEED-GATE; named tests on `--jobs 4` (CP18's 14 + small_vector_tuple, door_tuple,
   with_redefs_reaches_callers, analyzer_nonascii_name, qualified_macro_heads); stream 8's self-test breadcrumb row and
   `check-mesh-link`; eve's install 0 traps; blob_enc / shape_list; quick smoke; vanilla hashes at 1 and 4 workers.
6. Landed through `toolchain/vs-build --land <work> <commit> --kernel --tests …` (BUILD-CUTOVER.md C1's receipt).

**Open: F2.** The tree carries it (six commits 805abc582f…05062b22e9; its owner measured 1.08 / 1.13 / 1.11 alone, STOP at
1.034). A revert for CP19 conflicts in jit_wasm.vs (three hunks: w5-holds? / w5-num-consumer? / w5-rel-free? are built
on it) — a semantic conflict in the F2 owner's in-flight code (procedure.md §2: reported, not resolved here). CP19 waits on
the F2 owner (claude/gracious-babbage-0odvl3, streams 2/3/4/7) for either F2 passing its gate alone or their revert, and
merges their handover in the same build.

Kept for the next agent: `/home/user/w/{probe.sh,probe2.sh,kleg.sh,proof.sh,rewrite.sh,ab-install.sh}`, probe images
`/home/user/R/probe/link` (4015a349) and `/home/user/R/probe2/link` (68fdc768), proof logs `/home/user/w/proof2`.

## 2026-11-23 2:40–4:25 PM ET — streams 6 and 8 (one agent): stream 6 item 1 root-caused; stream 8's probe pair P8 measured

Provenance: valuescript `claude/blissful-ritchie-cp130i` from `db433ce18`; atom.broker `claude/blissful-ritchie-cp130i`
= b4ff5be + patches 0001–0006; JDK 21.0.13, node 24.22.3, wasmtime 45.0.1, wabt 1.0.39; a fresh box (nothing from the
handovers' kept files survived).

### Stream 6 — item 1 CLOSED at its producer (CORRECTION: not EveBackedVector's in-image behaviour)

The in-image cohost seat was **retaken as `:clj`**: `cohost.shim` requires `cohost.hosts.auto`, which on a `:clj` reader
loads `cohost.hosts.jvm`, whose top-level `install!` reset the `:teavm` adapter `hosts.teavm` had installed. As `:clj`,
`boot!` wants the Eve fill and requires `cohost.memory-eve`; with 0004 EveBackedVector refused, the require failed inside
`try-all` and the fill stayed off (221); with 0005 it compiled and core booted over Eve collections (166, 139 errors).
Fix: `hosts/jvm.clj` installs only when no adapter is installed (atom.broker `8dec2a769` = patch 0006; cohost.cljc
`af4b1be`). Cohost mini (wip25 step 3) per variant — `specs/sister/d1-cohost-mini.sh`:

| variant                     | ADAPTER | battery | COHOST-EVAL | boot errors |
| --------------------------- | ------- | ------- | ----------- | ----------- |
| V0 0004                     | :clj    | 221/221 | 4/4         | 0           |
| V5 0004+0005                | :clj    | 166/221 | 3/4         | 139         |
| VP static Map.of only       | :clj    | 221/221 | 4/4         | 0           |
| VR Comparator.reversed only | :clj    | 221/221 | 4/4         | 0           |
| VF0 0004+0006               | :teavm  | 221/221 | 4/4         | 0           |
| VF5 0004+0005+0006          | :teavm  | 221/221 | 4/4         | 0           |

The JVM cohost preflight runs the body's own seat, so it was retaken too. With 0006 it censuses the seat's load:
1422/1422 refused 0 (battery 221). With `cohost.memory-eve` required explicitly: 1525/1525 refused 0 with 0005,
1518/1525 refused 7 without (the seven 0005 resolves). Full wip25 on 0005+0006: MINI 168, EVEFILL 13/13, OPEN 40/40,
EXC 28/28, FNSIZES x3, DIVCHECK x2, COHOST-PAST-NS-EVAL YES, COHOST-EVAL 4/4, BATTERY 221/221, PREFLIGHT-REPL
1372/1372; PREFLIGHT-COHOST FAIL only on its `1699` literal. **Open (operator):** the gate's target — 1525 with the
explicit memory-eve require (recommended), or 1422 as written. Not edited. Item 2's sister image + sister tests: next.

### Stream 8 — probe pair P8 (`specs/fold-fix/cohost-parfuse/cp8/probe-s8.sh`)

The tip held 67 stale records (F2, A2, D3, W3-D and stream 8's edits over CP18's records) and kernel inputs past
CP17's kernel, so P8 carries them all: kernel-rebuild K1 `cc4bbbed80e69ea2` (282 s; runtime.wasm = CP18's `cba89232`),
ports re-encoded (boot 472→480, program_runtime 3017→3032, parity 3031/3031), harvest of seven corpus files (stale 0),
records.py check 15,258 definitions · stale 0 · doubled 0, link 628 s, land: builder `d348c7de9fc30869`, core
`0e45dc54ab27f5d9`, SPEED-GATE ratio 1.13 STOP (the tip's F2; CP18 measured 1.12 with F2) — pair complete, not installable.

| check                       | CP18           | P8                                  |
| --------------------------- | -------------- | ----------------------------------- |
| with_redefs_reaches_callers | —              | pass                                |
| analyzer_nonascii_name      | —              | pass                                |
| qualified_macro_heads       | —              | pass                                |
| pscr_agg (with-redefs row)  | 166/1          | pass                                |
| door_tuple                  | 38/42          | 41/42 (meta :tag row, below)        |
| pkt_a2_numbers              | 240/4          | walls 60 s; 240/4 at a 1800 s bound |
| self-test                   | 87 ok · 1 FAIL | 84 ok · 4 FAIL (below)              |

- **self-test**: `core link` ok on both. `user macro breadcrumb`: CP18 rc 3; P8 compiles, but the map carries only
  `um.vs:7:*`, not `um.vs:5:3 inc2` — still open. `eval def / nil` and `test summary drift`: NEW on P8 — `(println "a")`
  printed no newline: D2's `f_wline` gave fd_write two iovecs once, and wasmtime 45.0.1 writes one iovec a call
  (`nwritten` 1, /home/user/w/iov/t.wat). Fixed (`a25f879ab`, loop on nwritten; logic checked as WAT) — proof rides the
  next probe pair. `windowed compile`: ok on CP18 and P8's first run, FAIL once under load — not a defect claim.
- **door_tuple** `(nil? (meta ^Stats [1.5 2 3 4]))` (TUP-2): JVM 1.12.0 answers `{:tag user.Stats}` (the :tag
  evaluated: `(= Stats (:tag m))` true); VS answers `{:tag Stats}` (a symbol: analyzer.vs lit-meta-wrap's
  meta-tag-quoted), and the typed-tuple arm does not fire on P8. Other literal meta matches JVM. Open (operator): TUP-2
  and the :tag quoting both depart from the 2026-10-04 ruling "expression metadata as in Clojure".
- **pkt_a2_numbers**' four rows are `hash` of numbers: the test expects Clojure's hasheq (= JVM); VS hashes by eve's
  scheme (program_runtime.vs:4288, 13364: "Merkle Phase 2 … plan §1b", identical across VS / eve-JVM / eve-CLJS). Not a
  slip — two decisions disagree; no persisted layout depends on it. core.vs:21039's header still claims Clojure's hash
  (stale). Open (operator).
- kernel-rebuild sourced no `art_sha_prime` (`87b11d636`): its symtab check died silently every rebuild.
- Not yet run on P8: check-mesh-link (running), jolt compile_forms.

## 2026-11-23 5:20–6:10 PM ET — stream 8: probe pair P9 PROVES the fixes; hand-off to the pipeline agent for CP19. Stream 6 reopened (operator)

Provenance: valuescript `claude/blissful-ritchie-cp130i` at `2be1d6747` (+ test rows `111c9431c`); P9 = P8's records and
kernel (no kernel input moved) + boot / program_runtime re-encoded + analyzer harvested; records.py check 15,261
definitions · stale 0 · doubled 0; link 427 s; land: builder `8ffc41a331d08880`, core `a509ab7f9713d1d3`, **SPEED-GATE
0.97 PASS** (P8 1.13 STOP). Driver `specs/fold-fix/cohost-parfuse/cp8/probe-s8.sh` (P9 parameters in its header).

| check                                 | CP18           | P8             | P9                                       |
| ------------------------------------- | -------------- | -------------- | ---------------------------------------- |
| self-test                             | 87 ok · 1 FAIL | 84 ok · 4 FAIL | **87 ok · 1 FAIL** (breadcrumb row only) |
| door_tuple                            | 38/42          | 41/42          | **pass**                                 |
| with_redefs_reaches_callers           | —              | pass           | **pass**                                 |
| analyzer_nonascii_name                | —              | pass           | **pass**                                 |
| qualified_macro_heads                 | —              | pass           | **pass**                                 |
| pscr_agg                              | 166/1          | pass           | **pass**                                 |
| pkt_a2_numbers (VS_TEST_TIMEOUT=1800) | 240/4          | 240/4          | **244/1** (the -0.0 hash row, eve-wide)  |
| check-mesh-link                       | 29 ok · 7 FAIL | 27 ok · 9 FAIL | 28 ok · 8 FAIL                           |

**For CP19 (proven on P9):** `a25f879ab` println's newline (self-test eval def / nil + test summary drift green;
thread_smoke answers back), `2be1d6747` literal :tag evaluated (door_tuple 42/42), `111c9431c` hash rows, `87b11d636`
kernel-rebuild sources art_sha_prime, plus D4's written fixes the earlier entry lists (with_redefs, nonascii, qualified
heads, door longs, core-link self-test row) — all green on P9. `3dd756f47` (mesh image / TCB) moves image_globals off 0
but the side files stay 0/6: the link links over the BUILDER template (~9,100 globals: hello image 9,102, snap 9,253)
where transform.py's input is the plain link (1,762; image 910) — the snapshot must choose its globals after the live
walk to match (the earlier entry's point (c)); not fixed.

**Still open in stream 8:** `user macro breadcrumb` (P9 compiles; the map carries um.vs:7:* only, not `um.vs:5:3 inc2`);
pkt_a2's walled 60 s compile at the default bound (stream 1's E15b / Math closure item); the -0.0 hash row (eve's
canonical bytes keep -0.0's sign on every eve host while (= 0.0 -0.0): an eve-wide decision); jolt compile_forms not run.

**REGRESSION ON THE TIP, not stream 8's (for the pipeline agent / stream 2):** `(println (vec (->> [1 2 3] (map inc))))`
alone → `RUN-TRIP form 0 quot` on P8 and P9; `(vec (map inc [1 2 3]))`, `(into [] (map inc) …)`, `(quot 7 2)` answer;
CP18 answers [2 3 4]. Only `->>` trips — the threading macro's expansion path (the tip's macros.vs: A2's byte loop
1f9eda6e2 "WIP, UNPROVEN", the splice detection). check-mesh-link's burndown_probe_thread_last answers row and
`vs test burndown_probe_thread_last` (WALLED run: form 9 quot) are this. Must not reach CP19 unfixed.

**Stream 6 — item 1 REOPENED (operator, 2026-11-23: "We want sisters to always be working with the eve memory model in
which they sit").** 0006 (seat keeps :teavm) is right but, alone, leaves the Eve fill OFF on the seat. Target now: the
TeaVM seat boots with the fill ON. Measured: JVM seat with `boot!` wanting the fill on :teavm → battery 221/221,
preflight 1526/1526 refused 0 (memory-eve loads naturally). In-image, three blockers peeled in order: (1) an Eve
deftype's static getBasis not reflectable (Compiler.emitValue) — FIXED by the supplier opening IType classes;
(2) Reflector/invokeNoArgInstanceMember on an eve.vec.EveVector ("meta", "count") traps `dereferencing a null pointer`
in Method.invoke — the generator wrote a NULL caller (ReflectionMetadataGenerator `!reflection.isCalled`) because the
type never reaches Method.invoke's receiver in build-time analysis (instances meet the Reflector only from run-time
code); two ReflectionDependencyListener seeds (receiver seed in handleInvoke's consumer; IType Class values forwarded
from allClasses) left the image byte-size unchanged and the trap in place — next: confirm the listener's consumers fire
(the image has no eve.vec.EveVector.meta…@caller); (3) an Eve map embedded as a code constant ("Can't embed …
[Leve.region.TeavmHeap;") — likely downstream of (2). The unproven edits: `specs/sister/experiments/s6-eve-fill-teavm-wip.patch`
(boot.cljc fill policy, OpenReflectionSupplier IType rule, the listener seeds; three checkstyle LineLength lines in it).
Item 2 (sister image + sister tests) and item 3 (basilisp's mailbox leg) not started.

## 2026-11-23 6:00-8:05 PM ET — streams 1 and 5: eve's install traps closed at their producers; item 3 root-caused; item 8 ports landing

### Eve's install, every trap's producer (each re-derived on a probe)

- **The family overlaid, not replaced** (a944ce85d0): `write --forms` deletes nothing, so a whole-family re-mint kept 46
  orphan closure records and one stale link-flavored copy; eve-mint / eve-mint-par now remove the family's records before
  writing. Full family, loader flavor, probe 2: bundle refusals 35 → 0, `register-class!` traps 97 → 0.
- **Statements emitted in link flavor** (ce51ce3794, `library` posture): under `macros` only a form that loads now got
  the loader's flavor; an installed statement minted a closure from its bare content cid and the chain threw it. The eve
  mints now pass `library` (every form loader-flavored; a program's compile unchanged). Probe 3 (e39123abf7f2ef52), eve
  1-75, same install: without `library` 77 traps (`E 6 0 5 … clo-adaa98e8663d0b59`), with it **0 traps, no E row**.
- **Protocol tables filed under a `declare`** (2a1c41e8cf): `write`'s reach rule re-homed value defs too; eve.flat.chunk's
  IHandlePos / IRecordInfo / IMapSource tables ran ahead of their protocol's atom def. Value defs now stay; eve's bundle
  refuses a table registered ahead of its protocol. Full family re-written: the 9 `@` traps → 0, 395 → 386 (= the link
  flavor above, those sessions predating `library`).
- **The embedder answered a request's last form** (c0612ab479) and **was never rebuilt** (697279a14f, `build --if-stale`).

### Item 3 — the eve compile wall: ROOT-CAUSED (a delegated probe; fix written, not built)

A trip unwinding through `swap!`'s pinned region leaks the reader's epoch pin (core.vs `prog-h-state-swap-loop!` pins;
a trip is re-thrown past `rt-epoch-unpin`). A session keeps going, min-safe freezes, the tally's zero-queue grows past
TALLY_ZQ_CAP/2 and every toss flushes a walk of the whole queue that frees nothing. After eve's install (385 leaked pins)
a one-line `def` took 71 s and a `defmacro` 181 s; with the pins released, 0.15-0.26 s. Reproduced with no eve:
`(declare g) (def a (atom 0)) (def z (swap! a (fn [x] (g x))))`. With the install's traps closed (above) the install
leaks nothing; a trip in any session still freezes reclamation. The probe wrote a kernel fix (per-thread pin notes in
retire.vs + `retire_thread_unpin_all`, `tally_pins_reset`, boot.vs `ses_unpin` at each request's end) as
`session-trip-unpin.patch` in worktree-agent-a965b275a48eee9d5 (1b6cfea142) — not merged here: its commit went in after
a refused first attempt, so its merge is the operator's; the patch is reviewed against rule 12 before any build.

### Item 8 — the build in `.vs`

- records.vs `check`: byte-identical to records.py check (re-derived here: same 5 lines, both exit 1; 143 s vs ~12 s).
- session-start.vs build side: 7 of 7 comparisons byte-identical (968 lines; 5aa72dd63a). Python file kept: its boot is
  the native lane's C2, its write waits on records.vs `write`.
- pmint2 / mint-records / vs-build planner: ported and plan-identical (1,260 lines) but UNCOMMITTED — the commit was
  refused by the session's permission check; staged in worktree-agent-a678bd0fa0b9a65c7, the operator's to land.
- The `.vs` records verbs run 19-31× the Python's wall (correct, slow): a cost on the harvest path, open.

### CP19 change list, revised

Adds to the 2:30-6:30 PM entry's list: the `library` posture (boot K1 records in the tree); the eve family re-minted with
`toolchain/eve-mint` (family replaced, `library`) on CP19's dev image, Math/StrictMath back in the closure; validation adds
eve's install: 0 traps. Open as before: F2 (its owner's).

## Nov 23, 7:57 PM ET — item 3, THE EVE COMPILE WALL: ROOT-CAUSED — a trip leaks the swap!'s epoch pin; the session never releases it

Tree: worktree-agent-a965b275a48eee9d5 at ba46850c63 (claude/zealous-lamport-t99phl merged). Image: probe 2
`/home/user/R/probe2/link/byform.wasm` (68fdc7689570d17e). Embedder: `term/hosts/c/vs-embed` (wasmtime 45.0.1 C API,
rebuilt 7:32 PM ET by --if-stale). Bundle: the loader-flavor eve family, `/home/user/w/evefull/fresh/s/eve.vsrb` (I row:
10,997 records). Session: `--exec-load abi … session lazy macros`, `inst` then one `load`; a fresh session directory
every run. Receipts: `/home/user/w/item3/{A,B,T,U}/rows` (rows timestamped, seconds from start), the probe files beside.

**Seconds per phase (T rows: analyze · ir · emit, s).**

| form                                   | no install (A)        | after eve's install (B)   | after the install, pins released (U) |
| -------------------------------------- | --------------------- | ------------------------- | ------------------------------------ |
| `inst` (8,452 modules, 395 tripped)    | —                     | 77.9 (first trip at 36.4) | 86.2                                 |
| `(ns …)`                               | 0.008 · 0.000 · 0.021 | 5.03 · 0.14 · 11.92       | 4.51 · 0.13 · 12.13                  |
| a one-line `def` (println of 3 probes) | 0.051 · 0.001 · 0.058 | 32.28 · 0.36 · 38.41      | —                                    |
| a 2-line `defn`                        | —                     | —                         | 82.99 · 0.78 · 45.33                 |
| a 6-line `def` (the release itself)    | —                     | —                         | 70.91 · 1.02 · 261.00                |
| `defmacro m1`                          | 0.123 · 0.001 · 0.101 | 95.30 · 0.76 · 84.91      | **0.152 · 0.001 · 0.107**            |
| `defmacro m2`                          | 0.123 · 0.001 · 0.099 | (stopped)                 | **0.138 · 0.001 · 0.122**            |
| `(def y (m2 (m1 3)))`                  | 0.047 · 0.000 · 0.044 | —                         | **0.060 · 0.000 · 0.048**            |

Probe rows (epoch current · min-safe · readers at min-safe · zero-queue length, `rt-kstat-at 13`): A `10407 10407 – 9`;
B `101825 85073 – 87518`; U before the release `102294 85073 1 122561`, `UNPINNED 385`, after `103440 103440 0 2`, at
the end `104573 104573 0 824`. The queue past TALLY_ZQ_CAP / 2 (65,535) makes tl_toss_flush_due flush at EVERY
materialized toss (its pressure arm), and every flush's partition walks the whole queue (tally.vs tl_flush_round, the
`step` loop: tl_desc / tl_page_of_desc / tl_word_pg per entry) and frees nothing, because retire_min_safe_epoch answers
the leaked epoch. A prior gdb sampler run (`/home/user/w/item3/gdb-samples-e3B.txt`, e3/B, an earlier bundle; kernel
indices mapped by opcode sequence): 15 of 15 samples under tally_scope_close → tally_scope_toss → the flush →
tl_flush_run → tl_flush_round (tl_desc 11, tl_page_of_desc 2, tl_col_pg 2). Each form is slower than the last because
the queue only grows (87,518 at B's first probe, 122,561 two forms later).

**Producer.** A TRIP crossing a pinned region. core.vs prog-h-state-swap-loop! / commit-loop! / commit-loop-w! take
`rt-epoch-pin` (retire_begin_read: a ring slot counted) and run the swap fn under rt-try1..3, which re-throw a trip "as
it came" (program_runtime.vs try_post; core.vs:11103 "rt-try0 lets a trip go on"), so rt-epoch-unpin never runs. A
program ends at its trip; THE SESSION goes on, and nothing releases the slot. Reproduced with no eve at all (T, 1 s):
`(declare g) (def a (atom 0)) (def z (swap! a (fn [x] (g x))))` → `E … pt.a/g`, then min-safe stays at the trip's epoch
(readers 1) and the queue goes 9 → 8,566 → 35,351 over the next two small requests. A program exception (`(throw
(ex-info …))` in the swap fn) releases its pin (prog-h-state-pinned-apply) — only trips leak. eve's install trips 395
statements (`clo-<cid>`: lifted closures loaded without a row — item (c), another agent's); 385 pins were left counted.
Releasing them from a program form (U) brought every later compile back to the plain session's time.

**Why CP17/CP18 walled instead of failing.** The stale embedder answered the install with its LAST form, so the
install's E was invisible and the session ran on with the pins leaked: the bundle install (~2 min), then the prelude's
forms at a few rows per minute — the wall. With c0612ab479 the install answers its first trip (`E 6 0 5 …`) and
compile_session's E watch ends the session: an eve test now fails fast at the install. Once item (c)'s trips are gone the
install leaks nothing, but any trip in a session (a REPL eval, a macro body calling an unbound fn) still freezes
reclamation for the rest of the session.

**The fix needs a pair (kernel leg K1 + boot records), so it is written, not landed:**
`specs/fold-fix/cohost-parfuse/session-trip-unpin.patch` (applies to ba46850c63 with `git apply`). retire.vs: each
thread notes the epochs it pins (a growable manual-lifetime block named by ThreadUnsafe_RT_PINS_BLK, 288 B → 10,240 B:
rule 12's per-thread scratch, epochs only; retire_begin_read notes, retire_end_read forgets) and a new export
retire_thread_unpin_all releases what is still noted. tally.vs: tally_pins_reset (the writer-pin count a trip left —
while it is up tally_handout keeps nothing) and tally_thread_release calls both. boot.vs: ses_unpin beside ses_unbind at
the end of `eval`, `load` and now `inst` (which did not unbind either). The VSv1 ring semantics are unchanged
(retire_parity_test's two readers at one epoch and its out-of-order ends read the same: the note sits beside the ring).
Validation for its probe pair: the plain-session trip repro (T) reads min-safe = current after the trip's request;
p1.vs (U) without its release form reads the plain times; retire_parity_test, retire_sweep_cells_test,
retire_write_leak_test, retire_oracle_rows_test; the land's SPEED-GATE (two more stores per pin on the swap path). Not
done here (no link, mint, kernel rebuild or suite in this lane); the patch is bracket-balanced, not compiled.

### Nov 23–24, 9:15 PM–12:30 AM ET — the native lane merged; CP18 re-baselined; probe pair 8 (the branch's whole delta over CP18)

- **Merged** `origin/spike/chicory-selfhost` (tip 8be590a0f4, stream 5's collation 3ad13fb268, CP18) with `--no-ff`:
  ea279d256f. Five conflicts composed: scripts/kernel-rebuild, boot.vs's mesh image test and program_runtime.vs's short
  `fd_write` — the same defects fixed on both sides; one implementation each (the native lane's, which CP18 ships) with
  both receipts — core.vs's declare line (the same names, two orders) and this LOG (both blocks). Marker sweep: 21 files
  in HEAD and in each parent, none new.
- **CP18 re-baselined** (builder a1e26109, core 9f218e05, kernel ad3b0e7f; alone, load 1.0–1.7; every answer cfast's):
  vanilla row 23 / 20 ms; `VS_ROW=0 VS_F6_LINES=1 VS_BYTEROW=1` 21 / 22 ms — the trace reads `stats takes the streamed
  row fold`, so CP18 has no generic baseline; core's cutter 11,124–11,432 ms (prog-h-line-skip 10,205–10,433, 25
  structs 995–1,054); matmul 200 24.35 / 24.36 s, 530 / 439 MB; matmul 500 traps at 2,039 MB (119 s);
  kcas_displaced_old 10 / 2; fold_par PASS; tatwd_d3_bars 73 / 3.
- **Probe pair 8** (builder b4671168, core bc568281, kernel e18ec631; `/home/user/w/build-p8.sh`): K1 kernel rebuild
  338 s; harvest of core / analyzer / macros / jit_wasm / jit/runtime_abi / wasm/backend 1,194 s, 0 E rows; the
  program_runtime re-encode under `ndefn.sh --all` walled its 3,600 s bound (rc 124) — rerun with ndefn-batch.sh
  (program_runtime 81 s, boot 18 s, vars 3 s); link 631 s, land 253 s, SPEED-GATE 1.10 STOP (stream 3's residue).
  Against CP18 (alone, load 1.0–1.5, every answer cfast's): vanilla row 24 / 29 ms (same); generic 13,178 / 13,217 ms
  (pair 7's); **the cutter unmoved** — prog-h-line-skip 10,564 / 10,805 ms with num-long (08b9c8ff28 cast nothing that
  costs: the producer is elsewhere in core's compile of that loop, named not found); matmul 200 **28.59 / 28.14 s**,
  558 / 469 MB (CP18 24.4 s — the branch's delta is ~16 % slower, as pair 4 was); matmul 500 traps at 2,039 MB;
  **kcas_displaced_old 11 / 1** (10 / 2); **tatwd_d3_bars 75 / 1** (73 / 3); fold_par 67 / 1.
- **fold_par's row was false on JVM Clojure 1.12.0** (1768b2bfce): `(with-redefs [fold-chunk (fn [_] {})] …)` compared
  s1-serial — which never calls fold-chunk: the JVM answers the 7-station map — with the site — the JVM answers {}.
  Pair 8 answered both sides as the JVM does; CP18 passed with a left side of {}. The row now compares the written form
  kept unfused: PASS on pair 8 and CP18.
- Open, in order: matmul 200's ~16 % (the branch's delta; pair 4 measured the same after THE LAZY MARK); the cutter's
  loop in core (10.5 s where the same body as a program defn is 19–22 ms); matmul 500.

### Nov 24, 12:35–12:50 AM ET — stream 3: matmul 200's ~16 % on the branch is F2's release on every `aset`

matmul's hot function compiles identically on CP18 and probe pair 8 (1,067 instructions, 43 loads, 107 calls — box-i32
48, rt-lng-bits 16, prog--aget--2 6; pair 8 opens two scopes fewer), so the cost is in what it calls.
`specs/fold-fix/probes/s3/mm_ops.vs`, both pairs, alternating, two rounds, load 0.6–0.9, ns a pass: `(aget (aget m i)
j)` 2,805 / 2,850 CP18 against 2,814 / 2,963; **`aset` of a double 4,399 / 4,374 against 5,721 / 5,725 (+30 %)**;
mul-add 4,293 / 4,306 against 4,215 / 4,363; a let per pass 3,208 / 3,103 against 3,097 / 3,174. CP18 is "wave 3 minus
F2"; the branch carries F2 — an overwritten element released to THE READ FLOOR (tally.vs tl_floor_rel) — so every store
pays it, and matmul stores one per inner iteration. The same producer as the speed gate's residue: array elements are
boxes, so a store has an old box to release. The fix named: primitive arrays (double-array, long-array, int-array) hold
raw 8-byte values — a store releases nothing — a representation change of the kernel's arrays, its own unit.

## 2026-11-24 1:15 AM ET — auto-par-fuse taken over (one agent, fresh box): the row fold is to be deleted, the general path made the only path

Branch `claude/gifted-fermi-gid8t3`, fast-forwarded to `claude/gracious-babbage-0odvl3` @ 5edfb45bab. Shipped pair CP18
(builder a1e26109). Box: 4 vCPU, 15 GB, fresh — `/home/user/w` (probe pair 8, the JVM jars, v500k) did not exist here.
Installed this session: wasmtime 45.0.1 CLI + c-api (the C embedder built), npm wabt 1.0.39, Clojure 1.12.0 +
spec.alpha 0.5.238 + core.specs.alpha 0.4.74 from Maven Central (`/home/user/w/jvm-clj`, runner `/home/user/w/clj.sh`).
v500k REGENERATED (`bench/1brc/generate.js` is unseeded): sha256 fe8c15dfe3a36444, 6,851,896 B, 500,000 rows; cfast's
answer on it (sha256 of its two output lines) be977f024144. Every fold-ms below is this file's, chunk 20,000, `vs mesh`.

### 1:22 AM ET — THE ROW FOLD HAS A RESULT STORE IN THE HOST (found by reading; not in the handoff)

`term/hosts/c/mesh.c` "THE FOLD STORE" (doorbell ops 11 PUT / 12 GET, `db_fold`): the row fold's finished, merged table
is written to `~/.cache/vs-hosts/vs-embed-mesh/fold/<sha>.row`, keyed by the module's sha256 and the input file's dev /
ino / size / mtime / ctime; `__row-run` asks for it first (`__row-cget`, analyzer.vs rd-tpl-20) and a later run of the
same program on the same unchanged file loads the stored answer and folds nothing. `VS_MESH_FOLD=0` turns it off.
MEASURED (CP18, vanilla_main.vs, default = the row fold, load 0.6–1.0, every answer = cfast's):

| run                                  | workers | fold-ms                |
| ------------------------------------ | ------- | ---------------------- |
| first run of the file (store empty)  | 4       | 18                     |
| repeats, store on (the default)      | 4       | 7 · 7                  |
| repeat, store on                     | 1       | 11                     |
| store off (`VS_MESH_FOLD=0`), 5 runs | 4       | 16 · 18 · 16 · 19 · 17 |
| store off                            | 1       | 25                     |

So a repeated default run of the row fold reports a cached answer's load time, not a fold. The store is part of the
row fold and is deleted with it. The row fold's own number on this box: 16–19 ms at 4 workers, 25 ms at 1.

### 1:20–1:30 AM ET — VSv1's measured number, with its source

VSv1's auto-par-fuse was the JavaScript fusor `src/vs/macros.js` (2,988 lines at atom.broker b8fb6a8712fa, the parent
of a8f5151791ae "D1 CLOSES: retire the auto-par-fuse fusor", 2026-08-05; copied to `/home/user/w/v1/` for reading). Its
recorded number: `docs/auto-par-fuse/perf-tracking.md` and `docs/auto-par-fuse/README.md` at atom.broker 19371a631 —
reference bench `bench/1brc/idiomatic_1brc_fold.vs` (the reducer tagged `^{:combiner merge-stats}`), `--no-cache`,
4-core sandbox, auto-fold + auto-deftype: **10k rows 0.66 s · 100k rows 3.1 s · 1M rows 27 s** (plain serial 2.6 s /
30 s / 381 s). That is 27–31 µs a row; no 500k figure is recorded (3.1 s × 5 = 15.5 s, 27 s / 2 = 13.5 s by its own
rows). Its design, read: unwind the form to a step list; classify each step (transducible and parallel-safe /
stateful / other) with an inferred purity gate; fuse the stages into one transducer; a reduce whose reducer is in the
associative roster (+ * min max bit-or bit-and bit-xor; str / concat ordered; into [] #{} {}) or carries a user
`^{:combiner m}` becomes `(reduce m init (pmap-sync (fn [chunk] (transduce xf f init chunk)) (partition-all N coll)))`.
No byte scanner, no shape matcher for one program.

### 1:27 AM ET — the reference a general runtime reaches: JVM Clojure 1.12.0 on the same program, same file, this box

`/home/user/w/clj.sh specs/fold-fix/probes/vanilla_main.vs data/v500k.txt 20000 phases` (one cold JVM run, 4 cores):
slurp-ms 57 · split-ms 140 · **fold-ms 468** · answer be977f024144 = cfast's.

### 1:24 AM ET — the cutter's defect, re-derived on CP18 and located in the emitter's frame rule (static)

Re-derived (tree 5edfb45bab, CP18 a1e26109, wasmtime 45.0.1, fresh v500k, `vs mesh --workers 1
specs/fold-fix/probes/s2/cut_parts.vs`, two passes): core's prog-h-line-skip over the 25 chunk starts 8,584 / 8,623 ms;
25 line-range structs 870 / 851 ms; the whole cutter 9,026 / 9,748 ms.
The producer (jit_wasm.vs:3836 `w5-body-rung-frame?`): a frame's numbers are raw i64 only when its body calls a
`vs.core/num-*` row (`w5-rung-scan` mode 1) AND holds no language-intrinsic numeric call (mode 2:
`w5-intrinsic-numeric-call?` — the core names `+ - * < > = inc dec zero?` …). A user namespace's `+` is rewritten to
`vs.core/num-add` by the analyzer, so the loop as a program defn is a typed frame (19–22 ms). In core.vs a bare `+ < =` IS the intrinsic, so core's copy is vetoed whole: CP18's compiled body (function 14147 of valuescript.wasm,
`wasm-objdump -d`) is f64 arithmetic over boxed operands with a box allocation (`call 3097`), a scope open and close
(`call 4044` / `4045`) and a generic `=` (`call 2750`) on every byte. 08b9c8ff28's `num-long` casts added a num-* call
(mode 1) and left the vetoing intrinsics (mode 2) — why probe pair 8 read the same 10.5 s. The fix is the loop spelled
in the tower's rows (`num-add`, `num-lt`, `num-equals`), as the analyzer spells a program's; unproven until a pair.

### 1:27–1:32 AM ET — THE SCOREBOARD BEFORE ANY CHANGE: the shipped pair on the program and three reworded twins

Twins, `specs/fold-fix/probes/gen/`: `twin_rename.vs` (every function and local renamed, shapes and order kept) ·
`twin_let.vs` (lets reordered, vectors destructured instead of read by nth, if-let written as let + if, the file work
in one function's let instead of top-level defs) · `twin_parse.vs` (the line cut at its last `;`, the temperature read
digit by digit in a loop, the per-station value a map `{:lo :sum :hi :n}`, the merge `merge-with`). Each answers
cfast's answer on JVM Clojure 1.12.0 (`/home/user/w/logs/jvm-twins.log`).
CP18 (builder a1e26109), `vs mesh --workers 4`, `VS_MESH_FOLD=0` (the result store off), v500k fe8c15df, chunk 20,000,
load 1.0–2.4, three runs each, every answer be977f024144 = cfast's; JVM Clojure 1.12.0, one cold run each, 4 cores:

| program      | CP18 path taken                      | CP18 slurp-ms | CP18 split-ms | CP18 fold-ms             | JVM fold-ms (slurp / split) |
| ------------ | ------------------------------------ | ------------- | ------------- | ------------------------ | --------------------------- |
| vanilla_main | the row fold (the recognizer)        | 2             | 0             | 16 · 18 · 16 · 19 · 17   | 468 (57 / 140)              |
| twin_rename  | the row fold (names are not matched) | 2–4           | 0             | 18 · 18 · 18             | 554 (60 / 165)              |
| twin_let     | generic (no deferral: let-bound)     | 17            | 333–368       | 4,359 · 4,106 · 3,910    | 701 (57 / 147)              |
| twin_parse   | generic over the deferred file vars  | 2             | 0–2           | 17,922 · 14,340 · 14,431 | 538 (69 / 145)              |

One computation, four spellings: 17 ms, 18 ms, 4.1 s, 14–18 s on the shipped pair — a 230x and an 840x cliff — where
the JVM reads 470–700 ms for all four. The 17 ms is the recognizer's; VS's general path is 6–33x slower than a cold JVM.

### 1:33 AM ET — what it costs to HOLD the 6.85 MB text (probes/gen/slot_cost.vs, CP18, three rounds, ms)

a var's root (`def`) 46.8 / 67.9 / 69.3 · a map value 46.9 / 34.0 / 33.8 · an atom 47.3 / 34.8 / 40.1 · a struct field
(`vs.core/line-range`) 47.8 / 34.0 / 39.9 · a transient map's `assoc!` 35.9 / 35.7 / 48.9 · **a vector slot 0.0 · a
closure's environment 0.0 · a pmap over a fn closing over it 1.0–2.5**. The producer (kernel eve.vs, the slot's tier
3): a STRING_LEAF stored in an ExtCID-headed slot is stored under the SHA-256 of its bytes, computed at every store
(~34 ms for 6.85 MB). So arm A''s 25 LineRange structs pay 25 hashes (851–870 ms measured), and a top-level
`(def text (slurp f))` pays 47–69 ms before any fold. A chunk held as a VECTOR `[leaf lo hi lim]` pays none.
CORRECTION (1:40 AM ET, probes/gen/carrier_cost.vs and door_cost.vs, CP18): a vector holding the text pays nothing
when BUILT (a literal, `vs.core/prog--vector--4`, the line arm's door: 0.0 ms a call) and 33–35 ms when it is conj'd
into another vector (25 of them 825–871 ms). A generator carrier (`vs.core/lazy-seq-gen-w`: the text held by the
carrier's force closure, lo / hi raw words) pays nothing either way: 25 built 0.28–0.30 ms, 25 LineRange structs
827–984 ms; each kind through pmap 2.3–3.6 ms. The byte loop's 1.7 us a row is the row's own (the door is 0.0 ms).

### 1:35–1:46 AM ET — PROBE PAIR G1, CHANGE LIST FROZEN (rule 22): the row fold deleted, the general path its only path

Built in `/home/user/w/bt1` with `specs/fold-fix/cohost-parfuse/cp8/probe-s8.sh` (stream 8's script: a throwaway worktree,
nothing of the pair committed). Kernel and ports are the tip's, no edit of mine: K1 kernel-rebuild 1:34–1:38 AM ET →
kernel.wasm e18ec6317fc77cd0 (probe pair 8's), runtime cba89232 (CP18's); boot re-encoded 107 s, program_runtime
re-encoding. The harvest (shipped builder a1e26109) of analyzer.vs, analyzer_scope.vs, core.vs, macros.vs,
wasm/backend.vs, jit_wasm.vs, jit/runtime_abi.vs — the tip's state plus, and nothing else:

1. **analyzer.vs — THE ROW FOLD DELETED**: 117 definitions, 1,373 lines. The hand-written byte scanner carried as text
   (rd-tpl-0…22, rd-tpl-vsf / vsf2 / vsf-off, rd-helper-text), the 1BRC shape matchers (f6-row-tenths? / -parse? /
   -step? / -seed? / -assoc? / -sum? / -slot? / -nth? / -subs3? / -subs4? / -pl? / -str? / -num? / -call? / -iflet /
   -no-shift?, rd-merge? / -merge-fn? / -merge-assoc? / rd-nth-pair?, rd-form=?), the record row (rd-row-type … rd-step-rt),
   the row plan and its site forms (rd-site-plan / -plan2 / -plan-row / -plan-f1, rd-row-of, rd-cfn-f1, rd-site-form /
   -row / -chunk, rd-helper-forms / -let, rd-idents, rd-row-prelude), the `VS_ROW` switch (rd-row-on?), the flat-map
   cursor sites (rd-fc-*: 40 definitions) and rd-core-ok? / rd-names-free? / rd-tinit?. SORTED, not swept: the cut is
   the set of definitions the kept entry points no longer reach once rd-rewrite holds no row plan and no flat arm
   (`/home/user/w/closure.py`: 64 kept, each named with its caller in the block's new header). KEPT, with the general
   path's use of each: the deferral record and its forces (rd-rewrite → arm A' reads the text, lines unread);
   rd-reads? (the hook's test; ses-file-work?); f6-row-fn-parts / -defn-parts (F1's f1-tl-rf-purity, C9's
   f6-c9-rf-code); rd-f1-site / rd-pa? (arm A's site, f6-direct-a-site); EAGERMAP (rd-eager-root); THE TRANSIENT-LOCAL
   FOLD (f1-tl-*: the purity rule by which arm A proves a chunk fn pure — a rule over any reducer on a local
   transient, relabelled, not the row fold's).
2. **analyzer.vs — arm A' with no switch**: `VS_F6_LINES` / f6-lines-on? deleted (rd-aprime-site?, f6-direct-aprime-t).
3. **core.vs — the cutter typed**: prog-h-line-skip's arithmetic in the tower's rows (num-add, num-lt, num-equals), its
   base through the long door.
4. **core.vs — THE LINE CHUNK**: a chunk of a text's lines is a generator carrier of kind 9 (prog-h-line-chunk: the
   seq of the lines of [lo, end) of the leaf; prog-h-line-vec its lines; prog-h-reduce-linechunk its reduce arm in
   prog-h-reduce-gen); prog-h-line-chunks / prog-h-fold-line-chunks cut these, and no LineRange of the whole text is
   built; prog-h-line-parts answers a line chunk's parts as well as a LineRange's; line-chunk-of is F1's source door.
5. **macros.vs**: F1's arm 1 enters through prog-h-line-parts (its helper reads the parts, not a LineRange's fields);
   `-f1-source` hands a `(split-lines s)` seed as `(vs.core/line-chunk-of s)`; THE BYTE ROW with no switch
   (`VS_BYTEROW=1` deleted, `=trace` kept as a witness line); the line arm's deopt continues over a line chunk.
6. **host**: `term/hosts/c/mesh.c` THE FOLD STORE deleted (doorbell ops 11 / 12, db_fold, db_fold_entry, `VS_MESH_FOLD`);
   `scripts/mesh-fast` GUEST_SWITCHES without `VS_F6_LINES` and `VS_ROW`.

Then check · linkstream · byform-link (K1) · byform-land. No second link.
**Measured on the pair, against CP18's table above:** cut_parts.vs (the cutter); vanilla_main and the three twins,
fold-ms at 4 workers and 1, every answer against cfast's; the tests fold_par, fold_site, fold_fusion, fold_engine_reduced,
auto_par_fuse, auto_par_scan, line_range_seq, line_view, split_lines_contract, d2_line_source, file_range,
runtime_undefer, byte_row, pscr_agg, agg_stage_splice, splice_real_site, par_dispatch_drain.
**NOT in this build, named now (the next unit's list):** the dead code this deletion leaves with no producer — core.vs's
FlatMap (its type and its arms in ~25 core rows), THE ROW TYPE, `rt-row-map`, the kernel port's flat rows and
`rowmap` export (a port re-encode); the deferral's top-level-def spelling dependence (twin_let); the cutter as a
word-at-a-time scan; the merge.

### 1:58 AM ET — WHY THE REWORDED TWINS ARE SLOW: what one plain operation costs (probes/gen/ops_cost.vs)

CP18 (`vs mesh --workers 1`, the harvest running on another core) against JVM Clojure 1.12.0 (one cold run), ns a call
over 200,000 calls; every row includes one call of a fn value (the first row is that alone):

| operation                                   | VS (CP18) | JVM | VS / JVM |
| ------------------------------------------- | --------- | --- | -------- |
| an empty pass (one call of a fn value)      | 1,870     | 91  | 21x      |
| index-of / subs / parse-long tenths         | 3,565     | 429 | 8x       |
| the digit-loop tenths (loop + nth of a str) | 9,509     | 318 | 30x      |
| `(nth s i)` of a string                     | 2,305     | 64  | 36x      |
| `subs`                                      | 2,913     | 89  | 33x      |
| parse a line to `[station t]`               | 7,866     | 119 | 66x      |
| parse a line to `{:station … :t …}`         | 31,000    | 280 | 111x     |
| `[a b]` destructure                         | 4,599     | 80  | 57x      |
| `{:keys [a b]}` destructure                 | 11,720    | 79  | 148x     |
| a 2-vector literal                          | 3,795     | 36  | 105x     |
| a 2-key map literal                         | 21,173    | 37  | 572x     |
| `(nth v 2)` of a 4-vector                   | 3,069     | 16  | 192x     |
| `(:hi m)` of a 4-key map                    | 9,124     | 19  | 480x     |
| bump a `[lo sum hi n]` vector               | 4,864     | 124 | 39x      |
| bump a `{:lo :sum :hi :n}` map              | 50,482    | 181 | 279x     |
| `get` from a transient map, 400 keys        | 11,318    | 133 | 85x      |
| `assoc!` a held vector                      | 6,968     | 113 | 62x      |
| `assoc!` a fresh 4-vector                   | 11,412    | 155 | 74x      |
| `assoc!` a fresh 4-key map                  | 32,269    | 83  | 389x     |
| `get` from a persistent map, 400 keys       | 7,276     | 47  | 155x     |
| persistent `assoc`, 400 keys                | 6,439     | 142 | 45x      |

twin_parse's row is a map literal (21 us), a `{:keys}` destructure (12 us), a map bump (50 us) and an `assoc!` of a
fresh map (32 us): ~115 us a row a thread, 500,000 rows over 4 workers = 14 s — its measured 14.3–17.9 s. So the
reworded twins are slow because a plain VS operation is 8–570x the JVM's, and a call of a fn value alone is 1.9 us.
No fold fusion covers that: it is the runtime's own cost, and it is what the row fold's 17 ms hid.

### 2:02 AM ET — G1's harvest: 943 s, 0 E rows; the records check's provenance verdict; linking

`session-start.py harvest` of the seven files on the shipped builder a1e26109: 943 s, no E row, 121 records deleted (the
row fold's 117 definitions and four others the tip had already removed); rc 1 is `records.py check`'s provenance
verdict — `stale 464 · doubled 0 … diverged 3535c2e5e08b2e71/a1e26109de831770 35` (records minted by the shipped
builder, which a record shows diverging from the tree's builder of record) — the state probe pairs 3, 5 and 8 linked
from. linkstream 4 s; byform-link running.

### 2:05 AM ET — THE LANDING'S OBSTACLE, found by reading (no pushed tree holds CP18's sources)

CP18 was linked from a tree with F2 reverted (8a49849654, landed af4b6d1feb, in the worktree `lane-land`, "NOT
pushed"): neither commit is on any remote branch (`git cat-file -t`: absent here after fetching
claude/gracious-babbage-0odvl3 and spike/chicory-selfhost). The commit that installed CP18's nine files on the pushed
line, 10f679cadb, holds tally.vs / alloc.vs / eve_core.vs / header-map.vs byte-identical to this branch's tip — F2 is in
every pushed tree's sources. So a pair built from this branch carries F2, and every such pair's land read SPEED-GATE
1.06–1.13 STOP (probe pairs 1, 2, 5, 7, 8 above; limit 1.034): not installable. A dry run of reverting F2's six
commits on the tip (05062b22e9 first) conflicts in jit_wasm.vs. What I am doing about it: the fold work is proven on
probe pairs first (G1, then the next); the landing tree then carries the F2 revert redone by hand, a K1 kernel
rebuild and a full harvest — its own build, its change list frozen before it.

### 2:05 AM ET — THE NEXT BUILD's LIST SO FAR (committed UNPROVEN on the branch; frozen only after G1 is measured)

- analyzer.vs **F6 LIN, THE LINEAR ACCUMULATOR** + core.vs prog-h-lin-*: a `(reduce-kv F INIT M)` / `(reduce F INIT C)`
  whose fn literal names its accumulator only in `(get ACC …)` reads and in tails that are ACC or `(assoc ACC K V)`
  writes a plain map in place through a lazy transient (taken at the first write, sealed with the init's metadata at
  the end; an init that is no plain map is written as before; a loop that writes nothing answers its init, identical).
  core's `merge-with` writes its result the same way. Reason: a persistent assoc re-seals its path under SHA-256.
  `test/vs/linear_accumulator_test.vs`: 45 assertions, run on JVM Clojure 1.12.0 first — 0 failures there.
- analyzer.vs **arm A over an inline `(split-lines T)`** and the let reorganisation inlining a let-bound lines binding
  used once as `partition-all`'s source (twin_let's spelling: no top-level defs).
- macros.vs **THE DESTRUCTURING READING**: the aggregation gate reads `(let [[k v] row …] …)` and `(let [[f0 f1 …] s]
  (assoc! …))` as the parameter destructuring and the `(nth s j)` reads they mean.
- core.vs: a line chunk answers `realized?` true, as partition-all's segment does.

### CP19 change list, added: the eve re-vendor and the binary scalar (2026-11-24 ~4:10 AM ET, the coordinator)

The re-vendor of eve `8e46085` (the one bytes scalar 0x28, rebased on eve main `db0334c`) was built on the lane as
`133dc5382e` and reverted on the lane right after its merge: it leaves 514 eve-family records stale (source changes the
lane cannot re-mint), and the landing re-mints the eve family anyway. CP19 carries it: re-apply `133dc5382e`; in
`toolchain/eve-closure.txt` drop `adapters/journal-file/unsupported` and add `eve.fast-proto`, `eve.jlog`,
`eve.fsync`, `eve.crc32`; the eve family re-minted loader-flavored by `toolchain/eve-mint` (`library`, family
replaced). Validation adds `eve_disk_test` (its `binary-is-eves-bytes-scalar` row), the round trip
`test-hosts/eve-mmap/progs/binary_disk.vs` (cmp and `=` at every hop) and its JVM hop `binary_disk_jvm.clj` both ways —
all walled on this pin at the eve family's link-flavored records (docs/binary-native.md §7.1.6).

### CP19 change list, added: vs.wasm.encode's two missing ops (2026-11-24 ~11:40 AM ET, the coordinator)

The native front's session-image link (no bash or Python) stops at the kernel's mesh port: `kernel-encode` over
`mesh.vs` encodes 76 of 81 functions and refuses 5, because `vs.wasm.encode` (`src/vs/wasm/encode.vs`, a corpus file)
has no `wasm/global-set` and no `wasm/atomic-rmw-sub` — and the tools run the builder's own copy of it, so the ops reach
them only through a landing. CP19 carries: the two ops in `encode.vs` (re-minted with the corpus), then
`records/vs.kernel.wasm.mesh` minted by `kernel-records` (it does not exist today). Receipt: docs/chicory-selfhost/
STATUS.md, "Native front remainder" unit 2.

## 2026-11-24 4:40–5:16 AM ET — the lane moved onto stream 1/5's branch: merge `653fe99508` (claude/gracious-babbage-0odvl3)

`origin/claude/zealous-lamport-t99phl` @ 65e03a8408 merged (a merge commit: no rebase, no force-push) into the lane's
eight commits. The five both-sides files:

- `program_runtime.vs`: stream 5's appended block stands first, as it landed (its 3,069 defns at the same ordinal: 3,069
  of 3,069); this lane's `cas_scratch`, `k_extcid_at`, `pin_tab` follow `vl_val` at the module's end. `boot.vs` merged
  with stream 5's order intact (481 of 481). Both ports re-encoded, never hand-merged: `reenc.sh` (kernel-census K1 →
  dsl-emit → wabt 1.0.39 → kernel-encode-parity → kernel-records), builder a1e26109 — boot **481/481 equal**, 482
  records (4:50 AM ET); program_runtime **3,071/3,071 equal**, 3,072 records (4:56 AM ET; 2,369 bodies differ from stream
  5's records: this branch's port carries two imports theirs does not, `kernel/thw_pin_top` and `thw_pin_top_set` —
  stream 7's — and an import moves every function index behind it). `vars.vs` (this branch's `vr_reg`) read "re-encode
  the port" after the merge and was re-encoded too: **35/35 equal**, 36 records.
- `core.vs`: by form; `prog-h-xv-resume` is stream 5's (`prog--quot--2`), B1's string forms theirs.
- `LOG.md`: both sides, in time order. `scripts/vs-wasm-leg`: stream 5's, whole (frozen).
- The launcher's `8a81a6ac67` (the analyzer's VS_ROW_TRACE / VS_F5_TRACE lines to stderr, each once) is vs.main's now:
  `src/vs/main/build.vs` compile-windowed. A/B, `vs compile specs/fold-fix/probes/vanilla_main.vs` under both traces,
  VS_COMPILE_CACHE=0 VS_LIB_STREAM=0, a scratch TMPDIR a side, a private VS_AOT_CACHE: the bash launcher carrying
  8a81a6ac67 (worktree at 791f6f29bd, 1 m 11 s) against `aot/out/vs` (11 m 42 s: the front rebuilt from sources by the
  launcher and the cold cache's native builds inside it) — **the modules byte-equal** (2,112,620 B, sha
  c3a803bfe64953df), the 8 trace lines equal, in the same order, stdout equal; stderr differs by the native launcher's
  own "the front's sources changed; rebuilding it" line and nothing else.

`python3 toolchain/records.py check records` on stream 5's tip: stale 0. On the merge: **stale 166 · doubled 0**, every
one a source edit of this branch that no landing has minted — vs.analyzer 130 (the row fold's deletion and F6 arm A /
LIN), vs.core 13, vs.macros 10 (this lane); vs.jit-wasm 5, vs.wasm.backend 4, vs.jit.runtime-abi 4 (F2 and THE LAZY
MARK, streams 2/3/4/7) — and no kernel-port record. `bb lint` (bb 1.12.209, clj-kondo 2026.10.26, splint 1.25.0, carve
0.2.0, cljfmt 0.13.4, dprint 0.65.0): kondo 0 errors 0 warnings, splint 0, carve clean, cljfmt clean, dprint clean after
`dprint fmt` of this lane's two files (this ledger's 1:15–2:05 AM entries and probes/gen/README.md).

**A rule broken and corrected (this lane's, 2026-11-24).** "Commits carry no model identifiers." This lane's eight
commits of 1:15–3:40 AM ET (ac992464c0 … cf2b558241) each end with a co-author trailer that names a model. They were
pushed to `claude/gifted-fermi-gid8t3` before it was caught and are left as they are (history is kept, nothing is
force-pushed). The merge commit was not yet pushed: its message was amended to drop the line (the tree and the parents
unchanged), and every commit from here carries the session trailer only.

## 2026-11-24 5:35 AM ET — F2's producer fix: THE RAW ARRAY. Probe pair R1's CHANGE LIST, FROZEN (rule 22)

Re-derived first (this box, pair G1 at 791f6f29bd, 3:15 AM ET above): `SPEED-GATE … ratio 1.06 (tolerance 1.034) -> STOP`;
stream 3's `mm_ops.vs`: an `aset` of a double 4,399 ns on CP18, 5,721 ns with F2. The cause read in the tree: a primitive
array's slot holds a box, so every store has an old box to release (program_runtime.vs pstore -> tally_store_rel ->
tl_floor_rel) and every store of a number past the box cache allocates one.

**The fix.** A short / int / long array holds i64 elements and a float / double array f64 ones, 8 B each, in a data block
that is no FORM and holds no reference ('rawa'). A store writes eight bytes: nothing is held, nothing released, no
window bumped. The handle says so (class @+4, length @+8) and its old length word (@+28) is 0, so every record minted
before this — and every reader not yet taught — finds no index in bounds and calls the row, which reads the element.
A byte / char / boolean / Object array is unchanged (a byte's box is the cache's: its store has nothing to free).

ONE build carries (the tree at this entry's commit; nothing is added after the kernel phase starts):

1. **Kernel leg** (kernel-rebuild K1, fresh dir): tally.vs — 'rawa' freeable and edgeless; eve_core.vs — ec_aget /
   ec_alength / ec_aset / ec_arr_elems read a raw handle, ec_arr_new writes the handle's two new words.
2. **program_runtime port, re-encoded whole**: `acc_len` raw-aware; `acc_handle` writes the class and length words;
   `acc_get` (an element as a value: a slot's word, a raw element a fresh Long / Double); `acc_mkraw` (rt-arr-kind!, the
   one place an array gets its kind: kinds 2 3 4 -> i64, 5 6 -> f64; an element of another class leaves value slots);
   `acc_unraw` / `acc_boxed` (a push or a pop gives the handle value slots back first); `seq_view` (a raw view: the
   array's elements as they are when read); `rt-acc-set` (the 8-byte store); every element reader through `acc_get`
   (aget1, nth2, acc_nth, acc_seal, accvec, json, apply's argument packs). The five new defns stand at the module's
   end: no landed index moves.
3. **Emitter, both code generators form for form** (jit_wasm.vs THE RAW ARRAY IN THE EMITTER; wasm/backend.vs d-raw-*):
   - THE STORE STATEMENT — `(aset a i v)` in statement position (now also through a `let` there: w5-emit-let-at), a an
     array local, i a local or a literal, v a raw number of the frame: one 8-byte store when the array is raw and its
     kind takes v as it is; else the row by name over the boxed value, as before.
   - THE RAW READ — `(aget a i)` feeding a bit operand or an f64 operand in a boxed frame: the element as that raw
     number; else the read as before and the consumer's unbox. THE ARRAY READ INLINE's last arm boxes a raw element
     inline before it falls to the row.
   - THE DOUBLE DOOR — a rung frame's store statement whose value is + - * over leaves the rung cannot class (a boxed
     local, an `(aget b j)`): when every such leaf is a Double / an f64 array at run time, computed in f64 and stored;
     else the call it was. bench/plb2/matmul.vs's inner statement is this shape; nothing in the arm names it.
4. **Harvest** (THE SESSION, the shipped builder a1e26109): jit_wasm.vs, wasm/backend.vs, jit/runtime_abi.vs (this
   fix and F2's stale forms) and analyzer.vs, core.vs, macros.vs (the fold lane's next-build list, 2:05 AM ET above).
5. check (stale 0) · linkstream · byform-link · byform-land — **the speed gate's figure against CP18 is this build's
   answer** — then, on the pair: `test/vs/raw_array_test.vs` (88 assertions, every answer JVM Clojure 1.12.0's: 0
   failures there), linear_accumulator, line_chunk, pscr_agg, door_tuple, pkt_a2_numbers, the self-test; matmul 200
   against CP18; the fold scoreboard (vanilla_main and the three twins).

**MEASURED on the JVM while writing the test, not this unit's:** `(aset (double-array 1) 0 5)` throws
`IllegalArgumentException: No matching method aset found taking 3 args` on JVM Clojure 1.12.0 (Reflector matches a
Long to no double parameter); VS's row coerces it and stores 5.0 (core.vs prog-h-aset-coerce, written to VSv1's typed
arrays). The inline store keeps the row's answer exactly, whichever path runs; the test asserts neither. Changing the
row's contract is `aset`'s own unit (the kind-by-class matrix of Reflector.paramArgTypeMatch), not F2's fix.

### 6:15–6:40 AM ET — R1's first link: a defect of this fix, found at the gate, root-caused, fixed. One rebuild, charged

R1's phases ran clean to the land: kernel-rebuild 260 s (K1 5b00ef71f2fd2d86, 403,637 B; `hm_cur_init`, `thw_pin_top`,
`tally_store_rel` exported), runtime leg 54 s (cba89232, unchanged), boot re-encoded 481/481 equal, program_runtime
**3,076/3,076 equal** (341 s), harvest 896 s · **0 E rows · stale 0**, linkstream 4 s, byform-link 537 s **VALID**
(17,726,082 B, sha eec1235c51deb9a3; unresolved callees CLEAN, arm check CLEAN), SYMTAB-VERIFY OK twice — then
`SPEED-GATE: UNMEASURED — the NEW pair eec1235c51deb9a3 cannot compile the probe`.

The trap (speed/compile-new.log, names from valuescript.names): `out of bounds memory access` under
`vs.jit.wasm-numtype/infer-type -> vs.core/-c2-nth2 -> coll-nth-total -> coll-node? -> program/aget1 -> acc_get`.
Cause, read in the tree: **the builder handle has a second maker.** The emitter's own vectors are
`(frame-create 'ACCB' 2)` (jit_wasm.vs -acc-handle-new), and program_runtime.vs `fcre` writes THE FORM MARK @+4 and the
typekey's complement @+8 on every block it makes — the two words this fix took for free and gave to the raw class and
the raw length. `acc_rawk` read "non-zero @+4" as raw, so every one of the compiler's vectors was an array of numbers.
I searched the makers by the constant's decimal spelling (1111704385) and missed the one that spells it 0x42434341
through `frame-create`: mine.

Fixed at the producer (kernel and both code generators): the class is tested as **exactly 1 or 2** — `acc_rawk`,
`acc_len`, `acc_get`, `acc_unraw`, eve_core's `ec_acc_rawp` — `acc_mkraw` gives raw words only to a handle `acc_handle`
made (0 @+4), and every inline arm asks `w5-emit-raw-test` / `d-raw-test` (a builder whose class word is 1 or 2)
before it reads @+8 or @+12; a frame-made handle's @+8 would have bounded any index and its @+12 is unwritten. The
makers in the linked pair, all read now: `acc_handle` (0 @+4), `fcre` (the FORM mark), eve_core `ec_arr_new` (0).
kernel_collections.vs's `-acc-handle` has no record in the tree (the JS runtime's twin).

**Charged (rule 22):** the rebuild is this defect's — kernel leg, program_runtime re-encode, the two emitter files'
harvest, link, land. Lost: the first attempt's link 537 s + land 165 s and the kernel leg 314 s + re-encode 381 s run
twice — 23 min. The harvest of analyzer / core / macros / runtime-abi stands (their records are in the probe tree).

**A reader not taught, named:** the link's `u.m1` / `u.mp` / `u.mc` legs (`(.map arr f)`, a `{:vs/lang true}`
namespace's interop; toolchain bake.vs slab-io-arm) read a builder's length @+28 and 4-byte slots. A raw array reads
empty there. No Clojure program reaches it (a Java array has no `.map`); it is the link's arm to teach, not this
build's.

### 6:41–7:20 AM ET — PROBE PAIR R1: THE SPEED GATE PASSES (0.93 / 0.92 against 1.034); matmul 200 does not — a second defect of this fix, found and fixed

Pair R1 (tree bf35293dce): builder `6296fc041245b10c` · core `7f4a2bd03cca1617` · kernel leg K1 `6cc7602c7d4de711`
(403,609 B, 248 s) · runtime leg cba89232 (unchanged) · program_runtime re-encoded 184 s · the two emitter files'
harvest 256 s, 0 E rows · byform-link 330 s VALID (17,727,585 B) · byform-land 180 s.

| measure (this box, load 1.0–1.3)               | CP18 (a1e26109)         | R1                      | ratio    |
| ---------------------------------------------- | ----------------------- | ----------------------- | -------- |
| THE SPEED GATE, the land's own                 | 5.83 s                  | 5.45 s                  | **0.93** |
| THE SPEED GATE, run again alone                | 5.25 s                  | 4.81 s                  | **0.92** |
| the same branch without this fix (G1, 3:15 AM) | 5.77 s                  | 6.12 s                  | 1.06     |
| matmul 200, three alternating warm runs        | 20.35 · 20.33 · 20.67 s | 29.54 · 29.69 · 28.74 s | **1.44** |

Tests on the pair: linear_accumulator PASS · pscr_agg PASS · door_tuple PASS · raw_array 85 passed, 3 failed · line_chunk
183 passed, 1 failed · pkt_a2_numbers walled at its compile (60 s).

**matmul: re-derived, not guessed.** Its inner statement compiled to THE DOUBLE DOOR as written (the disassembly of
`user/matmul`: the three guards, then `f64.load · f64.load · f64.mul · f64.add · f64.store`). Timed alone
(`dbg/kern.vs`, `dbg/kern2.vs`, ns an inner iteration, n 1,000):

| shape of `(aset ci j (+ (aget ci j) (* t (aget bk j))))`                     | CP18        | R1          |
| ---------------------------------------------------------------------------- | ----------- | ----------- |
| t a literal                                                                  | 3,399       | **38**      |
| no multiplier (`(+ (aget ci j) (aget bk j))`), arrays out of an Object array | —           | **52**      |
| t read out of a double array (matmul's)                                      | 2,019–2,340 | 3,264–3,414 |

So the door runs at 38–52 ns where its guard holds, and the guard on the boxed multiplier never held. The box, dumped
(`dbg/dump.vs`, `mmap/i32` over `rt-addr`): `w0 -151587082 · w8 843141205 · w12 543973988`. The guard compared w12
with 543908452. The Double mark is 0x206c626432415055; its high word 0x206c6264 is 543,973,988 — I converted it by hand
and wrote a wrong number. With the guard failing, every iteration took the old arm, which now boxes two raw reads
(r.bf and a num-double call each): the 1.44.

Fixed: the constant, in both code generators (jit_wasm.vs w5-emit-door-dbl?, wasm/backend.vs d-door-dbl?), checked
against the dump and against `python3 -c 'print(0x206c6264)'`.

**Charged (rule 22):** a second rebuild for this — the two emitter files' harvest, link, land. A number converted by
hand and not checked against the block it describes is this lane's mistake; nothing about it was unforeseeable.

**raw_array's 3 failures are one row, and CP18 fails it too:** a seq taken before a store answers the array as it was
(`int first 1 vec [1 2 3]`, `double rest first 2.0`, `object first 1` on CP18 and R1 alike; the JVM reads the store
through the seq). Not the array's representation: an Object array, untouched, answers the same. Producer, read:
core.vs prog-h-seq-plain takes an array down the vector's chunked arm (rt-lix copies its items). Pinned with its
measurements as `test-xfail/collections/array_seq_live_test.vs` (4 JVM-true rows); `test/vs/raw_array_test.vs` is 85
assertions, 0 failures on the JVM. Its fix is core's seq (what an array's seq is: its class, its chunking, its
liveness), with its own JVM rows — not carried by this build.

## 2026-11-24 7:35 AM ET — F2's FIX PROVEN ON ONE PROBE PAIR: the speed gate 0.87 (0.84 alone) against 1.034; matmul 200 0.49 s against 21 s

Pair R1 as relinked with the corrected mark word (tree e66cec6c4c): builder `635314f72d2f1ec9` · core
`7f4a2bd03cca1617` · kernel leg K1 `6cc7602c7d4de711` (rebuilt for the link, in the probe worktree only: the checkout's
shipped kernel.wasm ad3b0e7f is untouched) · runtime leg cba89232. Harvest of the two emitter files 260 s, 0 E rows ·
byform-link 329 s VALID (17,727,585 B; unresolved callees CLEAN, arm check CLEAN) · byform-land 173 s.

| measure (this box, load 1.0–1.3)         | CP18 (a1e26109)         | R1 (635314f7)           | ratio     |
| ---------------------------------------- | ----------------------- | ----------------------- | --------- |
| THE SPEED GATE, the land's own           | 5.69 s                  | 4.93 s                  | **0.87**  |
| THE SPEED GATE, run again alone          | 5.54 s                  | 4.68 s                  | **0.84**  |
| the branch without the fix (G1, 3:15 AM) | 5.77 s                  | 6.12 s                  | 1.06      |
| matmul 200, three alternating warm runs  | 21.26 · 21.30 · 21.90 s | 0.488 · 0.485 · 0.497 s | **0.023** |

matmul's answer is the same on both (-18.9179166625). Its 44x is THE DOUBLE DOOR on the inner statement; nothing in
the arm names the program (dbg/kern2.vs: the same statement over arrays read out of an Object array, 52 ns an
iteration; with a literal multiplier 38 ns against CP18's 3,399 ns).

Tests on the pair (`vs test`, the pair's builder and core): raw_array PASS (85 assertions) · linear_accumulator PASS ·
line_chunk PASS (184; its one red row was the test's own sum, 16 where the five lines' lengths add to 18 — JVM-checked,
corrected) · pscr_agg PASS · door_tuple PASS. pkt_a2_numbers: walled at its 60 s compile on R1 and on CP18 alike; with a
300 s bound **244 passed, 1 failed on both pairs** — the same count, so not this fix's (which row, not read).

**Banked on the branch:** the fix's records — vs.jit-wasm, vs.wasm.backend, vs.jit.runtime-abi (THE SESSION's
harvest, builder a1e26109) and the program_runtime port (re-encoded, 3,076/3,076 equal). `records.py check`:
**stale 153 · doubled 0** — vs.analyzer 130, vs.core 13, vs.macros 10: the fold lane's unlanded edits, and nothing
else. A landing needs the kernel leg rebuilt (K1) as every pair of this branch does.

**For CP19 (stream 1/5): what is ready and what is not.**

- READY — F2 with its producer fix: the kernel sources (tally.vs, eve_core.vs and the branch's other kernel inputs),
  the program_runtime port, jit_wasm.vs, wasm/backend.vs, jit/runtime_abi.vs, and their records as banked here.
  Commits cdca119aa9, bf35293dce, 23e6dc05e1 (sources) and this one (records).
- NOT READY — the fold lane's analyzer.vs / core.vs / macros.vs edits (and term/hosts/c/mesh.c's fold store removal,
  scripts/mesh-fast): their records are deliberately not banked. Measured on this same pair, which carries them:

| program (v500k fe8c15df, chunk 20,000, `vs mesh`, answers = cfast's be977f024144) | workers | fold-ms on R1                               | CP18                   |
| --------------------------------------------------------------------------------- | ------- | ------------------------------------------- | ---------------------- |
| vanilla_main                                                                      | 4       | 11,719 · 11,947 · 11,279                    | 16–19 (the recognizer) |
| vanilla_main                                                                      | 1       | 12,007                                      | 25 (the recognizer)    |
| twin_rename                                                                       | 4       | 11,641 · 11,921 · 11,837                    | 18 (the recognizer)    |
| twin_rename                                                                       | 1       | 11,517                                      | —                      |
| twin_let                                                                          | 4       | does not compile (rc 75, `X 2 0 1937 quot`) | 3,910–4,359            |
| twin_parse                                                                        | 4       | not run (the job reached its 30-min limit)  | 14,340–17,922          |

With the recognizer deleted, vanilla_main folds on the general path at 23 µs a row — VSv1's measured rate (27–31 µs a
row, 13.5–15.5 s for these rows) and 600x the recognizer's 17 ms. Four workers read the same as one: the fold is
not running in parallel. Landing these three files now would move vanilla_main from 17 ms to 11.7 s. They stay
unlanded until the general path is fast; that is this lane's open work, not CP19's.

### 7:40–8:05 AM ET — the fold lane on pair R1: the general path's 11.7 s is the CUT (11,815 ms), and why; twin_let's compile wall

Both re-derived on the pair (builder 635314f7), not carried from an earlier entry.

**vanilla_main takes arm A' and folds in 11.3–12.0 s, the same at 1 and 4 workers.** Its trace (VS_ROW_TRACE=1
VS_F5_TRACE=1, read from the kept windows — the frozen bash launcher does not forward the lines; vs.main does):
`add-row tier 1` · `text: deferred` · `lines: the file-range of text` · `site: arm A' cuts the chunks from the text's
leaf; lines stays deferred`. Phase by phase (`probes/gen/phase_cost.vs`, one worker, v500k):

| phase                                             | ms         |
| ------------------------------------------------- | ---------- |
| slurp (6,851,896 B)                               | 18         |
| the cut into 25 chunks (prog-h-fold-line-chunks)  | **11,815** |
| one 20,000-line chunk walked (reduce, count only) | 60         |
| the same, each line's length summed               | 68         |
| the same, each line split at `;` (str/split)      | 592        |

The cut is the fold. It runs on the caller before any unit starts, which is why workers do not matter. My 1:15 AM
rewrite of prog-h-line-skip (every operation a num-* row, to make its loop raw) did not reach the program: THE INLINER
copies that loop into its caller, prog-h-line-chunks-of, and a frame is raw only when its WHOLE body holds no
language-intrinsic numeric call (jit_wasm.vs w5-body-rung-frame?). The caller compared with `(< p lim)`. In the linked
vanilla_main, prog-h-line-skip's two bodies are `unreachable` stubs and prog-h-line-chunks-of holds both loops: no i64
instruction, 51 calls (num-add 5, num-long 4, runtime.box-i32 7, r.so / r.sc 5 / 9) — a scope opened and closed and
two tower calls a byte, 1.7 µs a byte. I wrote "the cutter fix is written, unproven" at 1:15 AM; proven wrong here.

Fix (core.vs): prog-h-line-chunks-of's own compare and min are the tower's rows by name (num-lt, num-min, num-long),
as the copied loop's are — one frame, every number a long.

**twin_let does not compile on the pair:** `X 2 0 1937 quot`, exit 75. The let merge this lane extended (a let-bound
`(split-lines T)` used once as partition-all's source) reaches analyzer.vs f6-apar-merge-once's `pj (quot j 2)`, and a
compiler member cannot call `quot` by name (the wall stream 5 fixed in core, 035be6b05a). On CP18 no merge happened
for this program, so the line never ran. Fix: `(bit-shift-right j 1)`; no other by-name numeric callee stands in
analyzer.vs or macros.vs.

**The next relink carries exactly these two** (core.vs prog-h-line-chunks-of; analyzer.vs f6-apar-merge-once), the
kernel and the emitter untouched: harvest of the two files, link, land; then phase_cost and the four programs at 4
workers and 1.

### 8:04–8:13 AM ET — pair R1b (the cut's frame raw, the merge's quot gone): the cut 11,815 ms -> 29 ms; the scoreboard

Tree 70fe596fb4 · builder `d3a2aa402bbfdb71` · core `7f4a2bd03cca1617` · kernel leg 6cc7602c (unchanged). Harvest of
core.vs and analyzer.vs 0 E rows, stale 0 · byform-link 357 s VALID · byform-land 198 s · SPEED-GATE 4.64 s against
5.57 s, **0.83**. `probes/gen/phase_cost.vs`, one worker: slurp 18 ms · **cut 29 ms** (25 chunks; 11,815 before) · a
20,000-line chunk walked 70 ms · its lengths summed 59 ms · each line split at `;` 548 ms.

v500k fe8c15df, chunk 20,000, `vs mesh`, load 1.1–2.6, every answer be977f024144 = cfast's:

| program      | fold-ms, 4 workers       | 1 worker | R1 before this relink | CP18                   | JVM 1.12.0, cold |
| ------------ | ------------------------ | -------- | --------------------- | ---------------------- | ---------------- |
| vanilla_main | 1,649 · 1,788 · 1,572    | 1,850    | 11,279–11,947         | 16–19 (the recognizer) | 468              |
| twin_rename  | 1,816 · 1,745 · 1,639    | 1,876    | 11,641–11,921         | 18 (the recognizer)    | 554              |
| twin_let     | 665 · 720 · 618          | 884      | did not compile       | 3,910–4,359            | 701              |
| twin_parse   | 16,433 · 14,112 · 16,772 | 39,230   | not run               | 14,340–17,922          | 538              |

Read plainly: the general path now folds the vanilla program in 1.6–1.8 s — 3.3 µs a row, eight times VSv1's rate,
3.5 times a cold JVM, and still ~100 times the deleted recognizer's 17 ms. vanilla_main and twin_rename read the same
(names are not matched); twin_let, the same computation with its lines let-bound, is 2.5 times FASTER than vanilla,
and twin_parse 9 times slower: the spelling still decides the speed, so the generality bar is not met. vanilla gains
10 % from four workers, twin_let 25 %, twin_parse 2.4–2.8x: the vanilla units are not running in parallel, or the
time is on the caller. Next measured: the units and the merges apart (`probes/gen/unit_cost.vs`).

### 8:14–8:30 AM ET — where vanilla_main's 1.6 s goes on pair R1b: two producer defects, both in analyzer.vs

Pair R1b (builder `d3a2aa402bbfdb71`, tree 70fe596fb4), v500k fe8c15df, `vs mesh`, load 0.5–1.3.

**The fold's pieces, measured apart.** `probes/gen/unit_cost.vs` (the program's own fns, its site split by hand), 25
chunks of 20,000 lines:

| workers | cut | first unit | 25 units, serial | 25 merges | 25 units, pmap | 25 merges again |
| ------- | --- | ---------- | ---------------- | --------- | -------------- | --------------- |
| 4       | 144 | 28         | 693              | 487       | 283            | 433             |
| 1       | 139 | 44         | 712              | 456       | 729            | 396             |

`probes/gen/site_cost.vs` (new: the same pieces as arm A' emits them, and THE SITE'S ENGINE called by name), ms:

| workers · chunks | slurp | text forced | cut | engine | written `(reduce … (pmap …))` | pmap, all | merges | `merge-with` |
| ---------------- | ----- | ----------- | --- | ------ | ----------------------------- | --------- | ------ | ------------ |
| 4 · 25           | 3     | 115         | 104 | 669    | 700                           | 281       | 502    | 249          |
| 1 · 25           | 3     | 109         | 71  | 975    | 893                           | 658       | 462    | 223          |
| 4 · 1            | 2     | 103         | 95  | 611    | 520                           | 659       | 14     | 8            |

So the pieces sum to ~890 ms at 4 workers (text 115, cut ≤ 104, engine 669) and the program reads 1,572–1,788. The
chunk size does not explain it: vanilla_main's fold-ms at 4 workers with 1 chunk 1,528 · 5 chunks 1,282 · 25 chunks
1,737 · 100 chunks 3,208 (1 worker: 1,686 · 1,742 · 1,814 · 3,467) — ~0.7 s is there with ONE chunk.

**Defect 1 — the split-lines var is forced at the site that exists to never make its lines.** `VS_ROW_TRACE` of
vanilla_main's compile, in order:

    text def text: deferred
    lines def lines: the file-range of text
    site: arm A' cuts the chunks from the text's leaf; lines stays deferred
    force vanilla-1brc/text before a form that may read it
    force vanilla-1brc/lines before a form that may read it

The hook answers nil for the site's root form (it leaves `lines` deferred for arm A'), so the form goes to the walk;
the walk's emission — `(do (def lines__f6cap …) (def text__f6cap …) … (def stats (let […] …)))` — is analyzed at root
scope with rd-busy off, the hook is asked about IT, and it reads names: the emission names `lines` (the raw root
check, the capture, the fallback), so the hook forces it. Every line of the file is made (500,000 strings, ~0.7 s),
then the chunks are cut from the leaf anyway. twin_parse traces the same two forces; twin_let, whose lines are
let-bound (no deferred var), traces none and folds in 639 ms — the 2.5x that read as "the spelling decides" at 8:13.
Fix (analyzer.vs `rd-held-index`, `rd-walk-held`): arm A''s emitter names the lines var it holds deferred; while the
walk's result is analyzed, a form holding that var's raw capture `NAME__f6cap` is not forced for it. A walk result
without the emission is forced as before.

**Defect 2 — THE LINEAR ACCUMULATOR never saw a `reduce-kv` defn.** In the linked vanilla_main,
`vanilla-1brc/merge-stats` is one `vs.core/prog--reduce-kv` call over a closure and `prog-h-lin-assoc / -seal / -asis?`
have no caller. A root form reaches the walk only when a cheap test names one of its heads (`auto-walk-eligible?`:
`auto-walk-has?`, `f1-has?`, `agg-has?`, `f6-c9-has?`), and none names `reduce-kv` — the head F6 LIN was written for.
`linear_accumulator_test`'s reduce-kv rows passed regardless: they pin the answer, which the written form gives too.
I reported LIN as covering the merge; for a `reduce-kv` it never ran. Fix: `f6-c9-has?` reads `(reduce-kv F INIT M)`.

**Also read off the tables, not fixed here:** a deferred text costs 103–115 ms to force where a plain `slurp` of the
same file is 18 ms (phase_cost); core's own `merge-with` — already the lazy transient — still costs 10 ms a 407-entry
merge (24 µs an entry); 25 units through pmap take 281 ms at 4 workers against 658–693 serial (2.4x of 4); twin_parse
(rows and stats as maps, a char loop for the number) has no F5 tier line in its trace — its units run as written,
16.3 s. Next: a function-level profile of one unit and one merge (wasmtime's guest profiler on a one-thread run).

### 10:11–10:30 AM ET — the box restarted; a real profile of the fold; the byte loop's scope a row

The session's worker restarted at 10:11 AM ET (cause: don't know). Nothing was lost: the two analyzer fixes were on
disk and are committed (991636ec9e), the probe pair and its worktree stood.

**A profiler that works here** (`tools/psamp.c`, `ptop.py`, `psamp-run.sh`, e9f6d4aa7c). wasmtime 45's guest profiler
(`--profile=guest`) writes its file only when `_start` returns: a module ending through `proc_exit`, or cut by
`-W timeout`, leaves none (two 12-line WAT modules, measured), and every VS program ends through `proc_exit`. psamp
stops the main thread by ptrace every 300 µs, walks the rbp chain (compiled wasm keeps frames) and resolves through
`--profile=perfmap`'s map; the kernel's functions carry no name in a linked program, so they are named by matching
bodies against `kernel.wasm` in the order of `kernel.wat` (895 of the 1,458 functions below the first named one).

**vanilla_main, one thread, pair R1b** (builder d3a2aa40, v500k, fold-ms 2,852 under the sampler against 1,850
plain; 4,910 samples in compiled wasm):

| where                                                        | samples | share |
| ------------------------------------------------------------ | ------- | ----- |
| the units — under `vanilla-1brc/parse-line__bloop1`          | 1,329   | 27 %  |
| the merges — under `vanilla-1brc/merge-stats`                | 1,022   | 21 %  |
| SHA-256 anywhere (`sha_compress` self 1,015 + `read_be32`)   | 1,255   | 26 %  |
| the rest: the forced lines, the text's stores, format, start | ~2,500  | ~50 % |

- **A unit's time is the scope, not the parse.** Under the byte loop its own code is 12.2 % of the samples; the rest
  is what a scope opened and closed EVERY ROW costs — `tl_desc` 11.4 %, `ks_load32` 8.6 %, `tally_scope_close` and
  `_toss` 8.7 %, `tl_page_of_desc`, `region_in_foreign_run`, `page_of`, `bitmap_free_in_page_plain`, `r.so`. The row
  calls `vs.ThreadUnsafePscr/probe` (and, on a miss, `bw-view` and tier 1's helper); the emitter opens a scope an
  iteration for a loop holding any call it cannot prove allocation-free, and probe's operands and answer are boxed
  Longs. So the "1.4 µs a row" was ~0.17 µs of work and ~1.2 µs of bookkeeping.
- **SHA-256 is a quarter of the run.** Its callers: the merges' persistent assocs (22 % of the SHA samples), the two
  `alter-var-root` forces (15 %: the 6.85 MB text and the 500,000-line vector stored as var roots), the rest the
  values sealed on their way into maps and vars.

**Fix written for the unit, not built (8af6d38696, macros.vs):** THE INLINE PROBE — the key's hash, the table walk
and the byte compare as raw code over the table's memory, so a row whose key is already in its chunk's table calls
nothing; the byte loop is two loops, the inner over the rows that hit, the outer once a row the inner stops at (the
kernel-probe row as before). A slot is answered only on equal bytes, so a wrong hash can only miss.
`test/vs/byte_loop_keys_test.vs` (plain Clojure, JVM 1.12.0: 36 assertions, 0 failures) holds the keys that lookup
could get wrong. Expected, from the profile: a unit's 28 ms toward 4–6 ms.

**Charged:** one relink start lost 15 s to my own wrong argument (`P8_HARVEST` takes names under `src/vs`; I passed
`src/vs/analyzer.vs`); two profile runs lost to the guest profiler's silence before I tested it on a tiny module.

### 10:18–10:38 AM ET — pair R1c (the two analyzer fixes): vanilla_main 1,572–1,788 ms -> 555–637 ms at 4 workers

Tree 991636ec9e · builder `cdacfd502aad9537` · core `9de0605374856676` · kernel leg 6cc7602c (unchanged). Harvest of
analyzer.vs 232 s, 0 E rows, stale 0 · byform-link 348 s VALID · byform-land 187 s · SPEED-GATE 5.74 s against 6.27 s,
**0.92**.

**What the compile decided** (`tools/site-witness.sh`, VS_ROW_TRACE / VS_RUNG=why):

    text def text: deferred
    lines def lines: the file-range of text
    site: arm A' cuts the chunks from the text's leaf; lines stays deferred
    site emission: lines stays deferred (arm A' reads its root raw and forces it before its fallback)
    force vanilla-1brc/text before a form that may read it
    LIN: reduce-kv's accumulator m is written in place
    SCOPE-OPEN fn/6 loop first-impure=call:vs.ThreadUnsafePscr/probe        (31 lines)

No `force …/lines`. LIN reads merge-stats. The last line is the emitter saying what the 10:11 profile showed: the
byte loop opens a scope a row because of `probe`.

**vanilla_main, v500k fe8c15df, chunk 20,000, `vs mesh`, load 1.3–1.8, every answer be977f024144 = cfast's:**

| workers | R1c fold-ms           | R1b                   |
| ------- | --------------------- | --------------------- |
| 4       | 585 · 609 · 637 · 555 | 1,649 · 1,788 · 1,572 |
| 1       | 1,072                 | 1,850                 |

**The pieces on R1c** (`probes/gen/site_cost.vs`), ms:

| workers | text forced | cut | engine | written | pmap, all | merges | `merge-with` |
| ------- | ----------- | --- | ------ | ------- | --------- | ------ | ------------ |
| 4       | 123         | 92  | 422    | 417     | 297       | 225    | 233          |
| 1       | 110         | 91  | 843    | 820     | 749       | 260    | 278          |

The merges fell from 462–502 ms to 225–260 (LIN, as core's own merge-with) — still 9 ms a 407-entry merge. The
units are unchanged (297 ms through pmap at 4 workers, 749 at 1): that is the scope a row, fixed in 8af6d38696, not
in this pair. The text still costs 110–123 ms to force: fixed in 196da740dd, not in this pair.

**Tests on R1c: not run.** My measure script handed `vs test` absolute paths; it takes a path under the tree, and
said `no .vs test file matched` six times in 12 s. They run on the next pair, whose tree holds the new files.

### 10:39–10:52 AM ET — the inline probe gated on the fast path before any relink: right answers, the wrong shape

R1c's profile first (one thread, `tools/psamp.c`, 2,594 samples in compiled wasm, fold-ms 1,404 under the sampler):
the units 54 % · the merges 15 % · the text's `alter-var-root` 8 % · the cut 2 % · SHA-256 anywhere 15 %.

Then the inline probe, checked BY HAND on R1c instead of by a relink (rule 22). Each check is a `.vs` program that
holds the text the macro would emit, written out, against the kernel's own rows over a real table:

| check                              | what it showed                                                                  |
| ---------------------------------- | ------------------------------------------------------------------------------- |
| `probes/gen/probe_inline_check.vs` | 6,047 key windows, half inserted: the hand text and `probe` agree on 6,047      |
| the same, `VS_RUNG=why`            | `SCOPE-OPEN fn/3 loop first-impure=boxed-arm:mmap/i32` — as I wrote it, NOT raw |
| each loop as its own defn          | no SCOPE-OPEN                                                                   |
| one frame, four variants           | as written: scope · no key guard: scope · hash alone: clean · **walk with       |
|                                    | every test inline, no binding in the loop, a long local for -1: clean**         |
| the whole byte loop by hand, v500k | 500,000 rows, 407 handed back (the first row of each station), map = the        |
|                                    | generic fold's; 1,200 ms — slower than the kernel probe's loop, not faster      |

So the text I committed in 8af6d38696 would have built, answered right, and opened a scope a row all the same. Two
things the emitter does that I did not know, read off jit_wasm.vs after the checks named them:

1. A let binding whose slot another binding of a different valtype shares is DEMOTED to a box (w5-demote-type), and a
   memory read over a boxed operand is not raw. Bindings inside the walk's loop (`c`, `s`, `hit`) did that.
2. An `if` with integer literals in both arms, BOUND to a local, is typed a language int, not a rung long; arithmetic
   over it falls to the boxed rows. My hand-written parse had one (`vneg (if (= b 45) 1 0)`); it is the likely cause
   of the 1,200 ms and is being re-run without it. The macro's own row never binds one (its ifs are control flow).

macros.vs now emits the clean shape (uncommitted until the whole loop reads clean and fast by hand). Also seen: a
frame this deep compiles slowly — the hand-written byte loop alone took 95 s to compile. A fold program's compile
already spends 58 s in its generated byte loop on R1b; that is a cost every `vs run` of such a program pays, named
here, not yet measured apart.

### 10:53–10:58 AM ET — the byte loop by hand in the FLAT shape: 500,000 rows in 88 ms on one thread

(10:53 AM ET: the operator asked what the deleted recogniser matched. Answered from `ef6a635bba^:src/vs/analyzer.vs`:
six exact shapes — the fold line over a top-level slurp / split-lines pair, the chunk fn, the line parser, the tenths
parser, the `[min sum max count]` step seeded `[t t t 1]`, the reduce-kv merge — and a byte scanner carried as text.)

The whole byte loop written by hand over v500k against one scratch table, one thread, pair R1c, each compiled under
`VS_RUNG=why` (scratch programs `/home/user/w/pc/pc5.vs … pc8.vs`; the lookup's text is
`probes/gen/probe_inline_check.vs`'s):

| the lookup's shape in the row                                                                     | the frame's why line               | 500,000 rows   |
| ------------------------------------------------------------------------------------------------- | ---------------------------------- | -------------- |
| the slot bound to an `if` over a `let` over the walk                                              | `SCOPE-OPEN … call:vs.core/num-lt` | 1,200–1,339 ms |
| the same inside the two-loop defn (outer loop, kernel-probe row)                                  | the same, two loops                | 1,121 ms       |
| **flat: hash, h32, tag, slot each bound directly, slot = the walk loop, the key guard inside it** | none                               | **88 ms**      |

Every run: 407 rows handed back (the first of each station), 407 stations, 500,000 rows, the map equal to the
generic fold's. Each construct alone, in a small defn, reads clean (the if-valued line end, the `;` scan answering a
long local for none, the tenths loop, a let in test position): what breaks is one big frame in which a binding the
emitter cannot class shares its typing with the rest — a `let` is a raw value only when the WHOLE let is pure
(w5-rung-let-mt), so the slot bound through if / let fell to a box and took the row's compares with it.

88 ms is 176 ns a row against ~1.4 µs through the kernel probe (693–749 ms for the same rows on R1c). macros.vs now
emits the flat shape (-wc-probe-binds). The last gate before the relink — the two-loop defn with the flat lookup —
is running.

**10:58 AM ET — the last gate:** the two-loop defn (the inner loop over the rows that hit, the outer once a handed
row with the kernel-probe row and the helper inside) with the flat lookup, by hand, v500k, one thread: **75 ms**,
every row taken inside the defn, the map equal to the generic fold's. Its one why line is the outer loop's (it holds
the kernel-probe row; it runs 407 times). The relink R1d carries: macros.vs THE INLINE PROBE (flat) and the
two-loop byte loop; analyzer.vs + core.vs the text unforced and unsealed at the site (196da740dd). Expected: a
unit's 28 ms toward 4; the fold's 555–637 ms at 4 workers toward ~350, the merges (225 ms) then the largest piece.

### 10:58–11:02 AM ET — relink R1d started; the merge through the table committed unproven; the operator's second question

- R1d: `/home/user/w/r1d.sh 749a23348a R1d` — harvest of analyzer.vs, core.vs, macros.vs at 749a23348a (the flat
  inline probe + the unsealed text), link, land, then witness / vanilla / the three twins / site_cost / tests /
  profile. Started 10:58:20 AM ET.
- 1d364c2cf3 (UNPROVEN, the relink after R1d): the fold site's merge through one scratch table — program_runtime.vs
  `pscr_absorb` made safe to call (it was never called by an emitted program: clean refusals, Long checks, no trap on
  overflow), core.vs `prog-h-fold-site-m`, macros.vs `f6-merge-open-form`, analyzer.vs `f6-direct-engine` under the
  merge's own identity check; `test/vs/fold_merge_table_test.vs` (JVM: 50 assertions, 0 failures).
- The operator asked (11:00 AM ET) whether each of the six matched pieces gets its own optimisation. Answered: in the
  deleted recogniser none did (six checks, one hand-written replacement). In the general path there are four
  mechanisms — the fold line and its chunking (byte ranges, no line made), the row's parse compiled over bytes (the
  line parser and the number parser together, by the string operations they use), the per-row step into a table of
  raw fields, the merge (written in place; next, through one table). Said plainly: the step and the table merge still
  read a FAMILY of shapes (a map of key -> vector of numbers, six combiners), and a program outside it — twin_parse:
  maps, a char loop — gets none of it and still takes 16 s.

### 11:07–11:09 AM ET — R1d's link refused a record of mine; fixed at its source; charged

R1d's harvest passed (analyzer.vs, core.vs, macros.vs: 544 s, 0 E rows, stale 0) and the link's first step stopped:

    RECORDS-LINKSTREAM-STALE clo-598455a52ce57f93 (span matches no form of the current source)
    linkstream: 1 stale records — re-mint their files before linking

The record is a closure of `src/vs/core.vs` whose one leaf is `wasi/close`, written by this harvest under
`records/_/` with NO span line (every other record there has one). It is the `(finally (wasi/close fd))` of
`fr-materialise-text`: 196da740dd made `prog-h-fold-line-chunks` call `fr-materialise-text` itself, THE INLINER
copied that body into the caller, and the harvest wrote the copied closure as a record of its own without a source
span. Before, the caller reached that read through `materialise-text!`, one defn further, and always linked.

Fix (core.vs, 543a9020ac): the private read is a defn of its own, `deferred-text-private`, beside
`materialise-text!` and of its shape. The probe worktree builds from fe09ace7f2 (749a23348a + that one change; the
branch tip also holds the table merge, which this relink must not carry), core.vs harvested again, the stale record
removed.

**Charged to me:** 9 minutes — a 544 s harvest whose link could not run, for a change I did not gate (the text
change went into the build on reading alone; the inline probe, gated by hand, did not fail). NAMED, NOT FIXED: the
harvest writing a span-less record for a closure inlined from another form — it should either carry the callee
form's span or refuse at the harvest, where it costs seconds, not at the link.

### 11:10–11:13 AM ET — R1d's second start failed the same way; my first reading of the cause was wrong; the change is taken back

The second start (core.vs alone harvested, 34 s, 0 E rows, stale 0) stopped at the same step with TWO records:

    RECORDS-LINKSTREAM-STALE clo-1a5d0dd7e32281b0 (span matches no form of the current source)
    RECORDS-LINKSTREAM-STALE clo-598455a52ce57f93 (span matches no form of the current source)

The harvest's own log had said it: `RECORDS-CHANGED vs.core/prog-h-fold-line-chunks · vs.core/deferred-text-private ·
clo-1a5d0dd7e32281b0 · clo-598455a52ce57f93`. The two closures belong to forms I did not edit — the `*-shape` defs'
test (leaves rt-struct-shape, values-equal) and `fr-materialise-text` / `file-range-of`'s `(finally (wasi/close fd))`
— and the committed tree holds no `records/_` entry for either. The harvested form frames them again (it reaches
their forms' bodies) and the harvest files what it framed under `records/_/<cid>` with no span, `order 1000000`.
At 11:09 I wrote that a hop defn "of materialise-text!'s shape, which always linked" would cure it. That was an
inference from a form minted whole, not harvested; the hop moved the framing and added a second closure.

**Taken back** (branch 4th commit after 749a23348a; probe worktree 14b2d1d6c3 = 749a23348a's analyzer.vs and
macros.vs with R1c's core.vs): `prog-h-fold-line-chunks` calls `materialise-text!` as on R1c. What R1d still carries
of that change is the analyzer's half — the hook no longer forces the text at the site, one sealed store of the
file's string instead of two.

**Charged to me:** the second start's 5 minutes, on top of the first's 9, and a wrong cause written into a commit
message (543a9020ac) and this log at 11:09 — corrected here. The rule I broke is this file's own: a defect is
re-derived before it is fixed; I fixed the first from one log line.
**NAMED, NOT FIXED (toolchain):** a harvested form that frames a closure another form holds gets a span-less
record, caught only at the link. Until it is fixed, the text's seal (one SHA-256 of the file) stays in the fold.

## Nov 24, 1:05–3:20 PM ET — CP19 PAIR LANDED, NOT VALIDATED: steps 1–5 handed off (they need load ≤ 8)

Branch `cp19`, source commit 9c24ffcd3a (CP19 item 3's closure edit: StrictMath.vs and Math.vs back in
toolchain/eve-closure.txt, 130 sources). This commit banks the nine landed files and kernel.wasm only: **no eve records
are in it** — the closure names Math/StrictMath and `records/` holds no java.lang.Math or StrictMath record until step 2
below runs. Box: 4 cores, shared by other agents, load 13–27 throughout.

**Disk.** The first speed gate's "cannot compile" was the root filesystem full (244 KB available; 69 GB used of 252 GB
by the box's worktrees, the mount's reservation holding the rest), not a pair defect — this landing's own work dirs were
under 200 MB. Free space came back to ~830 MB with nothing deleted by me, then 12 GB after the coordinator freed
finished worktrees (9.1 GB at 3:20 PM ET).

**The landing.** Kernel rebuilt: kernel.wasm `6cc7602c7d4de711`; runtime.wasm `cba89232` unchanged. byform-link: the
template from records 1,877,144 B sha 52a0fe31406c0dd2 in 368 s (01:05:14 PM ET), pairlink 221 s, done 01:15:47 PM ET.
byform-land (re-run over the same link, 1:25:18–1:34:29 PM ET, 9 m 11 s, load 17.8 → 14.6):
builder `cdacfd502aad9537` 17,738,301 B (6,861 members, imports wasi 22), core `9de0605374856676` 3,297,032 B (7,508
functions, 4,183 rows); SYMTAB-VERIFY OK both; `SPEED-GATE: new cdacfd502aad9537 16.86 s · previous a1e26109de831770
18.75 s · ratio 0.90 (tolerance 1.034) -> PASS`; prime images 106.9 s / 19.1 s, attach-sourcemap tool 158.0 s. The nine
files copied into src/vs/kernel/wasm/ (the two .vimg are untracked); `check-unresolved-callees`: sites 1,086 · names 48
· allowed 1,086 · stale 0 → CLEAN (95 s), `.unresolved-callees` unchanged.

**Named tests (`bin/vs test`, one at a time, 1:42–2:11 PM ET, the default 60 s wall).** 19 PASS: fold_site 32 s,
d2_stream_alloc 419 s, reduced_tag_tally 77 s, retire_class15_proof 36 s, aget_inline 23 s, tatwd_u2_kernel_rows 42 s,
tatwd_u3_view 70 s, auto_par_scan 51 s, reduce_range_long 27 s, nested_anon_fn 22 s, small_vector_tuple 48 s,
door_tuple 37 s, with_redefs_reaches_callers 23 s, qualified_macro_heads 24 s, linear_accumulator 46 s, line_chunk 38 s,
declared_rest_call 25 s, b1_binary 31 s, b1_text_utf16 41 s (load 16–24). small_vector_tuple and door_tuple were red on
CP18 (door_tuple 38/4) and are green. 9 WALLED their 60 s compile (load 16–21): splice_real_site, fold_par, bit_door,
tatwd_d3_bars, analyzer_nonascii_name, pscr_agg, raw_array, native_reduce, byte_row.

**The 9 walls re-derived** (`VS_TEST_TIMEOUT=600` — a measurement; the 60 s verdict stands, the wall is not raised;
2:17–2:44 PM ET; wall = compile + run): byte_row PASS 248 s (load 22.3 → 21.7), splice_real_site PASS 195 s (21.7 →
14.7), fold_par PASS 396 s (14.7 → 16.1), bit_door PASS 119 s (16.1 → 14.4), tatwd_d3_bars **FAIL 75/1** 120 s (14.4 →
13.0), analyzer_nonascii_name PASS 141 s (13.0 → 20.7), pscr_agg PASS 101 s (20.7 → 18.2; 166/1 on CP18), raw_array
PASS 183 s (18.2), native_reduce PASS 129 s (18.1). **byte_row's compile alone (`bin/vs compile`): 276 s at load 21.6 →
22.3, against its 60 s wall.** Eight of the nine are load walls; four of them (splice_real_site, fold_par, bit_door,
tatwd_d3_bars) passed at 60 s on CP18 at load 1–2.

**tatwd_d3_bars 75/1 — PRE-EXISTING (coordinator's ruling; probe pair 8 read 75/1, CP18 73/3, no pair has read 76/76).**
The row: `a-view-mapcat-stops-at-the-quota`, `(is (< a (* 1024 1024)))` (test/vs/tatwd_d3_bars_test.vs:136); its
producer core.vs `prog-h-xv-resume` (core.vs:7752; its record records/vs.core/prog-h-xv-resume is in the tree — not a
phantom). Bytes for the first output of `(sequence (mapcat (fn [_] (range n))) [1 2 3])`, probe cp8/cp19-d3q.vs, fresh
`bin/vs run` (allocation counts are load-independent):

    n          bytes        (bar 1,048,576 B; CP17 59,165,408 B)
    1,000      47,136
    10,000     133,232
    100,000    4,822,960    (first run)
    100,000    2,713,008    (second run)

The bytes grow with n: the quota does not stop the inner expansion. Its fix is a CP20 unit (the coordinator's).

**Does the dev image ship with the pair? No.** procedure.md §3's copy step is the nine files; §1: the dev image is the
`:redef` link of the landing's records, "made once per landing and shared by every lane on the box, never per change.
The shipped pair stays `:direct`." scripts/vs-wasm-leg's macro_image takes `<pair dir>/valuescript-dev.wasm` only "when
a landing ships it" (no procedure step does), else links one per box into
`~/.cache/vs-hosts/dev-image/<pair sha16>-<HEAD:records sha16>/`. Committing records changes HEAD:records, so the next
compile on the box links a fresh one.

**Step 1 — the dev image: KILLED at 2x its price, diagnosed, not re-run.** cp8/cp19-devimg.sh (vs-wasm-leg's
macro_image_link by hand), key `cdacfd502aad9537-5f3a742172b3213c`, 2:54:09 PM ET, load 19.2: linkstream rc 0 31 s
(13 runs, 6,962 definitions, 7,499 modules, all.rec 2,114,983 B); preflight bytes layer EQUAL; KERNEL_KEYSTREAM=1
kernel 6cc7602c; the template built 1,877,144 B sha 52a0fe31406c0dd2 in **905 s**; `STOP link-redef: ran 1048s, past 2x
its ledger price (524 s)` at 3:12:08 PM ET, load 22.8. Diagnosis: the SAME template, byte for byte, as this landing's
`:direct` link built at 01:05 PM ET in 368 s — 2.46x the wall for identical inputs and output. The difference is the
box: load 24–27 on 4 cores right after (another agent's probe link `wasmtime compile` at /home/user/w/bnB-probe,
agent-a8007bbb's windowed compiles, a vs-session run, a clj-kondo commit; earlier another eve-mint at
/home/user/w/bn-evemint). Contention, not a defect; the guard did its job.

**HANDOFF — steps 1–5, on THIS pair (no relink), one heavy job at a time, at load ≤ 8:**

1. `bash specs/fold-fix/cohost-parfuse/cp8/cp19-devimg.sh` — the dev image (link-redef row 524 s; the guard kills at
   1,048 s). Its key moves with HEAD:records: run it before any records commit, as step 2 expects.
2. `bash specs/fold-fix/cohost-parfuse/cp8/cp19-eve.sh <work>` — `toolchain/eve-mint toolchain/eve-closure.txt records`
   (130 sources, family replaced, `library`) on that image; `records.py check` stale 0 · doubled 0; `served-stream
   records` → eve.vsrb; the bundle installed alone (`inst` + `quit`, vs-embed `--exec-load abi … session lazy macros`),
   counting L rows, `ran-trapped` and E rows. Bar: 0 ran-trapped, 0 E. Commit the eve records with its receipts.
3. test-hosts/session/rest_flavor.vs 40/40 on that image. Its host is `vs-aot --host --inherit-env --dir /::/
   rest_flavor.wasm <vs-embed> <dev image> <work> [<bundle.vsrb>]`; `vs-aot` is NOT built on this worktree
   (spike/chicory-selfhost/aot/out holds only build and builder-ab): `cc -o out/build build.c && out/build` there
   first (an earlier build on this box: 26.7 s). vs-term's bridge serves net/fetch/timer only, not `:proc`.
4. The quick smoke (`bash bench/geomean/quick-smoke.sh cp19`, compared with bench/geomean/quick-compare.py).
5. Vanilla: `bin/vs mesh specs/fold-fix/probes/vanilla_main.vs --workers {1,4} -- <v500k> 20000 phases`, 1 worker = 4
   workers = cfast. CP18's v500k (answer hash 9259dd6c5f124c92) is NOT on this box; the box's file (500,000 rows,
   6,853,100 B, in the landing agent's scratchpad cp19/data/) has cfast answer hash aa07311aaafc1e75 (cfast 23 ms, 4
   workers). Without it, `node bench/1brc/generate.js --rows 500000` makes a new (unseeded) file and cfast answers it.

A red from steps 2–5 is re-derived and reported, not committed over. The other drivers: cp8/cp19-named.sh (the 28),
cp8/cp19-rewall.sh (the 600 s re-derivation).

**CP20's list:** tatwd_d3_bars' quota unit (prog-h-xv-resume lets the inner expansion grow with n, the table above); the
eve re-vendor 8e46085 (re-apply 133dc5382e; closure edits per the 4:10 AM ET entry; family re-minted); vs.wasm.encode's
two ops (wasm/global-set, wasm/atomic-rmw-sub in src/vs/wasm/encode.vs, then records/vs.kernel.wasm.mesh by
kernel-records); the session pin-leak patch (session-trip-unpin.patch, 1b6cfea142, reviewed against rule 12 first); the
symbol class; the fold lane's handoff/ patches.

## Nov 24–25, 5:46 PM–7:07 PM ET — CP19 steps 1–5 on a fresh box: 1, 3 (no bundle) and 5 green; step 2 RED; step 4 no verdict

Branch `cp19` (from 69edad06a2), a fresh container: wasmtime 45.0.1 into ~/.local/bin, npm wabt 1.0.39 into
~/.local/opt/wabt-1.0.39/bin (where the drivers look); the drivers' tree is now `$T` (a5115715f3; the landing agent's
worktree is not on this box). Load 0.3–1.5 throughout.

1. **Dev image — GREEN.** cp19-devimg.sh, key `cdacfd502aad9537-5f3a742172b3213c` (HEAD:records unchanged):
   byform-link (redef) 626 s at load 1.4 (row 524 s, guard 1,048 s); byform VALID 18,209,550 B sha 93200f8f7e15b963;
   UNRESOLVED-CALLEES sites 1,086 names 48 stale 0 CLEAN; ARM-CHECK sites 19,473 unserved 9 CLEAN.
2. **Eve mint — RED, not committed over.** cp19-eve.sh: vs-embed built (--if-stale, libwasmtime 7a4f3bfb53620dea);
   eve-mint 130 sources, 3,581 requests, 3,400 s at load ~1: session rc 0, V 3,793, **E 1**, `eve-mint: REFUSED`:
   `E 2517 4037 5 … java.lang.IllegalArgumentException "No matching method wU8 found taking 1 args for class
   eve.flat-io.Buf"` — request 2517 = the load of vendor/eve/src/eve/flat/chunk.cljc form 7, `(defn- off-at ^long [b
   ^long i wide?] (if wide? (fio/u32 b i) (fio/u16 b i)))`, which calls no wU8 (IBuf, a definterface under :clj,
   flat_io.cljc:256). Fresh image, fresh vs-embed, fresh mint dir: not stale state. The tree holds older eve.flat.chunk
   records (1e32a56c90); the only 0-trap install under the `library` posture covered eve 1–75 and chunk.cljc is source
   111 — whether CP19 or the posture is the cause is NOT isolated. No records check, bundle or install count followed.
3. **rest_flavor — 38/38 without a bundle** (99 s): `HOST-TEST: session checks=38 pass=38 fail=0`; the two missing
   checks are the `installed` scenario, which runs only with step 2's bundle.
4. **Quick smoke — NO VERDICT.** Four sittings on this box swing by multiples (the compile cache dominates the wall):
   first CP19 162 s (x514.84) vs CP18 70 s (x192.64); CP19 again 0.121 of that; both with VS_COMPILE_CACHE=0 back to
   back (7:05 PM ET): delta **0.614**, nqueen 1.76, sudoku 1.19, bedcov 1.07, matmul 0.06; every answer True (bench/quick/
   runs-quick-{cp18,cp19,cp19b,cp18nc,cp19nc}-2026-11-25.json). nqueen and sudoku want alternating rounds.
5. **Vanilla — GREEN.** A new 500,000-row file (generate.js, unseeded, 6,850,410 B): cfast (4 workers, 8 ms) answer
   hash 1c60cbb677b4f5d6; `bin/vs mesh specs/fold-fix/probes/vanilla_main.vs --workers 1` 88 s and `--workers 4`:
   both 1c60cbb677b4f5d6 — 1w = 4w = cfast.

Not merged into claude/zealous-lamport-t99phl: step 2 is red. Open: step 2's root cause (who: this lane or CP20's eve
re-vendor); step 3's two `installed` checks wait on it; step 4's rounds. CP20 (d3-quota 271d44773f) not started.

## Nov 24, 7:25 PM ET — step 2's red re-derived: THE SESSION never ran the deftype's class registration. CP19 re-landing, CHANGE LIST FROZEN (rule 22)

**Corrections to the entry above.** (1) Request 2517 is chunk.cljc's form f0008 (0-based), `(def ^:private MAGIC (let
[w (fio/buf 4)] (fio/buf-u8 w 0xEE) …))`, not form 7 `off-at`. The discriminator is the request's own payload,
`load 2517 21\ne111_f0008_chunk.cljc`. MAGIC is a value def, so THE SESSION loads it and its init runs `fio/buf-u8` →
`(.wU8 ^IBuf w v)` at load. (2) That entry's header date is Nov 24, not Nov 24–25 (the clock read 7:21 PM ET Nov 24
when this entry began).

**Re-derivation.** Tree cp19 fcc45ec035. Step 1's dev image `cdacfd502aad9537-5f3a742172b3213c`. THE SESSION run as
eve-mint runs it (vs-embed `--exec-load abi … session lazy macros library`), on a fresh work dir. The repro is a
six-form file:

- `(ns repro.ibuf)`
- `(definterface IB (wU8 [^long v]))`
- `(deftype B [^:unsynchronized-mutable p] IB (wU8 [_ v] (set! p (+ p v)) p))`
- `(defn b-u8 [w v] (.wU8 ^IB w v))`
- `(def X (let [b (B. 1)] (b-u8 b 5)))`
- `(println "X =" X)`

Results:

- `bin/vs run` on cp19's shipped pair prints `X = 6` (66 s).
- THE SESSION loads `src/vs/interop.vs` and `src/java/lang/Object.vs` first (the closure's order), then the repro. X's def
  gives `E … java.lang.IllegalArgumentException "No matching method wU8 found taking 1 args for class repro.ibuf.B"`.
  That is the red's exact shape.
- A probe value def after the deftype found `(vs.interop/class-info "repro.ibuf.B")` nil. `java.lang.Object`'s info
  was present and `vs.interop/registry` was an atom, so B's class never registered.
- Without interop.vs loaded first, calls into vs.interop throw their own name (`vs.interop/invoke`,
  `vs.interop/class-info`). That is a probe artifact, not this red.

**Producer.**

- A deftype expands to a top-level `(vs.interop/register-class! "<ns>.<T>" {…})` (macros.vs:9190).
- THE SESSION asks `ses-load-now?` of each spliced form. On cp19 the non-core arm returns false (`(not core?) false`),
  so the registration is emitted and never run.
- `6806cb818d` on binary-finish adds `ses-class-decl?`, which loads that arm.

**CHANGE LIST, FROZEN (one rebuild).**

1. `src/vs/analyzer.vs`: 6806cb818d's hunk, applied clean. It adds the new `ses-class-decl?` and changes
   `ses-load-now?` to `(not core?) (ses-class-decl? hs hn)`. Its dependencies (`nsc-registered`, `nsc-resolve-alias`,
   `prog-h-load-ns`) are in cp19.
2. `toolchain/eve-closure.txt`: add `src/java/lang/System.vs` after Callable.vs (131 sources). 6806cb818d's other
   closure line, ConcurrentHashMap.vs, comes from af1732d02e, which cp19 lacks, so it is not carried.
3. Records: harvested on cp19's shipped builder `cdacfd502aad9537` with `session-start.py harvest
   src/vs/analyzer.vs=src/vs/analyzer.vs`, 0 E rows; records.py check stale 0 · doubled 0. 6806cb818d's own 371 record
   files are not carried: they belong to binary-finish's tree, whose analyzer.vs is about 1,000 lines longer.
4. Commit the sources, the records and this entry.
5. The landing over that commit: land-cp18.sh's `link`, `landbuild` and `install` phases, with `T` made overridable.
   They run linkstream, byform-link, byform-land (its SPEED-GATE against cdacfd50), the nine files and
   check-unresolved-callees. No kernel source changed, so there is no kernel-rebuild.
6. Steps 1–5 on the new pair:
   - step 1: the dev image;
   - step 2: eve-mint (131 sources, family replaced) and install at 0 traps;
   - step 3: rest_flavor 40/40 with the bundle;
   - step 4: the smoke, with alternating rounds of nqueen and sudoku (CP18 against the new pair, `VS_COMPILE_CACHE=0`)
     and matmul re-confirmed;
   - step 5: vanilla 1w = 4w = cfast.

The first CP19 pair (69edad06a2, builder `cdacfd502aad9537`) is superseded once item 5 installs.

## Nov 24, 9:23 PM ET — CP19's second rebuild: `ses-type-decl?`. CHANGE LIST (one hunk), and the pair it landed

**Why a second rebuild.** The first rebuild (`edefaa8e47`, `6806cb818d`'s `ses-class-decl?`, pair `d225b5aaff7eced4`)
did not clear step 2. Its eve mint gave `session rc 0 · 3656 s · V 3811 · E 1`, the same wU8 red at
`e112_f0008_chunk.cljc` (8:03–9:04 PM ET, load 1.0). The six-form repro on its dev image still found
`(vs.interop/class-info "repro.ibuf.B")` nil.

**The producer.** A deftype with a Java block is not a macro. The analyzer rewrites it to `(do <deftype>
(vs.interop/register-class! …))` inside its own analysis (`java-deftype-form`, analyzer.vs:13200). `ses-load-now?` sees
only the reader form `(deftype …)`, a core head with no load arm, so `ses-class-decl?` never meets the registration.
`ses-class-decl?` covers the class files' explicit top-level calls only.

**CHANGE LIST (one hunk), `82043951de`.** `src/vs/analyzer.vs`:

- a new `ses-type-decl?`, which uses the analyzer's own tests (`java-type-part form 3 ns 3`, or the CLJS host-block test);
- `ses-load-now?` gains the arm `(= hn "deftype") (ses-type-decl? form)`.

Nothing else changed. A defrecord's expansion is its deftype, asked in its turn.

**Records.** `session-start.py harvest src/vs/analyzer.vs` on `d225b5aa`, 9:04–9:08 PM ET at load 0.9–1.1:

- RECORDS-WRITE units 1112 · records changed 2 · diverged 0;
- RECORDS-CHECK stale 0 · doubled 0;
- commit `bb9f12adca`.

**The landing (`land-cp18.sh` link, landbuild, install).**

- linkstream 4 s.
- byform-link 310 s, VALID 17,744,704 B; unresolved callees CLEAN.
- byform-land, first gate: SPEED-GATE STOP at ratio 1.06 (new 5.00 / 4.47 / 4.49 s against previous 4.36 / 4.20 / 4.63 s,
  load 1.3).
- That stop was noise. The two probe modules differ only in three `i32.const` values set once in `_start`
  (1056→1057, 1078→1079, 1079→1080: the builder's one extra definition), not in the timed hashing loop.
- byform-land re-run over the same link (CP19's first landing did the same): SPEED-GATE new 4.61 s · previous 4.68 s ·
  ratio 0.99 → PASS. SYMTAB-VERIFY OK on both.
- Installed: builder `57a116925c9a1b71`, core `f2e2d4dbcc755431`, commit `1b25e90efa`. Kernel and runtime unchanged.

**Order, owned here.** The coordinator's 9:11 PM reply asked for the repro to load X on a probe image carrying the
harvested analyzer *before* link, land and install. The relink had started at 9:08 PM, before that reply was read, so the
pair landed first. The proof is now this pair's dev image plus the six-form repro. If X does not load there, `57a11692` is
superseded like `d225b5aa`.

**Superseded:** `d225b5aaff7eced4` (`728249af92`).

## Nov 25, 2:22 AM ET — CP19 VALIDATED on pair `ae80684997551e97`: steps 1–5 green, eve and universe minted (stale 0), museum baseline

**The pair.** Builder `ae80684997551e97`, core `f2e2d4dbcc755431` (`ff07b47ef8`), on `claude/modest-franklin-h788yi`.

- It supersedes `57a116925c9a1b71` (`1b25e90efa`), `d225b5aaff7eced4` (`728249af92`) and the first CP19 pair,
  `cdacfd502aad9537` (`69edad06a2`).
- Kernel `6cc7602c7d4de711` and runtime `cba89232d69736b6` are unchanged throughout.

**Step 2's red: three producer fixes, three rebuilds.** Each was re-derived with a repro in THE SESSION before it was fixed.

1. `ses-class-decl?` (`6806cb818d`'s hunk, `edefaa8e47`): a top-level `register-class!` call loads.
2. `ses-type-decl?` (`82043951de`): a deftype with a Java or CLJS host block loads. The analyzer rewrites it to a
   `register-class!` inside its own analysis (`java-deftype-form`), so fix 1 never saw that call.
3. The defprotocol arm (`6fd3d33572`): every defprotocol loads. Fix 2 loads deftypes whose protocol blocks extend
   protocols THE SESSION had not loaded. The lazy install's stand-in fn gave `ClassCastException "#object[fn]"`, E 20
   on `57a11692`.

Records: harvests `bb9f12adca` and `3867bda96f`. Both repros pass on `ae806849`'s dev image: X loads (wU8), and L loads
with `IG` no longer the stand-in.

**Step 1.** Dev image `ae80684997551e97-a34ed3528bd572c2`: VALID 18,216,310 B; unresolved callees and the arm check CLEAN
(10:47–10:57 PM ET).

**Step 2.**

- Eve mint (131 sources, `library`, family replaced), 10:58 PM–12:06 AM ET at load 1.0–1.2: `session rc 0 · 4001 s ·
  V 3811 · E 0`.
- Its check read stale 6,964. The builder of record went to whichever minter minted the most records, and the replaced
  eve family (6,613) outnumbered `3535c2e5` (6,240), so every 3535-minted corpus record read unverified.
- Coordinator ruling, 12:10 AM ET: per procedure.md §1, the universe re-mint by `ae806849` is a landing step.
  `land-cp18.sh` phase `mint`, 13 files, jobs 4, 12:18–12:24 AM ET at load 0.6–4.0: **wall 395.6 s**, every file E 0.
- `RECORDS-CHECK: definitions 17194 · stale 0 · doubled 0 · … minter ae80684997551e97 13577 · diverged
  a1e26109de831770/ae80684997551e97`. The divergence is 17 vs.core records that the pair now emits differently (e.g.
  `-host-method-call-5`, `char-index-of`, `prog-h-type-object`). Commit `db3a632592`.
- Bundle from the re-minted records: `eve.vsrb` 36,955,490 B (131 sources, 6,613 definitions), byte-identical to the
  pre-mint bundle.
- Installed alone: rc 0, L 8,452, **ran-trapped 0, E 0** (12:27 AM ET, load 1.3).

**Step 3.** rest_flavor, recompiled by the new pair, run with that bundle: **40/40** (158 s, 12:30 AM ET, load 1.9).
Before the re-mint it was also 40/40 (135 s).

**Step 4.** Three alternating rounds, CP18 (`07b062060d`) against CP19, 12:12–12:15 AM ET at load 1.1–1.7. The figures
are compile + run walls; every answer agrees with the reference.

- Round 1 is void: `bench/geomean/sitting.mjs` ignores `VS_COMPILE_CACHE=0`, so CP19's first run compiled cold.
- Rounds 2 and 3, both warm:
  - **nqueen** CP19 3,231 / 3,243 ms against CP18 2,306 / 2,361 ms, **1.38× slower** in both rounds;
  - **sudoku** 2,381 / 2,483 ms against 2,248 / 2,231 ms, 1.06–1.11×;
  - **matmul** 101 / 77 ms against 2,502 / 2,537 ms, **0.03–0.04×**, re-confirmed. That is F2's raw array (this LOG,
    Nov 24 7:35 AM entry).
- The nqueen slowdown is measured, not attributed.

**Step 5.** Vanilla on a 500,000-row file: 1 worker (96 s) and 4 workers both answer `1c60cbb677b4f5d6` = cfast's.
**1w = 4w = cfast.** The 1-worker fold took 1,393 ms, against 793 ms on `cdacfd50` at 7:06 PM: one run each, not
attributed.

**The shape museum: the baseline for later landings, [CP19-SCOREBOARD.md](CP19-SCOREBOARD.md).**

- `grok/shape-museum-z` `53d6798601`, `bench/museum/run.sh /home/user/cp19 --workers "1 4" --fg`, 12:30–2:22 AM ET at
  load 1.0–1.5: **164 rows**.
- Every red row is rc 134 (`wasm trap: unreachable`, vs-mesh main trapped). Every row that ran to completion has its
  hash equal to the JVM reference.
- c22's known reds: `zipmap_big m`, `lazy_seq_deep m`, `zipmap_threshold s` and `m`.
- **Reported, not c22, not committed over:** `reduce_kv m` (c08), `fib_lazy m` and `seq_combinators m` (c15), at 1
  worker. All three are rc 134 for `a1e26109` too in the museum branch's results.tsv (agent-reported, not re-run here):
  they predate CP19.
- `seq_combinators m` also traps at 4 workers, which has no `a1e26109` row.
- Their s sizes pass on every builder.

**Prices.** `mint-universe` 395.6 s (jobs 4) is this entry's receipt (toolchain/prices.tsv).

**Open, measured and not fixed here:**

- nqueen 1.38× and the vanilla 1-worker fold, both slower against CP18 or the first pair;
- the three non-c22 m-size traps, which predate CP19.

## Nov 25, 2:27 AM ET — CP20 unit 1 (`d3-quota`, `271d44773f`) carried onto CP19: CHANGE LIST FROZEN, one probe pair

The unit's own entry follows, carried as written on `d3-quota`. Its records were harvested on CP18's builder
`a1e26109`, on a base from before CP19, so they are not carried: `core.vs` is harvested again here.

**CHANGE LIST (frozen; one probe pair, no install).**

1. `src/vs/core.vs`: `271d44773f`'s hunk, which adds `prog-h-xv-cat-range` and changes `prog-h-hof-xfcat` and
   `prog-h-xv-resume`. It applies clean on `cd85070294` (CP19 merged, builder `ae80684997551e97`).
2. Records: `session-start.py harvest src/vs/core.vs` on `ae806849`; check stale 0 · doubled 0.
3. The probe pair: linkstream, `KERNEL_KEYSTREAM=1 byform-link` and byform-land into a work dir. It is **not
   installed**. The tree's `kernel.wasm` is CP19's `6cc7602c`, the leg the entry below asks for.
4. Its bars, with `VALUESCRIPT_PATH` on the probe pair:
   - `vs run --workers 1 cp8/cp19-d3q.vs`: bytes flat in n, under 1 MB at 100,000;
   - `vs test tatwd_d3_bars`: 76/76;
   - `tatwd_u2_kernel_rows`, `tatwd_u3_view` and `d2_stream_alloc`: unchanged against CP19;
   - the ROW probe, ROW9–ROW11 only. Those are the forms the entry spells out with their JVM answers. The probe file
     for ROW1–8 and ROW12–14 was never committed, so those rows are not compared and not reconstructed.

**The carried entry:**

#### Nov 24, 3:00–3:20 PM ET — CP20 item: a view's mapcat over a range stops at the quota (core.vs prog-h-xv-cat-range) — UNPROVEN on a pair (wind-down)

**Re-derived** (`vs run --workers 1|4`, VS_COMPILE_CACHE=0, the task's probe `d3q.vs`: bytes for the first output of
`(sequence (mapcat (fn [_] (range n))) [1 2 3])`):

| pair                                   | n = 100,000 (1st / 2nd run) | 10,000    | 1,000   |
| -------------------------------------- | --------------------------- | --------- | ------- |
| CP18 (a1e26109, this tree's committed) | 45–48 MB                    | 4,361,184 | 463,552 |
| CP19 (cdacfd502aad9537, w=4)           | 4,822,960 / 2,713,008       | 133,232   | 47,136  |
| CP19, w=1                              | 4,863,920 / 2,713,008       | 133,232   | 47,136  |

The same CP19 run: `(first (seq (range 100000)))` 2,691,152 B, a `reduce` over `(range 100000)` stopped at the first
element 4,672 B. **The producer:** prog-h-hof-xfcat handed a range to `(prog--seq y)`. A range of up to 2^20 numbers is a
kind-1 generator carrier whose thunk builds EVERY number into one builder (prog-h-coll-range's eager arm), so the seq
was the whole inner range before prog-h-xv-cat-seq's quota test ran once. The quota (D3 unit 2) works; its input was
already expanded.

**Fix** (core.vs): `prog-h-xv-cat-range` reads a kind-1 carrier by its numbers — start + k·step, read as
prog-h-reduce-range reads them (num-long over slots 5–7) — through the stages, stopping at the quota and parking
kind 3 (the carrier and its next index); prog-h-hof-xfcat takes it for any kind-1 input; prog-h-xv-resume drains a
kind-3 cell. Clojure's cat is `(reduce rrf result input)` and LongRange's reduce walks its numbers without a seq, so
this is Clojure's reading, for transduce / into / eduction too (no cell there: the whole range, no builder).
No arena or scratch: the park is the existing cell.

**Harvest** (THE SESSION, builder a1e26109, 365 s at load 27–29, 0 E rows): RECORDS-CHANGED prog-h-xv-cat-range (new),
prog-h-hof-xfcat, prog-h-xv-resume — and two forms I did not edit, prog--all-ns--0 and prog--remove-ns--1: the
session compiled `(prog-h-ns-gone)` as a call where their 3535c2e5 records had it inlined (leaf "gone" → leaf
vs.core/prog-h-ns-gone). Same meaning; committed as written (procedure §1.5). The rest are `pos` line shifts.
`records.py check`: stale 0 · doubled 0.

**JVM Clojure 1.12.0** (`clojure -M`, the probe's printed outputs): every first output 0; ROW1 true · ROW2 [0 0 1 0 1 2] ·
ROW3 300 · ROW4 [[0 1] [2 0] [1 2]] · ROW5 [0 0 1 0 1 2 0 1 2 3] · ROW6 [0 1 2] · ROW7 5870 · ROW8 100 ·
ROW9 (take 70 of (mapcat #(range % 1000 7)) [3 5]) 3 10 … 486 · ROW10 `(transduce (mapcat range) + 0 [10 100000 3])`
4999950048 · ROW11 `(into [] (comp (mapcat #(range % -5 -2)) (take 9)) [4 6])` [4 2 0 -2 -4 6 4 2 0] · ROW12
java.lang.Long · ROW13 eduction [0 1 2 0 1 2 3] · ROW14 [33 27 100]. Not yet compared on VS: no pair carries the fix.

**Not proven — wind-down.** No dev image of these records on the box (CP19's :redef link, started 2:54 PM by
another seat, ended without writing its cache), so THE SESSION could not serve the forms, and the probe pair was not
started. **Next step, one probe pair:** with CP19's kernel leg 6cc7602c in src/vs/kernel/wasm/kernel.wasm for the link
and land only (this tree holds CP18's ad3b0e7f; /home/user/w/kleg's cc4bbbed is P8's older leg, not the one these
records were linked with), then the shipped kernel restored: `records.py linkstream vs/records <P>/stream` ·
`KERNEL_KEYSTREAM=1 byform-link <P>/link <P>/stream` · `byform-land <P>/link <this commit>` · then with
`VALUESCRIPT_PATH=<P>/link/land/valuescript.wasm`: `vs run --workers 1 d3q.vs` (bar: flat in n, < 1 MB at 100,000),
the ROW probe against the JVM lines above, and `vs test` of tatwd_d3_bars (bar 76/76; CP19 75/1), tatwd_u2_kernel_rows,
tatwd_u3_view, d2_stream_alloc (unchanged against CP19, measured the same way).

## Nov 25, 2:52 AM ET — CP20 unit 1 (`d3-quota`) PROVEN on a probe pair: the bytes flat in n, `tatwd_d3_bars` 76/76; the probe pair's speed gate STOP 1.04 (open)

**The probe pair** (not installed). Built over `9d462a52f3`: core.vs's `prog-h-xv-cat-range` carried onto CP19, with its
records harvested on `ae806849` (3 changed; stale 0 · doubled 0).

- linkstream 5 s.
- byform-link 518 s, VALID 17,804,327 B, sha `9fc0e6dbd32dc463` (2:30–2:38 AM ET, load 0.7–1.3).
- byform-land over that link: SYMTAB-VERIFY OK on both (builder `9fc0e6dbd32dc463` 9,920 rows; core `c62b6bb0574cd91f`
  4,184 rows).
- **SPEED-GATE STOP**: new 4.58 s · previous `ae806849` 4.39 s · ratio 1.04 (tolerance 1.034), at load 1.2.
  - The runs overlap: new 5.18 / 4.58 / 4.68 s, previous 4.95 / 4.63 / 4.39 s.
  - Unlike CP19's 1.06 stop, the timed module really differs: the new probe module is 1,644,430 B against 1,616,235 B,
    with indices shifted throughout.
  - **Open**: not re-run, not attributed. The pair is not landed; this unit's landing must pass the gate.
- The land wrote all nine files before the gate, so the bars below run on them (`VALUESCRIPT_PATH` /
  `VALUESCRIPT_CORE_PATH`, `VS_COMPILE_CACHE=0`).

**Lost step, owned.** The first landbuild died "HEAD moved since the link": I committed the mailbox file
(`1573593f48`, cp19-updates.md only) while the link ran. byform-land was then run directly over the same link, with
the link's own source commit `9d462a52f3` as its argument. Mailbox commits wait until a land finishes.

**The bars (measured here, 2:43–2:51 AM ET, load 0.6–1.3).**

The bytes, `vs run --workers 1 cp8/cp19-d3q.vs`, for the first output of `(sequence (mapcat (fn [_] (range n))) [1 2 3])`:

| pair                      | n = 100,000 (1st / 2nd run) | 10,000  | 1,000  |
| ------------------------- | --------------------------- | ------- | ------ |
| CP19 (`ae806849`)         | 4,863,920 / 2,713,008       | 133,232 | 47,136 |
| probe (`9fc0e6dbd32dc463`) | 18,080 / 17,568             | 17,280  | 17,248 |

**Flat in n, under 1 MB at 100,000.** Bar met.

- **ROW9–ROW11** equal the JVM answers in the entry above:
  - ROW9 3 486 70: first, last and count of `(take 70 (sequence (mapcat #(range % 1000 7)) [3 5]))`, my reading of the
    entry's "take 70 of (mapcat …)";
  - ROW10 4999950048;
  - ROW11 [4 2 0 -2 -4 6 4 2 0].
  - ROW1–8 and ROW12–14 are not compared: their probe was never committed.
- **`tatwd_d3_bars`** on the probe pair: `VS-TEST: files=1 pass=1 fail=0 walled=0`, 50 s.
  - The file holds 76 `is`/`are` assertions. The runner prints counts only on a failure (CP19's run: FAIL 75/1).
  - **76/76.** Bar met.
- Unchanged against CP19, each `pass=1 fail=0` on both pairs:
  - `tatwd_u2_kernel_rows`: probe 20 s, CP19 17 s;
  - `tatwd_u3_view`: 16 s against 13 s;
  - `d2_stream_alloc`: 154 s against 155 s.

**Status.** The unit's bars are met on a probe pair. It lands with the next landing, whose speed gate must pass; the
1.04 above is open. The source (`74c81e6826`) and records (`9d462a52f3`) are on `claude/modest-franklin-h788yi`.

## Nov 25, 2:54 AM ET — CP20 unit 2: the eve re-vendor (`8e46085`, `133dc5382e`). CHANGE LIST FROZEN

The coordinator's unit, from the "~4:10 AM ET" entry of Nov 24 (CP19's change list) and CP20's list. `133dc5382e` is in
this tree's history but was reverted on the lane, so `vendor/eve` was the older vendor.

1. Re-apply `133dc5382e` (`git cherry-pick -n`, clean): 52 files, `vendor/eve/**` and `deps.edn`.
2. `toolchain/eve-closure.txt` (131 → 134 sources):
   - drop `vendor/eve/adapters/journal-file/unsupported/src/eve/journal_file.cljc`;
   - add `vendor/eve/src/eve/{fast_proto,crc32,fsync,jlog}.cljc` at the positions `binary-finish`'s closure gives them
     (after `encoding.vs`, `int32.vs`, `region.vs` and `obj.cljc`).
   - `binary-finish`'s other closure differences are not this unit's, so they are not taken: `flat_io.vs` for
     `flat_io.cljc`, `eve.bin`, `ConcurrentHashMap.vs`, and Math/StrictMath dropped.
3. The eve family re-minted, loader-flavored, by `toolchain/eve-mint` (`library`, family replaced) on the shipped pair's
   dev image (`ae80684997551e97-a34ed3528bd572c2`); `records.py check` stale 0 · doubled 0.
4. Its validation:
   - the bundle installed alone at 0 traps;
   - rest_flavor 40/40;
   - `eve_disk_test`'s `binary-is-eves-bytes-scalar` row;
   - the round trip `test-hosts/eve-mmap/progs/binary_disk.vs` (cmp and `=` at every hop) and its JVM hop
     `binary_disk_jvm.clj`, both ways. The box has `java` but no `clojure` CLI; the JVM hop runs if a Clojure jar is at
     hand, and is reported as not run otherwise.

### Nov 25, 3:50 AM ET — CP20 unit 2: the first re-mint's reds, and the change list amended

The first eve re-mint ran 2:54–3:49 AM ET on the shipped pair's dev image (134 sources, 3,914 requests, load 1.0):
`eve-mint: session rc 134 · 3306 s · V 3781 · E 1`, REFUSED. Two reds, both measured here.

1. **`E 1080`**: `IllegalArgumentException "No matching ctor found for class java.util.concurrent.ConcurrentHashMap
   taking 0 args"` at `e064_f0001_fast_proto.cljc`, `(def ^:private ^java.util.concurrent.ConcurrentHashMap answers …)`.
   - Producer: the closure lacks `src/java/util/concurrent/ConcurrentHashMap.vs`, the class file that registers it.
   - `fast_proto` is new in the closure with this unit. This is `6806cb81`'s second half (`af1732d02e`'s closure line on
     binary-finish), which CP19 did not need.
2. **The session trapped** `wasm unreachable`, with no out-of-memory line, compiling request 3,702,
   `e132_f0195_atom.cljc` `(defn end-read-epoch! …)`, after `V 3701` (eve.atom's `begin-read!`). That form compiled
   in CP19's mint with the old vendor.
   - Not yet re-derived. Hypothesis: a knock-on of 1, since eve's protocol dispatch reads `fast_proto`'s `answers`,
     which E 1080 left unbuilt.
   - The re-mint below tests it: if the trap stays, it is re-derived on its own.

**Amendment.** Add `src/java/util/concurrent/ConcurrentHashMap.vs` after `Callable.vs` (binary-finish's position):
135 sources. Then the family is re-minted with the same command.

## Nov 25, 6:43 AM ET — CP20 unit 2 (the eve re-vendor): green but for `eve_disk_test`, a KNOWN RED with its trace

**What is green (measured here, branch `claude/modest-franklin-h788yi`).**

- `133dc5382e` re-applied; the closure at 135 sources (journal_file out; fast_proto, crc32, fsync, jlog and
  ConcurrentHashMap.vs in).
- The eve family re-minted on `ae806849`'s dev image, 3:50–5:08 AM ET: `session rc 0 · 4626 s · V 3996 · E 0`.
  - The first re-mint's two reds were fixed at their producers: E 1080 (the ConcurrentHashMap class file the closure
    lacked) and the session trap at atom.cljc f0195, a knock-on of it.
  - 12 orphan `eve.journal-file` records removed (their source deleted by the re-vendor). `records.py check`
    **stale 0 · doubled 0**. Commit `d1391ec17f`.
- Bundle 32,966,060 B (135 sources, 6,868 definitions). Installed alone: L 8,872, **ran-trapped 0, E 0**.
- **rest_flavor 40/40** (112 s). Its first rc 70 was a `vs-aot` host built before `52949b7271`'s VSMOD_ABI 6, a
  tooling phantom; rebuilt.
- **`binary_disk.vs`, write half, under `vs-eve-host`: 18 `ok`, `fails 0`.** Scalar `eedb28060100ffc32880`, the
  chunk's bytes node `28060100ffc32880`. The read half and the JVM hop need eve's JVM (no clojure CLI or eve checkout
  here): not run.

**`eve_disk_test`: KNOWN RED.** `VS_TEST_TIMEOUT=600 bin/vs test test/vs/eve_disk_test.vs` gives
`WALLED(run: form 6911 throw … "mmap-atom: unknown root value type-id" {:type-id 237, :ptr 1})`, 383 s. The throw is
`eve.atom/read-root-value` (vendor/eve/src/eve/atom.cljc:1497) on ptr 1. 237 is `0xED`, the codec's flat-map tag.

The trace, each a fresh compile by `ae806849`, measured here:

- **The minimal repro, `cp8/cp20-edct.vs`:** `(ns edct (:require [clojure.test :refer [deftest is testing]]
  [vs.eve-disk :as ed]))`, `(deftest trivial (is (= [238 219 3 5 0 0 0] (ed/eve-bytes 5))))`, then a `println`.
  `vs run` throws the same error at the same form 6911, before the `println`.
- **Each half alone passes:**
  - `vs.eve-disk` alone, under both plain wasmtime and vs-eve-host: `(ed/eve-bytes 1)` → `[238 219 3 1 0 0 0]`;
  - `clojure.test` plus a trivial deftest, no eve: `CTONLY loaded`;
  - plain atoms with vs.eve-disk loaded: deref, `swap!` and map `swap!` all correct. So eve does not hijack atoms.
- **Not the producer:**
  - the no-doorbell `ed/join!` row: it throws vs.mmap's host message, which `catch Exception` sees;
  - the three slab deftests: removed, the same throw at the same form;
  - the golden flat map, vector and set rows: they round-trip;
  - all 71 `eve-bytes.edn` rows, each decoded and encoded alone: none throws.
- **The discriminator (the coordinator's 6:11 AM reply):** CP18's pair (`/home/user/cp18`, `07b062060d`, `a1e26109`,
  the vendor before the re-vendor) does **not** pass. It walls at compile, `WALLED(compile rc 3)`, because CP18's tree
  holds 4,762 link-flavored eve records. So by the reply's rule this is not a CP18→CP19 regression: a known red.
- **The binary lane hit the same wall** on binary-finish, which carries the same re-vendor (atom.broker
  `lane-m/coord-mailbox` `seats/ds-lanes.md`, 4:26–4:31 AM ET entries; agent-reported). It names no producer.
- **Where it stands:** the throw needs clojure.test and the re-vendored eve together, in a deftest whose `is` calls
  into vs.eve-disk. The producer is between clojure.test's `is` / report path and eve's root read. Not found.
  binary-finish's `flat_io.vs` and `eve.bin` closure lines, asked about at 5:20 AM, are untested here.

## Nov 25, 6:55 AM ET — CP20 unit 3: the session pin-leak patch (`1b6cfea142`, session-trip-unpin.patch) reviewed against rule 12

**What it is** (read here; its measurements are agent-reported, from its commit's 2026-11-24 entry). A trip skips every
`finally`, so a `swap!` whose fn trips leaves its epoch-ring pin counted. THE SESSION goes on, min-safe sticks, nothing
is freed, and the zero queue grows past `TALLY_ZQ_CAP / 2`: after eve's install a two-line defmacro took 181 s against
0.22 s. The patch has three parts:

- `retire.vs`: each thread notes the epochs it pins (`rt_pin_note` in `retire_begin_read`, `rt_pin_forget` in
  `retire_end_read`), and `retire_thread_unpin_all` releases what is still noted;
- `tally.vs`: `tally_pins_reset`, plus `retire_thread_unpin_all 1` at `tally_thread_release`;
- `boot.vs`: `ses_unpin` at each request's end, beside `ses_unbind`.

`git apply --check` against this tree: rc 0, clean.

**Rule 12's per-thread scratch, clause by clause** (docs/memory-model.md:139–144, the operator's 2026-10-29 ruling):

- **(a) holds.** `ThreadUnsafe_RT_PINS_BLK` names the block, per instance, never shared or published.
- **(b) holds.** It holds epochs, not values, and no reader, slot or count names it.
- **(c) holds.** The two header words are written when it is made, entries [0, n) are written before they are read,
  growth copies [0, n), and nothing is zeroed. Setting the count word to 0 is a count, not zeroing.
- **(d) is the open point.** It is thrown away by its thread (`tally_thread_release`) and never walked by the tally
  (`rt_alloc_manual`: no log notes it). But its storage is an allocator block, freed through `free_block_off`, on
  growth too. The rule's last sentence reads: "Anything that needs the tally, the epoch, or a free list to know about it
  is an arena and is not built." Whether a manual block that the free list sees only when it is freed counts as "a free
  list knowing about it" is a reading of the operator's ruling. I do not decide it.

**Also to measure before landing.** It puts a note on every `retire_begin_read` and a forget on every `retire_end_read`
(the top entry in the common, nested case). Those are hot paths for every program, not only the session. The cost needs
a probe pair: the speed gate, the museum's allocation counts, and the eve compile wall it fixes (a defmacro after the
install).

**Change list, if accepted:** apply the patch (kernel `.vs` sources: `boot.vs`, `retire.vs`, `tally.vs`). Then
kernel-rebuild, one probe pair, and the measurements above. It lands with CP20.

**Question to the coordinator/operator:** does (d) accept a manual-lifetime allocator block (never in the tally's walk,
freed by its own thread, the free list seeing it only at its free) as rule-12 scratch? If not, the notes need storage
that no free list sees. I have no design for that here that is not itself a new arena.

## Nov 25, 7:17 AM ET — CP20 LANDING, CHANGE LIST FROZEN (coordinator's 7:11 AM ruling: D1 escalated, D2/D3/D4 yes)

The pair being replaced is CP19's: builder `ae80684997551e97`, core `f2e2d4dbcc755431`, source `ff07b47ef8`.

**Carried:**

1. **d3-quota:** `src/vs/core.vs` (`prog-h-xv-cat-range`, `prog-h-hof-xfcat`, `prog-h-xv-resume`), records
   `9d462a52f3`. Proven on a probe pair (LOG 2:52 AM).
2. **The eve re-vendor:** `vendor/eve` (`133dc5382e`) and `toolchain/eve-closure.txt` (135 sources); the eve family
   minted by `ae806849`, records `d1391ec17f` (LOG 6:43 AM). Eve is no corpus, so this moves no pair byte.
3. **encode.vs's two ops** (`wasm/global-set`, `wasm/atomic-rmw-sub`), from the zealous merge (`27923f14e0`).
   encode.vs re-harvested on `ae806849` in the merge `7b184632a8`.

**Not carried:** the pin-leak patch (D1, CP21), the symbol class (D2, through zealous), the fold patches (D3, a perf
lane).

**Measured here:** no kernel source differs from `ff07b47ef8` (git diff over `src/vs/kernel/wasm/`, pair files
excluded), so there is **no kernel-rebuild**. The corpus diff is core.vs and wasm/encode.vs. `records.py check`
definitions 17532 · stale 0 · doubled 0.

**The landing:** `land-cp18.sh` link, landbuild, install, over this commit. No mailbox commit until landbuild ends. If
its SPEED-GATE STOPs, d3-quota leaves the pair (core.vs's hunk and its 3 records reverted, relinked) and goes back to
its lane with the number.

**Validation:**

- the dev image;
- the eve mint, install at 0 traps, then the universe re-mint by the new builder if the builder of record flips
  (CP19's ruling);
- rest_flavor 40/40;
- the d3 bars (`d3q.vs` flat in n; `tatwd_d3_bars`, `tatwd_u2_kernel_rows`, `tatwd_u3_view`, `d2_stream_alloc`);
- binary_disk write; eve_disk_test (known red);
- the smoke (alternating nqueen and sudoku against CP19);
- vanilla 1w = 4w = cfast;
- the shape museum against CP19's scoreboard;
- then the merge into `claude/zealous-lamport-t99phl`.

## Nov 25, 11:28 AM ET — CP20 VALIDATED on pair `9fc0e6dbd32dc463`: the landing, eve and universe minted (stale 0), the light chain, the smoke, the museum

**The pair:** builder `9fc0e6dbd32dc463`, core `c62b6bb0574cd91f` (`509fd8f677`), over the frozen change list
(`5361a24395`). It carries d3-quota, the eve re-vendor and encode.vs's two ops, and supersedes CP19's
`ae80684997551e97`. Kernel `6cc7602c7d4de711` and runtime `cba89232d69736b6` are unchanged.

**The landing, 7:17–7:25 AM ET:** byform-link 334 s VALID 17,804,327 B; unresolved callees CLEAN; byform-land 147 s;
SYMTAB-VERIFY OK; **SPEED-GATE 5.20 s against 5.48 s, ratio 0.95, PASS**. The builder is byte-equal to the d3 probe
pair's, whose gate read 1.04 at 2:42 AM: the same bytes, so that was run-to-run noise.

**Validation (all measured here):**

- **The dev image** `9fc0e6dbd32dc463-aaec06d70f125d08`: VALID; unresolved callees and the arm check CLEAN.
- **The eve mint** (135 sources), 7:38–8:56 AM ET: `session rc 0 · 4614 s · V 3996 · E 0`.
  - Its check read stale 6,965: the builder of record flipped, as at CP19.
  - The universe re-mint by `9fc0e6dbd32dc463` (the 12:10 AM ruling) took **453.5 s**. The check then read **stale 0 ·
    doubled 0**, with **no divergence**: every corpus record reproduced byte for byte. Commit `4e87a12023`.
- **Bundle** 32,966,060 B, installed alone: L 8,872, **ran-trapped 0, E 0**.
- **rest_flavor:** 40/40.
- **The d3 bars:** `d3q.vs` 18,080 / 17,568 / 17,280 / 17,248 B, flat in n. tatwd_d3_bars, tatwd_u2_kernel_rows,
  tatwd_u3_view and d2_stream_alloc each `pass=1 fail=0`.
- **binary_disk write** under vs-eve-host: 18 ok, fails 0.
- **Vanilla:** 1w = 4w = cfast `1c60cbb677b4f5d6`.
- **eve_disk_test:** the known red (LOG 6:43 AM).
- **The smoke** against CP19's pair (`/home/user/cp19base`, `ff07b47ef8`), 4 alternating rounds, warm rounds 2–4, every
  answer agreeing: nqueen 1.05 / 0.91 / 1.02, sudoku 1.00 / 0.99 / 1.01, matmul 99–127 ms on both. **Neutral.**
- **The shape museum** (`grok/shape-museum-z`, `--workers "1 4"`), 9:33–11:27 AM ET at load 1.0–1.5: **164 rows**,
  [CP20-SCOREBOARD.md](CP20-SCOREBOARD.md).
  - Against CP19's baseline, every row's hash verdict is identical.
  - The red set is exactly CP19's, all rc 134: c22's `zipmap_big m`, `lazy_seq_deep m`, `zipmap_threshold s` and
    `m`; and `reduce_kv m`, `fib_lazy m`, `seq_combinators m` at 1 and 4 workers.
  - **Allocations per unit** (the bar): one probe moved more than 2%. **`keep_mapcat_remove` +3.2%** at both sizes
    and both worker counts: s 52.97 → 54.69, m 53.57 → 55.29. It is a mapcat probe and d3-quota changes mapcat over a
    range (`prog-h-xv-cat-range`), so d3 is the likely producer. Not attributed by a measurement here; it goes back to
    d3's lane with the number.

**CP21's list:**

- the pin-leak patch, with John's D1 ruling verbatim in docs/memory-model.md beside rule 12 (coordinator 9:37 AM);
- C7's program_runtime.vs size-0 read fix (`585e5b906` on zealous);
- the symbol class when the binary lane merges it into zealous.

**Next:** the merge into `claude/zealous-lamport-t99phl`.

## Nov 25, 11:41 AM ET — CP21, CHANGE LIST FROZEN (the pin-leak patch with D1's ruling; C7's size-0 read fix)

The pair being replaced is CP20's: builder `9fc0e6dbd32dc463`, core `c62b6bb0574cd91f`. The base is `bc3eca15f1`:
claude/zealous-lamport-t99phl `819d0c8876` merged in, `records.py check` stale 0.

**Carried:**

1. **The pin-leak patch,** `specs/fold-fix/cohost-parfuse/session-trip-unpin.patch` (`1b6cfea142`): `git apply`
   clean on this tree; boot.vs, retire.vs and tally.vs are unchanged since CP19's pair.
   - With it, **John's D1 ruling** (coordinator, 9:37 AM ET) written into docs/memory-model.md beside rule 12's clause
     (d).
2. **C7's program_runtime.vs size-0 read fix,** `585e5b906`: source and re-encoded port records, already in this tree
   through zealous.

**Not carried:** the symbol class. It is not in zealous yet; it rides the landing after it reaches zealous.

**The build (one build, rule 22):**

- **(a) The kernel leg** (retire.vs and tally.vs are kernel.wasm sources):
  `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild <wat> 160`, then `wat2wasm --enable-threads --enable-exceptions
  --enable-multi-memory`. The census must show `ks_lowered` and the new exports `retire_thread_unpin_all` and
  `tally_pins_reset`. Then `kernel.wasm` is installed. The price row `kernel-rebuild` is 1,236 s.
- **(b) The boot port re-encoded** (boot.vs's `ses_unpin`): `tools/reenc.sh boot vs.kernel.wasm.boot` (census k1,
  dsl-emit, kernel-encode-parity, kernel-records); `records/vs.kernel.wasm.boot` replaced.
- **(c)** `records.py check` stale 0, then commit.
- **(d)** `land-cp18.sh` link, landbuild and install (the SPEED-GATE against CP20). No mailbox commit while the link or
  the land runs.

**Validation:**

- CP20's chain: the dev image; the eve mint and install at 0 traps, plus the universe re-mint if the builder of record
  flips; rest_flavor; the d3 bars; binary_disk; vanilla; eve_disk_test (known red); the smoke against CP20; the museum
  against CP20-SCOREBOARD.md.
- The pin-leak patch's own proof:
  - a session with one trip inside a `swap!` fn: min-safe released at the request's end;
  - eve's install then a two-line defmacro, at the plain session's time (0.26 s, not 181 s; the patch's commit,
    agent-reported).
- C7's own tests: main_test and fs_arms.

## Nov 25, 4:04 PM ET — CP21 LANDED on pair `e42c97f1484e4f05`: the pin-leak patch and C7's size-0 read fix

**The pair:** builder `e42c97f1484e4f05`, core `847bba23a99e7c34` (`8f02e0d84d`), kernel `2832f96e4d543d8e`, runtime
`cba89232d69736b6` (unchanged). It supersedes CP20's `9fc0e6dbd32dc463`. It carries the frozen list (11:41 AM entry
above, "CP21, CHANGE LIST FROZEN"):

- the pin-leak patch, with John's D1 ruling in docs/memory-model.md (`5cb227a153`);
- C7's program_runtime.vs size-0 read fix (`585e5b906`).

The symbol class is not carried; it is still not in zealous.

**The build (all measured here):**

- **The kernel leg,** 11:42–11:46 AM ET:
  - kernel-rebuild took **258 s** (1,820 function bodies, 12 windows). The price row `kernel-rebuild` is 1,236 s.
  - wat2wasm made 404,545 B, `2832f96e4d543d8e`.
  - The census exports `ks_lowered`, `retire_thread_unpin_all` and `tally_pins_reset`.
  - kernel.wasm was installed in `227cdbd98e`.
- **The boot port re-encoded:** KERNEL-ENCODE-PARITY 482/482 equal; kernel-records 483, one new (`ses_unpin`).
  records.py check stale 0. Commit `1e9f67fba8`.
- **The landing,** 11:49 AM–12:01 PM ET:
  - linkstream 4 s;
  - byform-link 492 s, VALID, 17,805,585 B; unresolved callees CLEAN;
  - byform-land 246 s, SYMTAB-VERIFY OK on both;
  - **SPEED-GATE 4.69 s against CP20's 4.77 s, ratio 0.98, PASS.**

**The change's tests:**

- **The pin-leak fix, proven against CP20.** A plain session (`session lazy macros`) runs
  `(declare g) (def a (atom 0)) (def z (swap! a (fn [x] (g x))))`, then probes. Both images give E 1 on the swap. The
  probes read current · min-safe · readers at min-safe:

  | image | after the trip | one request later |
  | --- | --- | --- |
  | CP21 | 11026 · 11026 · 0 | 11321 · 11321 · 0 |
  | CP20 | 11018 · 10848 · 1 | 11287 · 10848 · 1 |

  On CP20, min-safe stays stuck at the trip's epoch.
- **The defmacros after eve's install** (analyze + ir + emit):

  | defmacro | CP21, after the install | CP21, plain session | CP20, after the install |
  | --- | --- | --- | --- |
  | m1 | 0.127 s | 0.148 s | 0.156 s |
  | m2 | 0.152 s | 0.178 s | 0.165 s |

  Both installs trip nothing (ran-trapped 0, min-safe = current after them), so the 181 s wall the patch's commit
  measured no longer reproduces on either pair. The plain trip above is the proof.
- **C7's tests:** pkt_a6b_fs_arms_test passes 1.
  - main_test read 216 passed and 1 failed, `FAIL (= 19 21)`, the `default-libs` count on the app fixture.
  - Re-derived: the test's oracle, scripts/vs-wasm-leg's `default_libs`, answers 21 on this tree. Eve's re-vendor
    (`97093d7f30`, CP20) put `eve/fsync.cljc` and `eve/fast_proto.cljc` on vs.eve-disk's chain, and vs.main answers
    the same.
  - The expectation was corrected in `32f223191e`; main_test now passes 1/1.

**Also run** (CP20's chain, before John's 4:02 PM ruling below):

- **The dev image** `e42c97f1484e4f05-4b6513426b6e2b0e`: VALID; unresolved callees and the arm check CLEAN.
- **The eve mint** (135 sources): `session rc 0 · 4280 s · V 3996 · E 0`.
  - Its check read stale 6,965: the builder of record flipped.
  - The universe re-mint by `e42c97f1484e4f05` took 396.9 s, every file E 0.
  - The check then read stale 0 · doubled 0. Every record changed only its minter line; the rest of the diff is 445
    pos files. Commit `e424e5746b`.
- **Bundle** 32,966,060 B, installed alone: L 8,872, ran-trapped 0, E 0.
- **rest_flavor** 40/40.
- **The d3 bars:** `d3q` 18,080 / 17,568 / 17,280 / 17,248 B, the same as CP20. tatwd_d3_bars, u2_kernel_rows, u3_view
  and d2_stream_alloc each pass 1.
- **binary_disk write:** ok 18, fails 0.
- **Vanilla:** 1w = 4w = `1c60cbb677b4f5d6`.
- **eve_disk_test:** the known red.
- **The smoke** against CP20's pair, 4 alternating rounds, every answer agreeing, warm rounds 2–4:
  - nqueen 0.98 / 1.03 / 0.98;
  - sudoku 1.07 / 1.05 / 0.96;
  - matmul 84–123 ms on both.

  Neutral.
- **The museum,** stopped at John's word (below) after 107 rows at workers 1. Every hash is yes but `reduce_kv m`,
  `fib_lazy m` and `seq_combinators m`, all rc 134 and all in CP19's and CP20's red set. `keep_mapcat_remove` reads
  54.69 / 55.29 allocations per unit, unchanged from CP20. No workers-4 run, no comparison, no scoreboard.

**The ruling** (coordinator, 4:02 PM ET, relaying John): *"just land. Stop the museum."* The museum is not a landing step
(procedure.md §3). From here on a landing is the build, the change's named tests and the merge; museum measurement
belongs to the perf lane.

**Next:** the merge into `claude/zealous-lamport-t99phl`. The symbol class rides the landing after it reaches zealous.

## Nov 25, 6:59 PM ET — CP22, CHANGE LIST FROZEN (C7's eve re-vendor; binary-finish's §7.4 item 6 fix and the symbol class)

The pair being replaced is CP21's: builder `e42c97f1484e4f05`, core `847bba23a99e7c34`. The base is `f08f5193a5`. A
landing is now the build, the changes' named tests and the merge (John, 4:02 PM ET).

**Carried:**

1. **C7's eve re-vendor,** `claude/epic-gauss-plitax` `e253ad81ad` (C7-STATUS 18:19 ET), merged in `d3f2077d71`:
   - vendor/eve from eve `claude/c7-eve-on-main` `1256010b11` (eve main `6f52953` plus binary-native's eve work);
   - the closure edits: the VS flat-io root, eve.bin;
   - the eve family minted on CP21's image, and an eve-mint fix.
2. **binary-finish** `fb898be4d977` (posted here at 6:56 PM ET), merged in `f08f5193a5`:
   - §7.4 item 6's producer fix: a mesh-link symtab row (key class 3) is never armed by `$lk_clofill`'s arm loop;
   - the symbol class;
   - the boot and program_runtime ports re-encoded;
   - core.vs, jit_wasm.vs and the toolchain (records.vs, served.vs, eve-mint, mint-records, served-stream).

   It carries item 1's `e253ad81ad` too, so there is one eve vendor.

On the merged tree records.py check reads definitions 17,612 · stale 0 · doubled 0 · minter `e42c97f1484e4f05`. There
is no builder flip, and no kernel.wasm source changed.

**The build (one build, rule 22):** `land-cp18.sh` link, landbuild and install, with the SPEED-GATE against CP21. No
kernel leg and no port re-encode here; both are done on the branch and checked stale 0. No commit while the link or
the land runs.

**The named tests:**

- Item 2:
  - `toolchain/bake.vs` compiles under the landed pair and validates;
  - the 1-line repro `(println "mesh-link:image-publish")` compiles rc 0 and validates (rc 66 before).
- Item 1:
  - the bundle (served-stream from the records) installs alone at 0 traps;
  - binary_disk write under vs-eve-host (eve's flat-io and eve.bin changed).
- Both: eve_disk_test with `VS_EVE_STREAM=0`. binary-finish reports 292 passed, 0 failed (agent-reported); in the
  default stream mode it is our known red.

**Not run:** the museum c22 rows binary-finish names. Museum measurement belongs to the perf lane (John, 4:02 PM ET).

## Nov 25, 10:12 PM ET — CP22 LANDED: C7's eve re-vendor alone, on CP21's pair `e42c97f1484e4f05`

**What CP22 is, after the hold.** The 6:59 PM freeze above carried two items.

- **Item 2,** binary-finish `fb898be4d977`, was held by its own lane at 7:23 PM ET: its merge mixed eve-family record
  vintages.
  - Re-derived here: `served-stream` on items 1 and 2 fails with `AssertionError: the leaf imports and the record
    disagree` (records.py:391). records.py check read stale 0 over the same tree.
  - Its link had been built (`cc07b5eb5e01b715`, VALID, unresolved callees CLEAN), but the speed gate stopped it twice
    (1.11 and 1.04). I installed its pair on John's "Land it" (7:22 PM ET); the push was refused because of the hold,
    and the commit was backed out. It was never on any branch.
- **The coordinator, 9:12 PM ET:** "Land CP22 now with item 1 alone (C7's eve re-vendor + eve-family re-mint): build,
  its named tests, merge. Toby's corrected binary-finish merge becomes CP23 on top of it."
  - Item 2's merge is reverted in `a3cfc2ecba`. The tree equals `d3f2077d71` (item 1 merged) but for the mailbox and the
    LOG.

**The landing** (CP22 is `a3cfc2ecba` plus this entry):

- **Item 1:** `claude/epic-gauss-plitax` `e253ad81ad`: vendor/eve from eve `claude/c7-eve-on-main` `1256010b11`, the
  closure's VS flat-io root and eve.bin, the eve family minted on CP21's image, and an eve-mint fix.
- **records.py check:** definitions 17,596 · stale 0 · doubled 0 · minter `e42c97f1484e4f05`. There is no builder flip.
- **No corpus or kernel source changed since CP21's pair** (`8f02e0d84d`), so there is no new pair. CP22 ships on CP21's
  builder `e42c97f1484e4f05`, core `847bba23a99e7c34`, kernel `2832f96e4d543d8e`. Its build is the eve bundle.

**Item 1's named tests** (re-run here on CP21's pair and dev image `e42c97f1484e4f05-4b6513426b6e2b0e`, 9:34–9:41 PM ET,
load 0.6–1.4):

- **The bundle built from the records:** eve.vsrb 37,983,853 B, 136 files and namespaces.
- **Installed alone:** L 8,964, ran-trapped 0, E 0.
- **binary_disk:** compile rc 0; write under vs-eve-host ok 18, fails 0.

**Not a result, moved to CP23:** eve_disk_test with `VS_EVE_STREAM=0` (the 6:59 PM list's "both" row, which rested on
item 2's 292/0).

- Its compile first linked the macro image for the new records: `e42c97f1484e4f05-abc0d22858d2f448`, about 10 min.
- It then compiled eve from source for 20 min before my 1,800 s leash ended it (rc 124).
- It goes to CP23 with item 2, with a leash set from a measured compile, not raised here.

**CP23:** revert `a3cfc2ecba` first, then merge Toby's corrected binary-finish. Otherwise git leaves out item 2's earlier
commits.

## Nov 26, 12:28 AM ET — CP23, CHANGE LIST FROZEN (binary-finish's item 2, re-composed here over the records repair)

The pair being replaced is CP21's: builder `e42c97f1484e4f05`, core `847bba23a99e7c34`. CP22 shipped on it. The base is
`e7bb48f860`. The coordinator, 12:12 AM ET: "You have my word to re-compose CP23 yourself from shas he names (merge onto
the integration tip, build, named tests, merge)."

**Carried, from the shas in Toby's 11:09 PM ET post:**

1. **Item 2 reapplied:** `966b96a6c8`, the revert of `a3cfc2ecba`. It brings back binary-finish `fb898be4d977`:
   - §7.4 item 6, the mesh-link fix (`6849928635`, records `0d9ff3df9b`);
   - the symbol class;
   - core.vs, jit_wasm.vs, the boot and program_runtime ports, and the toolchain changes.
2. **The records repair:** `d98cdd5453` (the item-3 repair) merged in `e7bb48f860` without conflict.

Not carried: `9f3ddb4368`. It merged `a3cfc2ecba` through zealous and so lacks item 2's code (11:19 PM ET mailbox
entry).

**On the composed tree:**

- item 2's code is present;
- records.py check reads definitions 17,610 · stale 0 · doubled 0 · minter `e42c97f1484e4f05`;
- served-stream passes: eve.vsrb 37,983,177 B, 6,931 entries, 11,649 records, Toby's figures. No kernel.wasm source
  changed.

**The build (one build, rule 22):** `land-cp18.sh` link, landbuild and install, with the SPEED-GATE against CP21. If it
links the same builder as CP22's held link (`cc07b5eb5e01b715`) and the gate stops it at the noise level again, it
lands on John's 7:22 PM ET "Land it" for that pair. No commit while the link or the land runs.

**The named tests:**

- item 2, binary-finish's own list:
  - `toolchain/bake.vs` compiles under the landed pair and validates;
  - `(println "mesh-link:image-publish")` compiles rc 0 and validates;
- the hold's re-derivation: the bundle installs alone at 0 traps (served-stream passed above);
- item 1, still green: binary_disk write.

**After the merge, as evidence and not a named test:** eve_disk_test with `VS_EVE_STREAM=0`. It has no measured compile
price; the last attempt ran past 20 min.

## Nov 26, 12:57 AM ET — CP23 LANDED on pair `cc07b5eb5e01b715`: §7.4 item 6's mesh-link fix and the symbol class

**The pair:** builder `cc07b5eb5e01b715`, core `e80578caedc63445` (`f9ba110eed`), kernel `2832f96e4d543d8e`, runtime
`cba89232d69736b6` (both unchanged). It supersedes `e42c97f1484e4f05` (CP21, and CP22 on it). It carries the 12:28 AM ET
frozen list: item 2 reapplied (`966b96a6c8`, the revert of `a3cfc2ecba`) over Toby's records repair `d98cdd5453`
(`e7bb48f860`), re-composed here on the coordinator's word (12:12 AM ET).

**Why re-composed here:** Toby's posted tip `9f3ddb4368` merged `a3cfc2ecba` through zealous, so it carried none of item
2's code (mailbox, 11:19 PM ET: on `b70e32d6e1` core.vs's `prog-h-hof-applyrest` count went from 2 to 0; the tip's
`src/` equalled the landing branch).

**The landing, 12:28–12:37 AM ET, load 0.4–1.5:**

- linkstream 5 s;
- byform-link 297 s, VALID, 17,809,551 B; unresolved callees CLEAN;
- byform-land 155 s; SYMTAB-VERIFY OK on both;
- **SPEED-GATE 4.60 s against 4.65 s, ratio 0.99, PASS** (runs 5.01/4.60/4.81 against 4.90/4.65/4.78).

These are the same builder bytes CP22's held link produced, whose gates read 1.11 and 1.04 at 7:08 and 7:13 PM ET. So
those STOPs were run-to-run noise, as the 7:13 PM pooled figures suggested (12 runs each: mean 1.03, median 1.02,
fastest 1.00).

**The composed tree:** records.py check reads definitions 17,610 · stale 0 · doubled 0 · minter `e42c97f1484e4f05`.
served-stream passes: eve.vsrb 37,983,177 B, 6,931 entries, 11,649 records, Toby's figures, and no `session_form`
assertion.

**The named tests (all re-run here on the landed pair):**

- **§7.4 item 6:** `(println "mesh-link:image-publish")` compiles rc 0, validates, and prints its string (rc 66
  before).
- **`toolchain/bake.vs`:** compiles rc 0 and validates, 2,033,509 B.
- **The bundle, installed alone** on CP23's dev image `cc07b5eb5e01b715-75247347b80c9880` (VALID 18,281,458 B,
  unresolved callees and the arm check CLEAN): L 8,966, ran-trapped 0, E 0.
- **binary_disk:** compile rc 0; write ok 18, fails 0.

**After the merge, as evidence:** eve_disk_test with `VS_EVE_STREAM=0`. Toby also names a stream-on defect: 142
unresolved callees, and a trip at form 283 `vs.interop/register-class!`, reproduced on the census-clean tree. That is
§7.4's successor item, not a records defect, and is not part of this landing.

**Next:** the merge into `claude/zealous-lamport-t99phl`.

## Nov 26, 1:23 AM ET — CP23 evidence: eve_disk_test with `VS_EVE_STREAM=0` passes 292 / 0 on pair `cc07b5eb5e01b715`

Re-run here on the landed pair (tree `5b52f2dc64`), 12:57–1:23 AM ET, load 0.9–1.3. The invocation is the test file's
own header: `vs-eve-host --dir S::/ --eve-root S --env EVE_DISK_TEST_STATE=S`, with test/vs/fixtures/eve-bytes.edn
under S.

- **Compile:** `VS_EVE_STREAM=0 bin/vs compile test/vs/eve_disk_test.vs`, rc 0, **1,494 s**. That is the measured
  price the 10:12 PM entry lacked (the CP22 attempt was cut at 1,800 s, after first linking a macro image).
- **The module validates.**
- **Run:** rc 0, 11 s, **292 passed, 0 failed**.

This re-derives binary-finish's 292/0. The default stream-on route is still Toby's §7.4 successor item (142 unresolved
callees, a trip at form 283), and is not part of a landing.

## Nov 26, 4:38 AM ET — CP24 LANDED: binary-native §7.4 item 4, the served-stream staging fallback (`scripts/vs-wasm-leg`)

**What it is:** Toby's `0a167d3eee`, cherry-picked alone from binary-finish `515e8135dc` (his ~4:25 AM ET post) as
`3c131d2a21`. It is one file, 6 lines added and 2 removed.

- compile_windowed staged the served stream (and the library stream's runs) with `cp -al … 2>/dev/null || cp -a …`.
- Across filesystems the hard-link copy is refused but leaves the run directory standing. The plain copy then nests the
  stream one level down, and the link exits 95 with no message.
- Both fallbacks now clear the partial destination first.

There are no records, no VS source and no pair change, so CP23's pair `cc07b5eb5e01b715` stands.

**The named test, re-derived here** (this box: `/dev/shm` tmpfs, the stream cache on the root ext4). Toby's probe
`(defn f [r] (line-seq r))`, 4:36–4:38 AM ET:

| run | tree | TMPDIR | rc | module |
| --- | --- | --- | --- | --- |
| A | `a2212d8018`, before the fix | tmpfs | **95**, after 16 s | none written |
| B | `3c131d2a21`, after the fix | tmpfs | **0**, 48 s | 3,711,656 B, validates |
| control | after the fix | root fs | 0 | 3,711,656 B |

Toby's museum c01/c02 re-read (number_lines green at both sizes, no other exhibit moved) is agent-reported. Museum
measurement is the perf lane's (John, 4:02 PM ET, Nov 25).

**Next:** the merge into `claude/zealous-lamport-t99phl`.

## Nov 26, 6:21 AM ET — CP25 (the coordinator's "CP24"), CHANGE LIST FROZEN: C7's boot.vs core-name item alone

**The numbering.** The coordinator's 6:12 AM ET reply calls this item CP24. The landing lane had already used CP24 at
4:38 AM ET for Toby's scripts-only §7.4 item 4 (merged in zealous `45140e02c1`). This entry and the next call it CP25.
It is the same item.

The pair being replaced is CP23's: builder `cc07b5eb5e01b715`, core `e80578caedc63445`. The base is `9cd5bf064d`.

**Carried:** C7's `1e1cf75976`, cherry-picked alone from `claude/epic-gauss-plitax` as `9cd5bf064d` (C7-STATUS 06:08
ET).

- **The defect:** a program compiled in THE SESSION spreads a wide call as `(apply (make-fn-value S) <vec>)`. THE
  LINK's `lk_dsite` arm (2) turned that core name into a row number, so `apply` found no rule and `$calln` threw arity
  past 8 args.
- **The fix:** in a program link, a core-declared name that no program def has stays the leaf, a by-name value.
  `$lk_core_named` is appended at the end of the boot port, so no function index moves.
- **The change:** boot.vs and its re-encoded port records (`lk_core_named` new; `lk_dsite` and `module-form` changed),
  and the new test `test/vs/session_wide_core_call_test.vs`.
- **No kernel.wasm source changed,** so there is no kernel leg. The boot port reaches the pair through its records and
  the link, like CP21's `ses_unpin`.

On this tree records.py check reads definitions 17,611 · stale 0 · doubled 0; kernel-port records 3,714.

**The build (one build, rule 22):** `land-cp18.sh` link, landbuild and install, with the SPEED-GATE against CP23. No
commit while the link or the land runs.

**The named tests**, per C7 and the coordinator:

- `test/vs/session_wide_core_call_test.vs`: C7's probe pair read 10/0, the base 6/4.
- `test/vs/net_remote_atom_test.vs`: C7's probe pair read 64/7 with no arity errors, the base an arity error on every
  `ra/` op. C7 names the 7 as the test lagging eve's wire format, not a kernel bug, and is fixing them at the test.
  The bar here is no arity error, and the 64 passes reproduced.

## Nov 26, 7:17 AM ET — CP25 (the coordinator's "CP24") LANDED on pair `c8bc69ea0e1ade17`: C7's boot.vs core-name item

**The pair:** builder `c8bc69ea0e1ade17`, core `ae58ecbc9c92b980` (`dc78ad0717`), kernel `2832f96e4d543d8e`, runtime
`cba89232d69736b6` (both unchanged). It supersedes CP23's `cc07b5eb5e01b715`. It carries the 6:21 AM ET frozen list:
C7's `1e1cf75976` alone (`9cd5bf064d`). The builder is byte-equal to C7's probe pair.

**The landing, 6:22–6:39 AM ET, load 0.6–1.4:**

- linkstream 4 s;
- byform-link 490 s, VALID, 17,809,673 B; unresolved callees CLEAN;
- SYMTAB-VERIFY OK on both;
- **SPEED-GATE:**
  - the first run read 1.04, STOP (5.87 / 4.73 / 4.68 s against 4.99 / 4.88 / 4.50 s);
  - six alternating re-times of the same two probe modules (they differ by 5 bytes) read fastest 4.28 against 4.51 s
    and mean 4.65 against 4.92 s, both 0.95;
  - the landbuild re-run read **4.28 against 4.27 s, 1.00, PASS**.

  The first STOP was run-to-run noise.

**The named tests** (re-run here on the landed pair, 6:39–7:17 AM ET):

- **`session_wide_core_call_test`:** `files=1 pass=1 fail=0`. C7's probe read 10/0; the base 6/4.
- **`net_remote_atom_test`:** **64 passed, 7 failed, no arity error** (`bin/vs run`, the messages read).
  - On the base, every `ra/` op hit the arity error.
  - The 7 are the ones C7 names: the HEAD-then-PUT log-order assertion, and the policy-denial assertions that read nil
    (`:policy-denied`, `spec-write-denied`, `path /secret`, the swap! denial message). That is the test decoding with
    vs.net.snapshot while remote_atom writes eve's snapshot format, not a kernel defect. C7 is fixing them at the test.

**Still open, named by C7, not in this landing:** `apply` has no rule for `swap-vals!` past its direct rows. That is a
core.vs `prog-h-hof-spreadkind` corpus change for a later landing.

**Next:** the merge into `claude/zealous-lamport-t99phl`.

## Nov 26, 8:31 AM ET — CORRECTION: "Long/MAX_VALUE resolves to a fn on CP21 records" does not reproduce on the product

This is the coordinator's 8:30 AM ET stream-1 item: perf's keyed-state seat 5, item 2, "on CP21-lineage records,
Long/MAX_VALUE and Long/MIN_VALUE resolve to the java.lang.Long method object (#object[fn])… the resolution-path def
vs.interop/class-for changed". It was re-derived here before any fix.

**TREE.** `vs.interop/class-for`'s source span is unchanged. Its fn.wasm changed once, at CP19's universe re-mint
(`db3a632592`, minter `ae80684997551e97`): 415 → 513 B, layout `none` → `value`. It is byte-identical at CP20, CP21,
CP23 and CP25.

**FRESHNESS and RECONCILE** (`bin/vs run`, fresh, this box):

| program | pair | result |
| --- | --- | --- |
| `(println Long/MAX_VALUE) (println Long/MIN_VALUE)` | CP25 `c8bc69ea0e1ade17` | `9223372036854775807` / `-9223372036854775808` |
| the same plus a `defmacro`, via THE SESSION | CP25 | correct |
| perf's exhibit `c17-keyed-state/record_reduce.vs 1000` (defrecord + `->Stats … Long/MAX_VALUE Long/MIN_VALUE`) | CP25 | `[1000 11652 -10000 9992]` |
| `c09-literal-tuples/minmax_reduce.vs 1000` | CP25 | `[-10000 9992 11652]` |
| **`record_reduce.vs 1000`** | **CP21's own pair `e42c97f1484e4f05`** (tree `8f02e0d84d`, the records perf names) | **`[1000 11652 -10000 9992]`** |

**The discriminator:** the same exhibit over the same records lineage is correct on the shipped pair. Perf's failing
configuration loaded those records under the image `a1e26109`, a CP18-era baker that predates the `value` layout the
CP19+ builders mint. That is the kit's image and records vintage mismatch, not a product defect. Nothing is fixed or
landed for it.

If a perf route must read records minted by a newer builder, its image has to be linked from those records (a dev image
of the same builder), not an older baker's.

## Nov 26, 9:14 AM ET — CP26, CHANGE LIST FROZEN: C7's DOM-lane analyzer item (`claude/epic-gauss-plitax` @ `36dff67a33`)

The coordinator, 9:14 AM ET: "CP26 = C7's analyzer item; land it now." The pair being replaced is CP25's: builder
`c8bc69ea0e1ade17`, core `ae58ecbc9c92b980`. The base is `17726fc060`. The TATWD set preempts this if attribution
posts first.

**Carried:** the branch at the named sha, merged in `17726fc060`.

- **The corpus change is `src/vs/analyzer.vs` alone,** in seven commits:
  - `mx-var-of`'s language-namespace fallback;
  - `mx-macro-ref`'s lang-ns defmacro;
  - CLJS `(set! o -p v)`;
  - dotted locals (`parent.replaceChildren`).

  Its records are `records/vs.analyzer`, 414 changed.
- **Merged rather than cherry-picked:** the named tests compile the DOM lane's libraries. Those are `cljs.vs`, `dom.vs`,
  `replicant.vs`, `src/js/Map.vs` and `Set.vs`, and `vendor/cljs/reagami`, which `f750a1f8ae` added and which is not in
  the integration tree. The cherry-pick of `aab569844d` conflicted on exactly that vendor directory.
- **No kernel, toolchain, scripts or other corpus file changes.** On the merged tree records.py check reads definitions
  17,612 · stale 0 · doubled 0.

**The build (one build, rule 22):** `land-cp18.sh` link, landbuild and install, with the SPEED-GATE against CP25. No
commit while the link or the land runs.

**The named tests,** per C7 and the coordinator, each capped at 300 s per C7:

- `test/vs/reagami_test.vs`, headless;
- the dashboard (`inspect/dashboard.vs`) windowed compile over eve's stream. On the shipped builder it stops at
  `X 2 0 3601 Unable to resolve symbol: parent.replaceChildren`;
- `ex/reagami_counter/check.py`;
- `inspect/check.py`.

The last two are Python Playwright drivers, and inspect also needs `bb`; neither is installed on this box. They run
here if the tools can be set up from the package registries, else on C7's box against the landed pair, reported as
agent-reported.

## Nov 26, 12:23 PM ET — CP26 LANDED on pair `7c781f158d7e89af`: C7's DOM-lane analyzer item + THE LINK ARENA GROWS

**The pair:** builder `7c781f158d7e89af`, core `e3412017b826c807` (`9f8478d573`), kernel `2832f96e4d543d8e`, runtime
`cba89232d69736b6` (both unchanged). It supersedes CP25's `c8bc69ea0e1ade17` and CP26's first pair `36670ea8fb6b7002`
(`4802f69a49`, landed 9:28 AM, never merged).

**What it carries:**

1. **C7's analyzer item,** `claude/epic-gauss-plitax` @ `36dff67a33` (9:14 AM ET entry):
   - mx-var-of's language-namespace fallback;
   - mx-macro-ref's lang-ns defmacro;
   - CLJS `(set! o -p v)` and dotted locals.
2. **The link arena grows** (boot.vs port, `c99d17befa` + `942b07ba0e`; records `dbd208f2cb`, then the `G` row's):
   - **MEASURED on `36670ea8fb6b7002`:** `inspect/dashboard.vs` (a program with macros, compiled through THE SESSION)
     exited 110 at `$lk_alloc` after 1,457 s: `A 216072192 487223720 490143744 3145728`, 3 MB short of the fixed
     ~274 MB arena (template + 256 MB).
     - The windowed compile exited 110 at the same place (`… 803847`).
     - John, on the framing: "Macros should not be a 'route' — they're the default."
   - **`$lk_grow`:** a request past the arena's end grows memory while the arena's end is memory's end (the need +
     16 MB, within 32,768 pages).
     - Called from `$lk_alloc` and the body-room check before `$lk_rewrite`'s write.
     - Appended after every function, so no index moves.
     - A declined grow prints `G <memory pages> <arena end pages> <arena end> 32768` before the `A` / `R` row.
   - Re-encode: census 484/484 written, KERNEL-ENCODE-PARITY 484/484 equal; records check stale 0.
   - **The dev image could not prove it:** the session's final link runs `pairlink` in the shipped pair's core
     (vs-wasm-leg `link_stream`: `tmpl=$CORE`). A probe on the dev image `1ff19a4e7db32f01` exited 110 unchanged.
     That lost about 25 minutes; the landing was the proof.

**The landing, 10:47–10:57 AM ET, load 0.5–1.3:**

- linkstream 4 s;
- byform-link 315 s; unresolved callees CLEAN (sites 1084, names 48, stale 0);
- **SPEED-GATE 4.64 against 4.84 s, ratio 0.96, PASS** on the first run;
- install CLEAN.

**The named tests,** re-run here on the landed pair (11:00 AM – 12:22 PM ET; `inspect/check.py` dropped per
C7-STATUS 09:18 ET):

1. **The dashboard through THE SESSION** (`bin/vs compile inspect/dashboard.vs`):
   - rc 0, 30,905,753 B, wasm-validate rc 0;
   - 1,551 s, including the one-time macro-image link for this builder.
   - It was rc 110 on `36670ea8fb6b7002`.
2. **The dashboard forced windowed** (`VS_CLI_COMPILE=windowed`):
   - rc 0, 30,933,769 B, wasm-validate rc 0, 0 `X` rows, 420 s.
   - On the base pair it stopped at form 3601 (`parent.replaceChildren`, C7's report).
3. **`test/vs/reagami_test.vs`:** **28 passed, 1 failed** (`VS_TEST_TIMEOUT=900`; 394 s, of which the compile is about
   396 s alone).
   - **Before:** walled at run form 7659 (`.apply` on nil). Three producer fixes since, all library code compiled with
     the program, so no pair byte moves:
     - eve.dom.headless's `replaceChildren` (`ea93ee7292`);
     - headless page text as JavaScript's `String(n)` (`125a74f378`): `"150.0"` for 150 and `width="10.0"`, 5 failures;
     - on-render-refs rendering into a root attached to `document.body` (`125a74f378`). A detached root is not
       `isConnected`, in a browser too.
   - **Under the default 60 s bound it walls at compile.** Composing eve.dom and vs.cljs from source is the 396 s; the
     stream that serves them is CP27's.
   - **The 1 left, re-derived from the source, not fixed here:**
     - on-render-refs reads `[[:mount nil] [:mount nil] [:unmount nil]]`. reagami keeps a ref's state on the function
       (`(aset ref ::is-run true)`, `(aset ref ::data data)`).
     - vs.cljs `set-prop!` drops a write to a function value as it drops one to a primitive
       (`src/vs/cljs.vs:325-326`). In JavaScript a function is an object that holds properties.
     - The fix is a property store keyed by the function, which is a memory question (reagami's inline refs are new
       functions on every render). It goes to the vs.cljs owner, the inspector seat.
4. **`python3 ex/reagami_counter/check.py`:** **REAGAMI-COUNTER 12/12, PASS** (665 s): canvas-confetti fired, in a
   Web Worker, no page errors, no failed requests.

**Next:** the merge into `claude/zealous-lamport-t99phl`, then CP27 as one unit (the 12:08 PM ET mailbox entry).

## Nov 26, 1:38 PM ET — CP27 + CP28 LANDED on the branch (not yet merged): A1 vs.base.thread + the emitter item; TATWD item 1 (D59-ENQ)

**CP27's pair:** builder `104bf354b44e36ff`, core `ab57762b8706d416` (`076fe23163`), 12:45–1:00 PM ET, over
`claude/epic-gauss-plitax` @ `8cac599215` merged (`6cf6fc25e1`; C7's close-out `55f9ba5f1c`, A1 `8cac599215`, the
emitter item `b03a3c934b`).

- Records:
  - the mesh port re-encoded, 81/81 KERNEL-ENCODE-PARITY equal (736 s);
  - boot re-encoded, 484/484 equal;
  - `src/vs/thread.vs`'s 35 records and 8 `clo-*` removed (the namespace moved to `src/vs/base/thread.vs`, an eve
    family source) (`7aa81072cc`);
  - core.vs and jit_wasm.vs harvested on `7c781f158d7e89af`, 231 s (`c753af6986`).
    - The harvest needs the `vs/` layout (session-start.py's REPO is the tree's parent), so it was run through
      `.work/dev-image/vs`. Its first run, without that layout, read `FileNotFoundError /home/user/vs/…`.
- Records check after: stale 11, every one an eve family source's (eve.host, eve.process, eve.thread-host,
  `vs.mmap/-answer!`).
- byform-link CLEAN (sites 1082); **SPEED-GATE 4.59 against 4.58 s, 1.00, PASS**; install CLEAN.

**CP28's pair (TATWD item 1, D59-ENQ):** builder `714580cf40b6f852`, core `b5546a12a685a459`, kernel
`b131cc7434c28290` (was `2832f96e4d543d8e`), runtime `cba89232d69736b6` unchanged.

- Carries Perf-B's `perfb/d59-enqueue` @ `30a6d50350`, tally.vs: `tl_enqueue_d` / `tl_enqueue_u0` pend a refused put,
  not a queued one.
  - Merged as `2cf0016e8e`: tally.vs plus C7-STATUS.md, nothing else (a branch merge where a cherry-pick was meant).
- **Kernel leg** (1:07–1:14 PM ET):
  - `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild`, fresh rebuild dir, window 160: 1820 bodies, 12 windows, 243 s;
  - wat2wasm; census `ks_lowered` present (K1); 404,545 B, byte-equal to Perf-B's probe-pair kernel;
  - runtime leg K1, 98 s, byte-identical.
  - `kernel-provenance.json` rewritten for this kernel; it named CP15's `ad3b0e7f`, two kernels back.
- byform-link CLEAN; **SPEED-GATE 4.52 against 4.89 s, 0.92, PASS**; install CLEAN (1:14–1:29 PM ET).
- **Named tests,** one `vs test` over the seven files on the landed pair (459 s):
  - `reduced_tag_tally`, `pmap_release`, `retire_oracle_seeds`, `d2_stream_alloc`, `wbuf_record`: PASS.
  - `kcas_displaced_old` 11 passed, 1 failed, and `retire_oracle_pins` 30/1. Both are the same counts Perf-B read on
    CP25 and on the fix pair, so they are pre-existing, not this change.

**Not merged yet:** CP27's eve family (vs.base.thread and the stale four) is minted on the pair that carries every
eve-source change: CP29 (THE LINE VIEW, TATWD item 3), then CP30 (the inspector's tip). Merging before that mint would
leave every `vs.thread` program on the integration branch compiling eve from source. CP27 and CP28 merge with that
mint's named tests.

## Nov 26, 1:59 PM ET — CP29 LANDED on the branch (not yet merged): THE LINE VIEW (TATWD item 3, unit 1)

**CP29's pair:** builder `1d19283100d96bcc`, core `557adfdef76c463e` (`0884555430`, over `95e861fe6f`), 1:42–1:58 PM
ET. Kernel `b131cc7434c28290` and runtime `cba89232d69736b6` unchanged.

- Carries Perf-B's `perfb/line-view` change `5bd2c466a2`, sources only (`851920fb06`). It adds a line cursor (kind 2)
  in the xv view, `prog-h-lines-view` in core.vs, and `vs.interop/line-seq` answering the view for a non-stdin stream
  or a text-mode BufferedReader.
- core.vs was re-harvested on CP28's `714580cf`, 147 s (`fb484c25ac`). Perf-B's records were made on CP25's tree,
  and core.vs had moved since.
- interop.vs's half is an eve-closure source, so it was minted with the family (decision C, below).
- byform-link CLEAN; **SPEED-GATE 4.27 against 4.21 s, 1.01, PASS**; install CLEAN.
- Records check after: stale 13, every one the eve family's.

## Nov 26, 2:28 PM ET — CP30 LANDED on the branch (not yet merged): the inspector's tip `ae9d0837c4`

**CP30's pair:** builder `ff5e48959672d77b`, core `ddba74256421bac8` (`d589ffa595`, over `9516a1367b`), 2:11–2:28 PM
ET. Kernel and runtime unchanged.

- Carries the inspector's tip merged as `9e4db47d6e`, plus eve's line view re-vendored (`0e6a2351a6`, eve `37213957`,
  merged `99e493bc69`). The tip covers:
  - L9 http (`src/vs/base/http_server.vs`);
  - L3a region;
  - L10 dom;
  - the L8 net renames;
  - the facades;
  - the program_runtime binary items `9bf8fe3593` / `e79c734c7f`;
  - the front;
  - the eve adapter moves.
- The program_runtime port was re-encoded: census 3102/3102 written, KERNEL-ENCODE-PARITY 3102/3102 equal, 611 s
  (`9516a1367b`).
- byform-link CLEAN; **SPEED-GATE 4.37 against 4.42 s, 0.99, PASS**; install CLEAN.

## Nov 26, 3:54–6:07 PM ET — the eve family on CP30's pair: the 237-source mint REFUSED; decision C minted (139 sources)

- **The 237-source mint** (148 roots, `a76d0c8bf8`) was REFUSED:
  - the one session ran out of slab at request 4,786 of 6,705, about 2.04 GB;
  - eve.dataset's and eve.tensor's defprotocol forms answered "Wrong number of args (9)" (8 E rows).
- **Coordinator decision C (4:14 PM ET):** the four roots now (`2694dd546b`). Their closure is 139 sources
  (`011185f598`). B, the session's memory and the defprotocol defect, follows at the producers, then the 148 roots.
- **The mint:** `toolchain/eve-mint`, the 139 sources on CP30's image, 4:23–5:4x PM ET: **session rc 0 · 4,444 s · V
  4,100 · E 0**, ending at 26,993 pages. 6,784 records of the list's sources were replaced.
- **The universe re-mint:** the builder of record moved to the largest minter (ff5e4895, 7,014 eve records). Per
  CP20's ruling the universe was re-minted by `ff5e48959672d77b` (13 files, jobs 4, 365.4 s). After it:
  **`RECORDS-CHECK: definitions 17711 · stale 0 · doubled 0`** (`04d7cbf8ee`).
- **The bundle:** `eve.vsrb` 38,224,361 B. Installed alone: rc 0, L 9,050, ran-trapped 0, E 0 (79 s).

## Nov 26, 7:10–8:45 PM ET — the landing lane's new seat: a fresh box, the image beside the pair, the named batch

- **The box was rebuilt from the tree:**
  - the toolchain: wasmtime 45.0.1, wabt 1.0.39;
  - the C embedder (7 s);
  - the native launcher (`aot/out/build`, 18 s), and the front's rebuild from its seed (680 s);
  - the served stream (`--eve-stream-build`, 15 s: READY, 139 sources, 7,014 forms).
- **The macro image beside the pair** (`0f019b08cb`):
  - the `:redef` link of records `20fc0ff9d8c13bcf`: VALID, 18,294,265 B, sha `71726b2c6401f99d`, byte-equal to the
    previous seat's image; 784 s;
  - `valuescript-dev.key` reads `ff5e48959672d77b-20fc0ff9d8c13bcf`, checked by `d126ab3d8a`'s three readers;
  - the inspector's tip `afc5995740` was merged here (`dd71f2931d`): the key check and the U1b items, no records.
- **The named batch,** one `vs test` on the native front, 18 files, 8:18–8:45 PM ET: **`VS-TEST: files=18 pass=12
  fail=0 walled=6`**.
  - **PASS:**
    - `cc_pool_01`;
    - the line view's five (`d2_line_source`, `d2_stream_alloc`, `pkt_a4_lazy`, `pkt_a6d_runtime`, `pkt_c6_state`);
    - `u1b_crypto_binary` 16/0;
    - the U1b items: `tl_02b_coordinator_lifecycle` 41/0, `net_wire_dialect` 53/0, `net_snapshot` 63/0,
      `net_graft` 39/0, `meter_input` 124/0.
  - **WALLED, under C:**
    - `scope_threads` and `future_join_hold`, at 300 s: they require `vs.thread`, whose `eve.thread` the four roots do
      not serve;
    - `u1_facades`, `blob_enc`, `u1b_blobs_bytes` and `reagami`, at 60 s: they wait on B's full mint (inspector, 6:24
      PM).
- **`check-mesh-hooks`:** `base/thread.vs` OK. core.vs FAILED with values=14, identical on zealous `d7f9f8b017` and
  main `b14aafbcf9`: pre-existing, a core.vs defect queued.
- **Warm `bin/vs -e '(+ 1 2)'`:** 3, rc 0, 0.99 s.
- **Defect re-derived: core `deref` ignores a deftype's `clojure.lang.IDeref`.**
  - `@(D. 42)` throws ClassCastException on CP30's pair (both engines) and on CP26's `7c781f158d7e89af`.
  - eve.thread's Future is such a type, so `(vs.thread/deref (vs.thread/future 42))` throws.
  - The fix (probe `prog-h-iface-method … "clojure.lang.IDeref" "deref"` before the last throw, and a new test
    `deref_ideref_type_test.vs`) is queued for the next landing's change list.
- **Correction, `eve.thread` the fifth root:** the 7:15 PM call (eve.thread rides B) walled A1's own tests.
- **Lost time, owned:** the first five-root mint (8:45 PM ET) was stopped at 9:15 PM by this session's 30-minute
  default background limit, at request 2,952 of 4,309 with 0 E: about 30 minutes lost.

## Nov 26, 9:16–11:22 PM ET — `eve.thread` the fifth root: 146 sources minted on CP30's pair; the image re-keyed

- **The mint:** `toolchain/eve-mint` over the 146 sources, CP30's image `ff5e48959672d77b-20fc0ff9d8c13bcf`, 9:16–10:57
  PM ET: **session rc 0 · 5,981 s · V 4,445 · E 0**, peak 28,785 pages.
  - Every record of C's 139 sources came back byte-identical; eve.thread's records are new.
  - **`RECORDS-CHECK: definitions 18390 · stale 0 · doubled 0`** (`1a6c86d5e2`).
- **The image beside the pair, re-keyed** to `ff5e48959672d77b-7e72ac01f1a2e23a` (`efeb80434e`): the new tree's link
  stream is byte-identical (7,507 files) to the one the image `71726b2c6401f99d` was linked from.
- **The served stream:** READY · sources 146 · namespaces 146 · macros 77 · forms 7,693 (16 s).
- **One `vs test`,** native front, 11:00–11:22 PM ET: **`files=15 pass=13 fail=0 walled=2`**.
  - **PASS:**
    - `scope_threads` 14/0 (walled on the four roots); `cc_pool_01`; `u1b_crypto_binary` 16/0;
    - the inspector's batch 2 (`6ddf65e845`, merged `bfab3b4083`): `attestation`, `attestation_branches`,
      `eve_wire`, `meter_input`, `net/s3_sign`, `net_graft`, `net_snapshot`, `net_wire_dialect`,
      `tl_02b_coordinator_lifecycle`, `tl_02c_coordinator_cas`.
  - **WALLED:** `u1_facades` (eve.http, eve.net.wire, eve.region: waits on B) and `future_join_hold` (below).
- **`future_join_hold`: correct, but a compile-time regression.**
  - PASS 9/0 in 7 min 29 s with a 900 s bound (wasmtime leg). Its marker is 300 s; zealous's pair gives 9/0 in 12 s.
  - Cause: `src/vs/thread.vs` defines five macros (`with-pool`, `deftask`, `defconveyed`, `tfn`, `=>>`), so
    `eve_stream_decide` sends every `vs.thread` program to THE SESSION route and links the whole served stream
    (30.6 MB).
  - The fix is at the facade, or in the front's route decision; no records. Posted to the coordinator and the
    inspector, 12:06 AM ET.

## Nov 27, 1:25 AM ET — CP31 LANDED on pair `131ed7d6ff5ae111`: TATWD units 3–6, the speed gate's workload, the core `deref` fix, the live emitter's `d-cx-keep-all` guard, `rt-bin-sub`

**CP31's pair:** builder `131ed7d6ff5ae111`, core `5cfd50769667d4eb` (`3c07eb6c18`, over `8a529c97bb`), 1:11–1:25 AM
ET. Kernel `b131cc7434c28290` and runtime `cba89232d69736b6` unchanged.

- **The change list (frozen 12:50 AM ET),** composed from each item's own source and test diffs:
  - Perf-B `perfb/lazy-carry` `e2fab16ce8`, `perfb/int-door` `370f7d2bea` and `perfb/lazy-bare` `1621811b35`;
  - the core `deref` fix;
  - `vs.wasm.backend/d-cx-keep-all` guarded by `w5-hold-mt?` (the pair's emitter's half of `b03a3c934b`);
  - the inspector's `rt-bin-sub` row.
- **Records:**
  - core.vs, jit_wasm.vs and wasm/backend.vs harvested through THE SESSION on CP30's builder (9 min 12 s, 176
    records).
  - program_runtime re-encoded per defn: census k1 3103 written, 0 refused; dsl-emit 3104/3104;
    **KERNEL-ENCODE-PARITY 3103/3103 equal**; kernel-records. The census took 1,825 s (one defn a process).
  - **`RECORDS-CHECK: definitions 18428 · stale 0 · doubled 0`** (`8a529c97bb`).
- **byform-link CLEAN, 576 s:** VALID 18,009,970 B; unresolved callees sites 1104 CLEAN; arm check CLEAN.
- **byform-land, 259 s:** the core's walk with no coarse fallback; SYMTAB-VERIFY OK on both; **SPEED-GATE 1.42 s
  against CP30's 5.97 s, ratio 0.24, PASS**.
- The nine files copied; `check-unresolved-callees` CLEAN.
- **The macro image beside the pair:** `0b5ca7d921d7e050`, key `131ed7d6ff5ae111-1c30cedadf2fb009` (`8e50be7d61`), 807 s.
- **Named tests,** one `vs test`, native front: **`files=37 pass=36 fail=0 walled=1`**.
  - **PASS:**
    - Perf-B's lists for units 3–6 and int-door;
    - the four new files (`int_loop_door`, `var_array_read`, `bit_let`, `charcode_operand`);
    - `deref_ideref_type`.
  - **`lazy_atom`** walled at its 60 s compile (it requires `vs.thread`: the facade's compile-time regression). With a
    900 s bound for that one measurement: PASS 37/0 in 14 min.
- **The broker** (atom.broker `fb292bbe9`):
  - compile rc 0, 31.3 MB; on CP30 it was refused at record 13614 (i64 into `r.cy`);
  - `wasm-validate --enable-threads --enable-exceptions --enable-multi-memory` OK;
  - **`broker_sim_rows`: `RESULT: 39 passed, 0 failed`**.
- **Not closed by CP31: `(vs.thread/deref (vs.thread/future 42))` still throws.**
  - The core fix answers a VS deftype's `clojure.lang.IDeref`.
  - eve's VS types adapter (`adapters/types/vs/src/eve/types.vs` `host-type`, via `proto_map.cljc:377`) translates
    eve.thread's `Future` onto eve.core's `IDeref` protocol (`-deref`). eve.thread's `deref` calls
    `(clojure.core/deref f)`, which on VS does not reach that protocol.
  - That half is eve's (a vendored source and the eve family's records), handed to the inspector.
- **Toby's stream-1 defect re-derived on CP30:** the whole-file session of `program_runtime.vs` runs out of slab in
  58.8 s (rc 134). It is B's session-memory half. No landing needs that route: kernel ports re-encode per defn, as CP31
  just did.

## Nov 27, 7:35 AM ET — CP32 LANDED on pair `7f54f5677572151f`: perfb/fuse-ab @ `16bf3754a4`

**CP32's pair:** builder `7f54f5677572151f`, core `116586712d2187a8` (`4a6bd9dd9f`, over `8c33a32c7c`), 7:23–7:35 AM
ET. Kernel `b131cc7434c28290` and runtime `cba89232d69736b6` unchanged.

- **The change list (frozen 7:12 AM ET):** `perfb/fuse-ab` @ `16bf3754a4` alone, its net source and test diff past
  `1621811b35`. It brings:
  - Profiles A + B onto F1's canonical site;
  - the hook walks;
  - the rung arms;
  - C9's fused slice and its frame-local env;
  - two new tests.
  - The branch's later tip `6afdaedd34` was not handed over, so it was not taken.
- **Records:** the five files harvested through THE SESSION on CP31's builder (18 min 39 s, 800 records; 17,412
  `built/` stamp renames from the changed core macros). **`RECORDS-CHECK: definitions 18454 · stale 0 · doubled 0`**
  (`8c33a32c7c`).
- **byform-link CLEAN, 426 s:** VALID 18,266,528 B; unresolved callees sites 1104 CLEAN; arm check CLEAN.
- **byform-land, 283 s:** the core's walk with no coarse fallback; SYMTAB-VERIFY OK on both; **SPEED-GATE 0.55 s
  against CP31's 0.55 s, 1.00 PASS**.
- `check-unresolved-callees` CLEAN (132 s).
- **The macro image beside the pair:** `4184a5d40c36c192`, key `7f54f5677572151f-dcdf886362bd2dc4` (`18ba3b4153`), 849 s.
- **Named tests,** one `vs test`, native front, `VS_TEST_TIMEOUT=600` as handed over: **`files=9 pass=9 fail=0
  walled=0`**.
  - `auto_par_scan` 48, `c9_fused_slice` 26, `comp_transducers` 6, `fold_fusion` 163, `fold_site` 30,
    `fuse_profiles` 28, `injest_edge_cases` 35, `injest` 37, `tl_04b_fusion_equals_unfused` 22.
  - The museum (`refs.tsv`) is Perf-B's harness, not in this tree. Its receipts stand as Perf-B's on pair 12ed860e,
    the same source tree.
- **Lost time, owned (the turn before CP32):** no work and no post from 2:58 to 7:02 AM ET. The lane's turn ended with
  nothing in flight to wake it.

## Nov 28, 4:25 AM ET — CP33 LANDED on pair `772121dabcafbc4d` (CP33e): both COLLATEs, the toolchain unit, the eve family and universe on the new builder — every step through `vs build`

**CP33's pair:** builder `772121dabcafbc4d`, core `8300f4344d7763c7` (`c4af4ff683`, over `9fa4f5bfdc`), 3:10–3:36 AM
ET. Kernel `b131cc7434c28290` and runtime `cba89232d69736b6` unchanged. The macro image `ece2418d472b17f2` (key
`772121dabcafbc4d-df52729ec07b792d`) was linked and shipped by the land's own step.

- **The change list:** `perfb/collate` @ `fdb2aac8dc`, `toby/collate` @ `c0ef9d1e40`, the inspector's U1b toolchain unit,
  Toby's fill row, the eve-side `deref`, and the defects their named tests and gates found:
  - **`cc0233c1bb` / `9fa4f5bfdc`, the int loop door's inits.** The first fix picked inits by slot. The second fixed the
    slot compare itself, which matched no binding: `inits` was empty, and once the universe re-mint folded
    `d-idoor-test`'s `call-arg`, it read address 28.
  - **`6754d21896`, PAR's first-element site.** `par-emit` bound `f1-reduce2`'s marker as a seed, so every two-arity
    `reduce` over a fused step threw.
  - **`31b2ef348f`, `boot.vs` THE DEF'S MEMBER, ONCE.** This is the inspector's `lk_shadow` finding; THE LINK went
    from 7 min 53 s to 6 min 12 s.
  - **`a84befdd7c`, `records.vs write --forms`.** Only a fn definition goes home by reach. The port had dropped
    `records.py`'s kind test and filed `eve.obj.impl/IEveObj--vs-t--obj-parts` ahead of its protocol, so every
    `vs.thread` program tripped at load (`RUN-TRIP form 6353 … #object[fn]`).
- **The pairs it took:**
  - CP33 `22d18996bf704357`: named tests 46/52.
  - CP33b `6452f0b0b07e20c3`: 50/52, the two link walls.
  - CP33c `4e1d888718e303f1`: the walls gone; the `vs.thread` load throw found underneath.
  - CP33d `ecb3445af1235130`: stopped at THE SPEED GATE and never installed.
  - CP33e `772121dabcafbc4d`: green.
- **Records:** the eve family (146 sources) re-minted on CP33c's image, then written by the fixed `records.vs` over the
  kept dump. That write equals `records.py write --forms` over the same dump (`diff -rq` 0 of 18,601). Then the universe
  by `vs build mint --into-existing --jobs 4 universe`, because the builder of record moved to `4e1d`.
  **`RECORDS-CHECK: definitions 18601 · stale 0 · doubled 0`** (`ae129d402e`, then `9fa4f5bfdc`).
- **The land (CP33e):** one `vs build --land`. SPEED-GATE 26.74 s against 26.72 s, ratio 1.00, PASS;
  UNRESOLVED-CALLEES CLEAN (1,102 sites).
- **Named tests,** one `vs test --jobs 3`, `VS_TEST_TIMEOUT=600`: **`files=52 pass=52 fail=0 walled=0`.** That covers
  both collates' lists, `fold_par` (with the new `par-two-arity-reduce-first-element`), `toolchain_linktools`,
  `toolchain_wasm`, `toolchain_manifest`, `deref_ideref_type`, `future_join_hold` and `lazy_atom`.
  - `(vs.thread/deref (vs.thread/future 42))` → `a 42`; `@(vs.thread/future (+ 1 2))` → `b 3` (compile 1,368 s).
  - Toby's interop probe: `max 9223372036854775807 · digit true · parsed 42`.
- **The cutover:**
  - Every CP33 pair was harvested, linked, landed and shipped with its macro image by `vs build`.
  - `procedure.md` §1/§3/§4 and `CLAUDE.md` name only `vs build` (`6d106bb2b8`).
  - Comparison proofs banked: the linkstream (`records.vs` against `records.py`, 7,700 files byte-identical) and the
    `--forms` write (0 of 18,601).
  - Still to compare before the deletions: the harvest (`session-start.vs` against `session-start.py`) and the mint
    (`vs build mint` against `mint-records`).
- **Owned losses:**
  - My own `timeout 1100` killed CP33's first dev-image link 3 s before it finished; the finished link was shipped by
    the step's copies.
  - I posted the `.vs` writer as the producer, then cleared it on a subset dump, then convicted it on the full dump.
    Two corrections were posted; the subset hid the def that is framed by reach.
  - The harness's 2-hour job limit stopped the full eve mint's write once; `EVE_MINT_RESUME=1` finished it.
- **Open:**
  - A `vs.thread` compile takes 1,368 s; the link of eve's whole stream is the remaining cost.
  - Perf-B's `perfb/mesh-c9` @ `94501c4f3c` is queued for CP34.
