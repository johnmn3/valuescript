# cohost compiled into VS, as eve is — and eval that compiles

Moved here from specs/cohost-in-vs/PLAN.md in the 2026-12-04 top-level cleanup (its history: `git log --follow`); its paths
are rewritten to the new layout, deleted material is cited as valuescript@ebbdac9e7:<path>.

Written 2026-12-04, ~9:30 AM ET. Repo `johnmn3/valuescript`, branch `claude/beautiful-euler-4a2vht`. Operator, this
morning: "cohost needs to be fully vendored in, like eve, and be a compiled in part of VS, at the source level, so that
core.clj on cohost on vs is a fully embedded part of vs" · "'interpreted mode' is a breakage … It is a fallback mode for
other situations. You need to fix this so that these tests don't even have to think about 'interpreted mode'." The
model is eve's (`valuescript@ebbdac9e7:specs/eve-surface/EVE-IN-LANDING-PLAN.md`, E3–E4 as landed): vendored sources minted ONCE into records
through THE SESSION, a program that requires them links them as its served stream, nothing compiled per program.

## 0. Where it stands (measured this session, valuescript 9f160dd70, pair 40da2138f0218288, native vs-aot)

- cohost is vendored as sources only (`vendor/cohost`, cohost.cljc). The boot rig (`scripts/cohost-boot`) compiles
  cohost's VS adapter and policy into a program (~45 min build) and loads `cohost.rewrite`, `cohost.shim`, `cohost.boot`
  and all 721 forms of stock `core.clj` at RUN time through `eval`.
- `eval` in a running program has one provider: the REPL's closure evaluator (`src/vs/repl/session.vs:437` installs it
  as core's `" vs-repl"` hook; `src/vs/repl/eval.vs:1-9`: "Nothing is compiled to wasm"). So the booted core, and every
  form cohost evaluates, runs interpreted: boot 144.9 s; a `loop` defined through eval 17 µs an iteration against
  0.65 ns compiled (src/hosts/cohost-boot/BENCH.md).
- What compiles to native at run time today is THE SESSION over the dev image on the native embedder (dynamic-link ABI;
  `docs/chicory-selfhost/STATUS.md` C4/C8). Nothing inside a running program can reach it: the ABI's `vs.load` import
  group (`docs/dynamic-link-abi.md` §1) is called by nothing in the tree, and the embedder loads only at the image's
  read point, between requests. `docs/release/DEV-LOOP.md` §6 item 1 names the same gap for the REPL/IDE path.
- cohost's own compiled route on VS existed as tooling in the parfuse lane: boot once, record, emit stock core.clj as
  cohost rewrote it as a VS program (`valuescript@ebbdac9e7:specs/fold-fix/cohost-parfuse/boot/emit-cp.repl`; 657 forms, 128 dispatchers,
  0 failures on 2026-11-16), `vs compile` it. Never vendored, never minted, never served.

## 1. The scoreboard

1. the booted core's execution mode: interpreted → compiled records (no `vs.repl.eval` frame under a stock core call);
2. cohost's bench in cohost.bench's shape (stock core vs VS core, both compiled): same-path geomean today 5.2 over 7
   workloads with BOTH sides interpreted; target: both sides compiled, the number reported whatever it is;
3. a program's runtime `eval`: interpreted → compiled and loaded natively where the host loads modules (the
   interpreter only where it cannot), measured by the same loop's per-iteration time;
4. boot: 144.9 s interpreted → no boot at run time (the core is linked), and the time to first stock call reported;
5. regressions: the speed gate (tolerance 1.034) and a program not requiring cohost unchanged.

## 2. Units, in order

### K1 — THE CORE, emitted as source: `vendor/cohost-core/`
The emitter becomes a stage of the rig (`toolchain/cohost-boot.vs emit`): boot with `:record? true`, emit
`cohost.core` (and the shim dispatchers) as a `.vs` source, written to `vendor/cohost-core/src/cohost/core.vs` with a
`PIN` naming cohost's commit, core.clj's sha256 and the builder that emitted it. The emitted file is vendored source,
regenerated only when one of those three moves (eve's PIN rule). The emit runs once per pin, at build time.
Done bar: the file compiles with `vs compile` as a program prelude and `(cohost.core/reduce + (cohost.core/range 10))`
answers 45 compiled.

### K2 — THE FAMILY: the served stream takes families, eve and cohost
`toolchain/eve-closure.txt` and the `eve-stream-*` code in `src/vs/main/build.vs` generalized to a list of vendored
families (eve, cohost), each a closure list + a PIN + its records, one mechanism. cohost's closure: the runtime closure
of `cohost.core` (adapter, hosts/vs, vs_core_fns, policy, shim and its requires) plus rewrite and boot (a program that
loads a further stock library through cohost needs them), in dependency order.
Done bar: eve's probes (at.vs) unchanged; the family list read by both mint and serve.

### K3 — THE MINT: cohost's closure and the emitted core minted into records
`vs build eve-mint` generalized to `vs build family-mint <family>` (one source form a request over the macro image,
the tool eve's records came from). Records check `stale 0 · doubled 0`.
Done bar: records for every file of the cohost family; a program requiring `cohost.core` links them as its served
stream with no cohost source compiled (no session V rows for cohost's files).

### K4 — COMPILED EVAL: the runtime compiler compiles
(a) the native embedder serves `vs.load.module` (§1 of the ABI: compile the bytes, resolve by §3, instantiate, publish
by §4, run a form record) on the calling thread, at any time — not only at the read point; (b) the image declares the
group with a loud `.vs` fallback; (c) the `" vs-repl"` hook's `:eval` / `:load-string` / `:load-file` analyze and emit
through THE SESSION's compile in the running image and load each emitted record through `vs.load.module`; the REPL's
evaluator only where the group is absent (hosts that cannot load modules). Kernel / corpus changes land per
procedure §3, one landing carrying every change (rule 22).
Done bar: in a program on vs-embed-native, `(eval '(defn f [n] (loop …)))` then `(f 100000)` runs at the compiled
loop's speed (scoreboard 3); the REPL tests pass on both routes.

### K5 — THE RIG AND THE BENCH on the compiled core
The rig's program requires `cohost.core` from the served stream (no run-time boot of core.clj); the bench runs
cohost.bench's shape: each case compiled once in a namespace over the stock core and once over VS's core.
Done bar: scoreboard 1, 2, 4 measured and written to src/hosts/cohost-boot/BENCH.md; the 13 checks answer from the linked core.


### K6 — THE DEFAULT CORE: every program on cohost's core.clj
(operator, 2026-12-04: "make cohost's core.clj semantic boot up the default for `bin/vs` and all its tools, so that
they all run on core.clj"; "The parfuse design was driving towards making cohost's clojure the default load surface
for vs".) The parfuse decision (valuescript@ebbdac9e7:specs/fold-fix/cohost-parfuse/LOG.md 11-16 4:20 PM ET): clojure.core is cohost.core;
the analyzer reads cohost.core as clojure.core where it fuses (U1, analyzer.vs `f1-core-ns-name?`, landed CP1); VS
keeps its macros and special forms, the compiler's vocabulary. Mechanism, in the front only (no corpus change): the
read point (`vs.main.compose/read-source`) writes one `(:require [cohost.core :refer [<its public functions>]])` into
the ns form of a source on the surface — a referred name wins over core in the analyzer's order (defs, refers, core) —
and the family is served from its records (K2/K3). Names the source keeps for itself are left out (its
`:refer-clojure :exclude`, its other refers, its own defs). Off the surface: the families and their closure, the
compiler's tree, `.cljs`, and `VS_CORE=vs` (the opt-out).
Stage 1: programs, their libraries and the root `toolchain/*.vs` tools. Stage 2: the front (`src/vs/main`,
`src/vs/toolchain`) once a front compiled on the surface builds itself.
Done bar: a program using bare core names answers from cohost.core (its module names `cohost.core/…` rows); the
named tests pass on the surface; the cost of a program's first run and of the bench's cases measured and written here.

## 3. Out of scope (named)
http-kit / cohost separation and SHIM-CENSUS.md stay untouched (operator). The map / frequencies native slowness
(18 µs an assoc compiled) is measured, not part of these units.

## 4. Results (newest last)
- 2026-12-04 10:5x AM ET — K1: vendor/cohost tracked (f8a6d9ab741); cohost.core emitted by THE CHUNKED EMIT (4 sessions
  over form ranges + an assembly; one session ran the slab out, exit 134) and vendored with its PIN (49c9072cf49): 544
  forms, 126 dispatchers, failures 0.
- 12:30 PM ET — the merge landing (main 482a9350e43 into the lane): pair 59bc8b7942692947 / core 12feee9753e6905c,
  kernel K1 1c35d363, runtime cba89232, dev image aeed13d3cbc78b6c, named tests 4/0 (7033047eeae). Two land runs
  stopped at the speed gate on noise (1.06, 1.08 — the probe had shrunk to ~10 s); timed alone the new pair was the
  faster (receipts/speed-gate-merge-landing.txt). The gate's workload went back to the ruled ~30 s (3283ed6436f) and
  passed at 1.03.
- 12:3x PM ET — K3 mint started: `vs build eve-mint <tree> toolchain/cohost-closure.txt records .work/cohost-mint`.
- 2:33 PM ET — K3 done (f59b5941f64): the cohost family's records, stale 0 · doubled 0 (22,953 definitions, +3,944),
  its 14 sources on toolchain/eve-closure.txt. Three defects found and fixed on the way: (1) cohost's .cljc read in the
  clj dialect took cohost.io's :clj arms (fc55d9703dd: a #vs/dialect "vs" request per cohost source in the mint;
  read-dialect answers "vs" for cohost's roots); (2) the shipped pair's mint read 3,999 records unverified — a fresh
  file's records are valid only from the builder of record (4e1d888718e303f1), so the mint ran on its landed dev image
  (worktree at 9fe724c4f9f); (3) a nested eval (stock definline's expansion-time eval) was recorded as eight bare
  top-level fns whose closures no record carries (lib.repl quiet eval hook 2d7bebb67c5, re-emit 27f2aff40b0: exactly those 8
  lines gone). Open, named: the prebuilt engine pack ships vs-embed-native without jar.path + modc/; a lone
  `#vs/dialect` tag at a request's end traps the image.
- 3:xx PM ET — K2 checked: a program requiring `cohost.core` (`(c/+ 1 2) (c/str …) (c/reduce + (c/range 10))
  (c/assoc {} :a 1)`) answered `K2: 3 ab 45 {:a 1}` from the served family on the native route (VS_UPGRADE=1 front).
  Cost, measured on this box: cold 22m14s (the family's stream minted, then ~18 min of vs-aot building the 23 MB
  program module, which carries the whole family); the same program again 1.4 s; a changed program (`(c/+ 1 3)`) 3m09s,
  all of it the native build of the program module. The family is linked into each program, so each new program pays
  the family's native build. That is the cost K6 has to remove.
- 5:4x PM ET — K6 stage 1 landed in the front (34d644a550c; VS_CORE forwarded 74624f1f016): a program's namespace
  refers cohost.core's public functions (646, measured by the probe: `vs.main.read/core-publics`). First run on the surface tripped `RUN-TRIP form 6015
  cohost.core/alter-var-root`: 13 cohost.core variadic fns (alter-var-root, array, bound?, check-valid-options,
  merge-with, printf, sorted-map, sorted-map-by, sorted-set-by, thread-bound?, update-in, vary-meta, with-bindings*)
  had their meta record and no fn record. Cause: the records writer matched a `\x01va` fn record to its var as
  `<name>` or `<ns>/<name>`, never as the `va<ns>/<name>` the V rows print for these vars, so the record stayed in a
  later request's form group under another unit's name. Fixed c1a358661ad; the family re-minted over the K3 session
  (6a007aae650): definitions 23,003 (+50) · stale 0 · doubled 0.
- 2026-12-11 (cohost / Grok Bot, branch `grok/k6-um-1211`) — K6 re-applied over main 0b3ad8fd4e0 (73e1854caf5: the
  deferral's six commits reverted; 440 of 458 non-record files equal hopeful-fermat, 18 carry main's later changes).
  Fixed at their producers: resolve's fn-valued vars mint no closure in the core (c3b595f5257: the minter is the
  analyzer's, installed as THE SERVICE ARM's fn); src/vs/base/bin.vs keeps the marker; cohost.core re-minted
  (057b3c44c5c: a952af5241e had dropped its 48 rest-arm fn records, so the build tool composed on the default core and
  its link left cohost.core/update-in & co. unresolved — measured, probe1 9:53–10:21 AM ET); the naming
  (420bfd0cc27: `#'clojure.core/map`, one var for `map` and `clojure.core/map`). Measured on the default core before
  the naming fix (9:46 AM ET): `(str #'map)` = `#'cohost.core/map`, the two resolves different vars. A program's
  first `vs run` (p1.vs, the K6 front just built): 6 m 53 s; the same file again: 1 m 53 s (no run cache hit) —
  owed: the 1-second bar. Not yet measured: the walk with the new records, the 14 tests, usermanager.
- 2026-12-20 (K6 lane, branch `claude/dreamy-meitner-3h03ct`, pair e08b72a305d97469) — measured on this pair:
  usermanager-example serves 4/4 (GET /, /user/list, /user/form, POST /user/save on :8080); its first `vs run` ~35 min
  end to end (the harvest refused at the slab and fell back, the compile ~12 min, the link ~6 min, the family's gcc the
  rest), its second launch 11.2 s (instaparse's grammars built at load, 29 of 43 busy samples). `vs -e '(+ 1 2 3)'` 6 in
  27-31 ms once the evaluator snapshot exists. The named tests (K6-SCOPE §4): under `vs test`, 9 of 14 files pass, 723
  passed / 9 failed; `vs test` and `vs run` answer differently for one file (pkt_d1_ns 45/1 against 35/11), so the
  surface is measured with `vs run`. After the host adapter's fixes (namespace fns, runtime var roots, classed
  exceptions, tagged classes; family re-minted), `vs run` of the five that failed: pkt_a5_vars 42/0, pkt_a5_dynamic 74/0,
  collate_a5a2smap 67/0, pkt_d1_var_surface 29/2, pkt_d1_ns 40/6 (was 18 failures, now 8). The eight are VS core's:
  a cohost.core var served from records is in neither cohost.core's interns nor the registry's rows (its fn value is
  the var block's +36), so prog-h-ns-own "clojure.core" answers the language's var and a surface `resolve` answers nil
  (5); prog-h-has-root? reads only the row and the flags (1); ns-unmap leaves a refer and a row answering (2).
  usermanager on b0ab8bdf857 (the adapter's fixes): 4/4 on each of four launches; the clean launch 11.5 s. Two launches
  repeated whole work (measured, um201/um202): launch 2 (27.4 min) — the family re-mint moved the records tree's id, the
  committed dev image's key no longer named it, launch 1 linked a new box image at 9:11 PM ET and filed its compile
  under the old image's run-records key, so launch 2 found none (a landing re-keys the dev image with its records);
  launch 3 (30.1 min) — the installed front rebuilt itself over the changed family sources, and the program's compiled
  link missed under the new front. A launch after a launch that compiled is 11.5 s.
- 2026-12-21 (K6 lane, branch `claude/dreamy-meitner-3h03ct`, pair d3831ba2b7643aee, dc3b66146bf) — the core landing
  (8511f4b3cf5, 01fac36db56, 8cfe5eef79c: refers of a served namespace resolve, a served def has a stored root, ns-unmap
  unmaps; speed gate 13.24 s against 13.22 s, ratio 1.00; records check stale 0 over 31,645 definitions) and the REPL
  evaluator's doors (dc3b66146bf). Measured on this pair: the five named files that failed, under `vs run`:
  pkt_d1_var_surface 30/1, pkt_d1_ns 45/1, pkt_a5_dynamic 74/0, collate_a5a2smap 67/0, pkt_a5_vars 42/0 — 258 passed,
  2 failed (was 8). The two are `(= #'clojure.core/inc #'clojure.core/inc)`'s identity of a referred var with the
  language's (Var/find, ns-resolve of clojure.core answering cohost's var), which needs a "cohost.core has loaded" guard
  first: the shim's own host lookups go through the same path. usermanager-example 4/4 on both launches: the first
  `vs run` 26.3 min to 8080 (the harvest session trapped at load 275 of 289 — `unreachable`, exit 134, 20,406 records
  loaded, 10 min — then the run's session compiled the program, ~12 min, the native build the rest), the second 11.5 s.
  `vs -e '(+ 1 2 3)'` 6 in 40 ms on this commit's evaluator, and `(get m k)`, `(nth v i)`, `(str a b)`, conj!, assoc!,
  reset! 39-44 ms: before dc3b66146bf each raised in the evaluator ("Unable to resolve symbol: vs.core/rt-str2-door",
  the analyzer's doors had no row there) and took the compiled route, `(str "a" 1)` 435 s. The first `-e` at a new
  commit builds that commit's evaluator (178 s here; on a fresh clone the engine pack carries it).
