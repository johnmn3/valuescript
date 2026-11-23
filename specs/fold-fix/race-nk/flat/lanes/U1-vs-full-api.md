# U1 — the VS flat map, full API (wave 1; PLAN.md unit 1)

**Repo / worktree / branch:** valuescript, `/home/user/w/wt/u1`, local branch `flat-u1` (from 1brc-race-nice-keller at
the R7 landing). Read first: the parent `/home/user/atom.broker/CLAUDE.md` conduct rules (the vs/ CLAUDE.md is in
your worktree), `lanes/README.md` (your rules), `../DESIGN.md` (its "Revised" section), `../PLAN.md`, and the
race-nk LOG entries from "VSF PROBE" onward (`specs/fold-fix/race-nk/LOG.md`).

## Where it stands (R7)

- `src/vs/core.vs`, section `RACE-NK VSF: THE FLAT MAP` (flat-map? ~line 17456, flat-map->map ~17518): a
  `vs.core/FlatMap` is a struct of two string leaves — CHUNK, an eve EVS1 packed chunk (KMAP root, utf-8 key COL,
  VEC of i64 COL tuples, keys in eve key-byte order), and ORDER, n u32 row indices in the HAMT's own iteration order.
  Core has: flat-map?, flat-map (ctor), flat-map-geom, flat-map-count, flat-map-key, flat-map-row(-g),
  flat-map->map (the HAMT), flat-map-get (binary search). Built only by the ROW helpers' `__row-flat`
  (`src/vs/analyzer.vs`, `rd-tpl-vsf`).
- `src/vs/analyzer.vs`, `RACE-NK VSF: THE CURSOR SITES`: the ROW site's def is a deferred def of kind "flat"; a root
  form whose every read is a cursor site (mapv over entries, reduce over vals / (map g (vals m)), count, get) reads it
  raw; ANY other read is preceded by the force (`rd-force-form`'s flat arm → `vs.core/flat-map->map`). So today no code
  but those sites ever holds a FlatMap.
- Tests: `specs/fold-fix/race-nk/r7/sem/` — flatsem.vs and flatsem-forced.vs, three inputs, and their R6 baselines
  (r6-*.out). The R7 landing's own run of them is in `r7/sem/r7-*.out` once the coordinator has run r7-after.sh.

## The work

Make a FlatMap a full citizen of VS core, so the force is no longer needed for correctness, then drop it for kind
"flat" (keep the cursor sites — they are the fast path; everything else now reads the FlatMap itself):

1. **Reads, native** (answers equal to the HAMT's, iteration in the ORDER leaf's order so they also equal the HAMT's
   order): count, get (2/3 arity; `-c2-get3` ~3350), contains? (~5488), find (~9118), seq (`prog--seq` ~4927) and so
   first / next / rest / every seq consumer, keys / vals (`prog-h-kv` ~14132, `vs-keys` ~535, `vs-vals` ~546),
   reduce (`prog--reduce--3` ~7085), reduce-kv (~8726), empty? (~5402), empty (~7205: answers {}), meta / with-meta
   (~9783 / ~9724: with-meta promotes), =, hash, print / str / pr-str (`prog-h-str1` ~12478 and the printer), map? /
   coll? / associative? / seqable?, IFn application `(m k)` / `(m k nf)`, destructuring {:keys …} (a get).
   The LineView precedent shows the pattern (32 `(line-view? …)` arms in core.vs): an arm at the dispatch point, before
   the generic path.
2. **Writes, promote**: assoc (~9298), dissoc (~9370), conj (~5083), merge (~9163) / merge-with, into, update /
   update-in / assoc-in, transient (~13494), select-keys … answer exactly what the op answers on
   `(flat-map->map m)`.
3. **map?** is a runtime row (`program_runtime.vs` ~27973: `rt-map?` → `mapp`). Decide from the code how a FlatMap
   answers map? / coll? truthfully (a core arm in front of the row where programs reach it, or the row itself — a
   program_runtime change is a kernel-port re-encode the coordinator runs). Say which in your ledger, with why.
4. **Drop the force for kind "flat"** in analyzer.vs (rd-force-form / rd-rewrite) once 1–3 hold; the cursor sites stay.
5. **Rows as tuples** (stretch, only after 1–4 and only if it measures faster): a row read whole could be a flat tuple
   instead of a fresh vector — the U2.2 tuple has known defects ((rseq tuple) nil; a tuple as a map key traps in
   jit_wasm w6k-emit-key-off) which must be fixed first. Otherwise leave rows as vectors.

## How to test without a landing (rule 3)

Core changes cannot run until the coordinator links a pair. Test them the way the R7 gate did:
`specs/fold-fix/race-nk/r7/gen_r7probe.py` builds a program in which core's FlatMap forms are PROGRAM defns (core
internals called as `vs.core/…`) over the real ROW fold, and runs it with `/home/user/valuescript/bin/vs mesh`
(the R7 pair; `export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH`; a compile takes ~5 min, run it
in the background with a log). Write your new core arms as program-level functions over the same struct and exercise
them there against the HAMT (`flat-map->map`). The session (docs/procedure.md §1) is the other route if you can make
it serve core forms; record which you used.
Watch for JIT-LOOPBOOL (race-nk LOG 2026-11-17; repro `r7/jit-loopbool-repro.vs`): a loop over long-typed locals
whose every exit is a comparison answers 0/1 as a Long — spell such exits `(if c true false)`.

## Done bar

- flatsem extended to every operation in 1–2 (each printed so a difference shows), run as the program reading the
  FlatMap with NO force, and its force-first twin: identical output to each other and to the HAMT program (on R7, the
  twin IS the HAMT program); the three inputs of r7/sem (5 / 50 / 3,000 stations).
- The core map tests among the language's own `.vs` tests (`vs/test/vs/`, `deftest` files that exercise maps) listed
  in your ledger with how each was run against FlatMap inputs.
- Deliverable: commits on flat-u1 — core.vs (and analyzer.vs / program_runtime.vs if touched) as source, an applier is
  not needed; the coordinator mints, links and lands, then runs your flatsem.
