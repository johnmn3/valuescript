# U2.1 lane CORE-2 — PD, U6, K3c (interop), K7 (core.vs, interop.vs)

_Written 2026-11-06, 9:50 PM ET, working tree on `claude/vs-1brc-o4c` over lane CORE's state (core.vs 20,139 lines at
the start). Nothing committed, nothing built. Proofs are THE SESSION's over dev image 5402ddae60e45ed8
(`u2/tools/ses.sh`, wasmtime 45.0.1); receipts beside this file in `core2/`._

**Ratchet (rule 16):** `scripts/check-wasm-ratchet` -> `OK: 0 JavaScript files and 0 __vs_* bridges` before and after (no
JavaScript written; the helper scripts in `core2/` are Python tooling).

**Gap to the rows (rule 18), said first.** PD: in, proven by a counting double. U6: in for 86 names, but NOT for every
name the row lists: 5 stay, each with a named live caller (section 2). K3c: the interop.vs rows are in and the `class`
path is proven; `instance?` / `supers` through the new class-info row could not be run in THE SESSION. K7: the
per-chunk scope is NOT applied: its measured cost is +125% of the step loop, at every chunk size (bar 5%); K7 is open.

## 1. PD — `prog-h-par-dispatch` joins every future of a batch (core.vs, the `parts` loop)

Each join now runs under `rt-try0` (a program exception answers its marker, a trip goes on as it came: try-runtime's own
boundary); the first marker is kept, the rest of the batch is joined, then `rt-rethrow` throws the first. A throw stops
the later batches (never spawned). Receipts: `core2/pd.req` / `pd.out` (new body), `pd0.req` / `pd0.out` (the same
requests on HEAD's body). The session has no mesh, so a counting double of `prog-h-future-join` (session `defn`, reached
through its Var) counts joins and throws at a result below zero:

| case                                                                   | before (HEAD body)        | after                                     |
| ---------------------------------------------------------------------- | ------------------------- | ----------------------------------------- |
| 4 units, unit 0 throws at its join                                     | `J-1 joins=1`             | `J-1 joins=4`                             |
| 4 units, units 1 and 3 throw                                           | `J-2 joins=2` (units 1's) | `J-2 joins=4` (the first, unit 1's)       |
| 70 units, unit 5 throws (batches of 32)                                | `J-1 joins=6`             | `J-1 joins=32`; batches 2-3 never started |
| 70 units, none throws                                                  | `70 joins=70`             | `70 joins=70`                             |
| a fold after a throw in the same session                               | `[10 12 14]`              | `[10 12 14]`                              |
| a throw inside f itself (one thread: raised at the spawn), then a fold | `F [7 8]`                 | `F [7 8]`                                 |

`pd2.req` / `pd2.out`: `prog--thread-pmap-chunks--2` and `prog--pmap-sync--2` over the new body: `unit-0 [0 2 4 6]` and
`unit-0 100`. `test/vs/par_dispatch_drain_test.vs` (new; ns requires no vs.thread) pins what holds on every leg: the first
exception comes out as itself (the lowest unit's), the engine folds again, `pmap-sync` survives a throw. Its header says
the drain count itself is not observable on one thread (join is the identity there).

**Open (PD), one line for the integrator:** `wasm-threads/transform.py` `HOOK_CALLERS['vs.core/prog-h-future-join']` is
`['vs.core/prog-h-par-dispatch']`, and its audit reads the caller's OWN wasm body for a `call` of the hook; the join is now
inside a `try` thunk (a lifted `clo-*`), which the file's own comment (transform.py:127-128) says the audit cannot see.
`check-mesh-hooks` will read `inlined hook` for it until that entry is removed or points at the thunk. I did not edit
transform.py (not a file of this lane). The hook is defined last in core.vs, so inlining cannot happen; the rewire is by
name and reaches the thunk's call. Not run: `check-mesh-hooks`, the mesh harness.

## 2. U6 — VSv1's unreachable families deleted by name (core.vs)

Method (receipts: `core2/u6graph.py`, `u6run.py`, `u6apply.py`, `u6run.out`, `dead.names`, `u6deleted.json`): every
top-level form of core.vs is parsed (comments and strings stripped); a candidate is a defn in the research ranges plus the
named seeds; a candidate is dead if no form outside the dead set mentions it (namespace prefixes stripped), no other
`src/vs/**/*.vs` or `test/**/*.vs` mentions it, and no string consumer names it (`rg` over the whole of vs/ outside docs,
bench, records). Greatest fixed point: **86 forms deleted** (2,910 -> 2,824 forms; core.vs 20,149 -> 18,865 lines, with
each form's attached comment block), the 8 `declare` forms that named them rewritten (each re-compiled in THE SESSION:
`declares.req`, 8 x `ok`).

Deleted, the row's names (each reads 0 by a symbol-boundary scan of core.vs, comments included: 17 comment lines that
named a deleted fn were reworded): `vs-map`, `vs-filter`, `vs-take`, `vs-drop`, `vs-concat`, `vs-interleave`,
`vs-map-lazy`, `vs-filter-lazy`, `vs-doall`, `map-transducer`, `filter-transducer`, `take-transducer`,
`drop-transducer`, `vs-isReduced`, `vs-peek`. Also deleted, orphaned by those (no live caller after them; unnamed in the
row, listed in `u6deleted.json`, 71 names): `vs-reduce`, `vs-reduced`, `reduce-carrier`, `vs-map-multi`, `vs-take-while*`,
`vs-drop-while*`, `vs-keep*`, `vs-distinct*`, `vs-interpose*`, `vs-map-indexed*`, `vs-partition`, `vs-subvec`, `subvec-3`,
`subvec-coerce`, `vs-chunk*`, `vs-iterate_`, `vs-range_`, `vs-range--bounded`, `vs-repeat*`, `vs-repeatedly*`,
`vs-cycle_`, `vs-cycle--walk`, `vs-mapv`, `vs-filterv`, `vs-into`, `vs-isSeq`, `vs-_asIFn`, `vs-_isAsyncIterable`,
`vs-_seqFromIterable`, `vs-asyncToArray`, `take-lazy`, `drop-lazy`, `concat-lazy`, `partition-lazy`, `concat-dispatch`,
`interleave-cursors` and its helpers, `take-from-cons`, `drop-from-cons`, `seq-realize-into-cons`, and others.
Kept as the row says: `node-seq`, `vs-seq`, `vs-cons`, `vs-first`, `vs-next`.

**Row names that STAY, each with its live caller:**

| name                                                                                                      | live caller                                                                                                                                                                                                                               |
| --------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `vs-lazy-seq`                                                                                             | `iter-seq` (called by the kept `node-seq`), `interleave-append-lazy`, `interleave-lazy-cursors`                                                                                                                                           |
| `print-lazy`, `print-seq-items`                                                                           | `print-scalar` calls `print-lazy`; it calls `print-seq-items`                                                                                                                                                                             |
| `make-async-iterator`                                                                                     | `map-async`, `filter-async`, `take-async`, `drop-async`, `take-while-async`, `drop-while-async` (and the `*-async-step` rows under them)                                                                                                  |
| the `*-async` steps (`map-async-step` ... `drop-while-async-step`) and `map-async` ... `drop-while-async` | `test/vs/async_protocol_pins_test.vs:34-39` calls `vs.core/map-async`, `filter-async`, `take-async`, `drop-async`, `take-while-async`, `drop-while-async` by name (and `prog-h-vfuture-catch` / `-resolve` / `-then` / `-done` at :21-30) |
| `vs-pop`                                                                                                  | `src/vs/toolchain/bake.vs:627` `value-stub-members` names `vs.core/vs-pop` (arity 1, "every one has a stream record"); also `vs-conj` (:627, :632; `toolchain_bake_test.vs:52`), kept for the same reason                                 |

The async test is the only thing between the `*-async` steps and deletion: it pins VSv1 helpers directly while the live
path is `prog-h-*-async-wasm`. Retargeting it to `(async-to-array (map inc (async-iterable [1 2 3])))` shape and
retiring those names is a test edit in a file outside this lane; named here as the one-step follow-up.

**Not run:** `scripts/check-import-dag` (U6 touches no kernel module; no kernel `.vs` names a deleted core fn in code,
only in comments), the probe pair. **Risk to read first at the first link:** `toolchain/serving-names.txt` ("the corpus
defs the stub template carries ... live member rows the shipped pair serves") lists 32 of the deleted names (`vs-take`,
`vs-drop`, `vs-filter`, `vs-map-lazy`, `vs-map-multi`, `vs-peek`, `take-lazy`, `concat-lazy`, ... ), and
`toolchain/core-set.tsv:1805` keeps `vs-doall`. My scan finds no code that calls any of them; if the shipped pair does
serve one by name the link's unresolved-callees list will say which. Those rows come off at the landing's hygiene (not
edited here; `records/` rows of the deleted forms go stale the same way).

## 3. K3c — the remaining sites

Lane CORE did every core.vs site of `reduced-census.tsv` except the VSv1 rows (U6 above deleted `vs-reduced`,
`vs-isReduced`, their callers `reduce-carrier` / `vs-reduce` and `take-transducer`: census lines 2281, 2315, 2565, 2572,
4760, 4763). `grep` of core.vs and interop.vs for `:val (rt-nil)` and the `{:vs-type "clojure.lang.Reduced"}` stand-in:
only prose comments remain (rule 26: no map stand-in anywhere).

interop.vs (2 lines): `class-name-of` gets `(vs.core/prog-h-reduced? x) "clojure.lang.Reduced"` after the namespace arm,
before the typed-host and map arms (one typekey load); the built-in table gets `L.Reduced J.Object L.IDeref` after
`L.Delay`, so `instance?` / `supers` / `direct-supers` read it (the census's :256, :400, :346 rows).

Proof (`core2/interop2.req` / `interop2.out`; vs.interop is not in the dev image, so the session compiles the 22 forms of
interop.vs that `class-name-of` needs under `vs.interop`, with CORE's two stand-ins for `frame-create` / `rt-afn`'s
RDCD double): `class-name-of` of `(prog--reduced--1 3)` = `"clojure.lang.Reduced"` (ANSWER 31); `(get (class-of r) :name)` =
`"clojure.lang.Reduced"` (ANSWER 37); controls `["java.lang.Long" "clojure.lang.PersistentVector"
"clojure.lang.PersistentArrayMap" nil "java.lang.String" "clojure.lang.Keyword" "clojure.lang.Atom" "java.lang.Double"]`.
**Untested:** `instance-of?`, `supers-of`, `direct-supers` and the table row: the session answers `E:vs.core/is-empty` and
`E:clojure.string/split-lines` for any call that reads the built-in table (the image's limits, the same class as CORE's
L1-L11); the row has the shape of the `L.Volatile` row above it (checked by eye). The builtin-text strings stay under the
4,000-byte bound (1,455 and 1,610 B).

`test/vs/reduced_tag_tally_test.vs` (new): memory half (a value inside a reduced is freed after the form: 2,000 vectors,
5,000 frames, an early-exit reduce; live blocks between top-level forms, `pmap_release_test.vs`'s method) and a churn
half (the slot is an edge: a value, a nested reduced, a collection of reduced survive 3,000 allocations), plus the
representation contract (not a map / coll / seqable, equal only to itself, the old stand-in map is a plain map) and
`class` / `instance?` / the printer. **Its memory half runs green only on U2.1's probe pair** (says so in its header);
none of it has run.

## 4. K7 — the tally scope per chunk, measured (not applied)

Receipts `core2/k7.req` / `k7.out`, `k7c.req` / `k7c.out`. Method: two session `defn`s over `(fn [a x] (+ a x))` with
n = 10^5 (the sum 4,999,950,000 past INT32, every answer equal across arms): `k7-plain` the step loop as the generic arm
of `prog--reduce--3` runs it; `k7-scoped` the same loop with a scope per chunk,
`(let [lim .. m (rt-unit-begin) r (loop ..)] (rt-unit-end-hold m r) (recur lim (rt-take r)))` (the shape of
`prog-h-future-spawn`; `lim` and the next index computed BEFORE `rt-unit-begin`: a first try computed `lim` inside the
scope, its box was freed at the toss and the sum came out 12,244,403 — a use-after-free by my own text, not a kernel
fact; any carried counter must leave the scope the same way).

| arm (n = 10^5)                                    | time, three runs each                          | vs plain          |
| ------------------------------------------------- | ---------------------------------------------- | ----------------- |
| plain                                             | 1,488 / 1,487 / 1,465 ms (14.7-14.9 us a step) | 1.00              |
| scope per 32 steps                                | 3,409 / 3,353 / 3,333 ms                       | **2.25x (+125%)** |
| chunk 256 / 1,024 / 4,096 / 32,768 (one run each) | 3,232 / 3,145 / 3,209 / 3,182 ms               | 2.1-2.2x          |

The cost does not fall with the chunk size (3 scopes cost as much as 3,125), so it is not the scope's open/toss: it is the
step inside a scope (a box minted in a scope is logged, never memoised) against the depth-0 path. Why the in-scope mint
costs 2x is "don't know" (not read in tally.vs this lane). The bar was 5%: **the per-chunk scope is not applied** to the
reducing rows. The absolute numbers are the dev image's session speed, not the pair's; the ratio is the finding.

What is left for K7: lane CORE's native reduce does NOT keep the accumulator unboxed. `prog--reduce--3`'s generic arms
carry `acc` as whatever `f` answers (`(rt-call2 f acc x)`); with `f` = `+` or a user fn, every result past 4,095 is a
fresh INT32 box at depth 0, so K7's 32 B per step (`k7-attribution.md` §1) is unchanged for `reduce`, `transduce` and
`run!`. Unboxing needs `f` known arithmetic (a fused numeric arm) or the kernel's holder-end event; neither is a core.vs
row of this unit. `transduce` kept < 4 B per element is not reachable from core.vs by the scope route.

## 5. Open items

1. `transform.py` `HOOK_CALLERS` entry for `prog-h-future-join` (section 1). Not mine to edit.
2. U6: retarget `async_protocol_pins_test.vs` then delete the `*-async` family, `make-async-iterator` and (once its
   callers go) `iter-seq`'s dependency on `vs-lazy-seq`; remove the 32 `serving-names.txt` rows and the `core-set.tsv`
   `vs-doall` row at the landing; the first link answers whether anything served a deleted name.
3. K3c: run `instance-of?` / `supers` for `Reduced` and both new deftests on the probe pair.
4. K7: open, as section 4.
5. The two new deftests and the 71 unnamed orphans were not run on a pair; nothing here has been minted.
