# test/perf/levers — one rows file per performance lever

Each file times the rows one lever changed, so an A/B of two VS builds (base pair, lever pair) attributes a speedup to
that lever. A file holds (1) the scoreboard rows of `valuescript@ebbdac9e7:bench/perfc/prim_rows.clj` the lever targets, copied verbatim with
their names and run-time-built inputs, and (2) one to three micro rows named `<id>-<what>` that run the exact code shape
the lever's commit recognises (its test's shape, or its hunk's), plus a control where one tells the lever's mechanism
apart. The harness (`med`, `row*`, `row`) is `prim_rows.clj`'s, verbatim; output lines are
`ROW <name> <answer> med <ns> min <ns>`. No macros are defined; plain clojure.core only, so every file also runs on JVM
Clojure. Each file's header names the lever, the commits, what each row isolates and why, and the expected direction.
Levers and their shares: `docs/perf-research/GEOMEAN-LEVERS.md` §4; hand gates §6.

| lever | file | scoreboard rows | micro rows (control in *italics*) | commits | expected on the lever pair |
|---|---|---|---|---|---|
| T1 raw accumulator carry | `t1.clj` | vec-nth, protocol-mono, protocol-bi, record-field, kw-lookup, map-get-int | t1-deref-acc, t1-nth-sub, *t1-nth-bail* | b45b3950f60, 58106181991 (needs `VS_T1=1`) | faster; t1-nth-bail flat (bails at iteration 0) |
| T2 empty scope | `t2.clj` | aget-long, aset-long, kw-eq, lazy-map-reduce | t2-rem-loop, t2-quot-loop, *t2-bitand-loop* | b263fd4a08e (jit_wasm.vs + tally.vs hunks) | faster; t2-rem/quot much faster; bitand flat |
| T3/T6 tally bookkeeping | `t3t6.clj` | alloc-vec2, alloc-map2, record-new, map-assoc, vec-nth, protocol-mono, str-concat, stored-vec2 (as ROW) | t3t6-vec1-carry, t3t6-stored-vec1 | c84ffd1049c | faster by part (frees stay) |
| T4 ks shims (16/64-bit only) | `t4.clj` | char-scan, kw-lookup, map-get-int | t4-charat-walk, t4-dbl-nth | ce1dc53938a | faster by part |
| T5 scalar equality | `t5.clj` | list-walk, char-scan, map-get-int, vec-seq-walk, vec-conj, atom-swap | t5-eq-call-miss, t5-eqk-param, t5-char-eq | f71ae9fe9ac, e8f4a5e4f79, 41f43077efa | faster |
| T8 core fn value read | `t8.clj` | atom-swap, *protocol-mono*, *protocol-bi* | t8-fnval-read, t8-fnval-pass | d851b43028d, 5514506c1a7 | faster; protocol rows flat (a user def's read) |
| T9 guarded string byte | `t9.clj` | atom-swap | t9-parse-double, *t9-swap-fnlit* | 501733055fe | faster; fnlit flat (no name read) |
| P1 record struct | `p1.clj` | record-field, record-new, stored-record (as ROW) | p1-get-field, p1-assoc-field, p1-arrow-new | f775a231e10, 16b3dffbcb1, d8b423b43b6, 7612c8c4254 | faster; record-new / stored-record most |
| P2 protocol site cache | `p2.clj` | protocol-mono, protocol-bi | p2-call1, p2-record-recv, p2-multi-arity | caf78897e81 | faster (~18-19 % dispatch share) |
| P3 multimethod dispatch | `p3.clj` | multimethod-call | p3-mm-1arg, p3-mm-2arg, *p3-mm-default* | b263fd4a08e (core.vs hunks) | faster; default less (direct call only) |
| P4 keyed get | `p4.clj` | map-get-int, kw-lookup | p4-get3-int, p4-kw-get, *p4-kw-alt* | 2f3cc14b2e7, 5112dcb6151 | faster; kw-alt flat (memo misses) |
| P5 seq walk | `p5.clj` | list-walk, vec-seq-walk | p5-hand-vec, p5-hand-list, p5-rest-list | debc03671d3, fbd2c19ca55, 9034a4ad4eb | much faster; rest-list by the seal only |
| P6 fused reduce-map | `p6.clj` | *lazy-map-reduce* (V is a range: not fused) | p6-reduce-map-vec, p6-reduce-fn-map | fce322b4023 | micro rows much faster; lazy-map-reduce flat |
| P7 chars and strings | `p7.clj` | char-scan, str-concat | p7-charat-hi, p7-count-ascii, p7-char-eq | 2063c2666f7, e8f4a5e4f79, 6df642e755d | faster; charat-hi / count-ascii much |
| P8 atoms | `p8.clj` | atom-swap | p8-swap-plus, p8-swap-inc, *p8-swap-fnlit* | b263fd4a08e (f_ksw), 864d8ba08a5, 1613b23146b | faster; plus most; fnlit about flat |
| P9 values that must exist | `p9.clj` | vec-assoc, vec-conj, *map-assoc*, *alloc-vec2*, *alloc-map2* | p9-seed-assoc, p9-conj-1000 | f72cf0fbae4, 2a8468f6de6 | vec-assoc much faster, vec-conj faster, the rest flat |
| P10 identical? | `p10.clj` | kw-eq | p10-identical-kw, p10-identical-coll | b263fd4a08e (ident_raw) | faster |

Rows shared by several levers (atom-swap, char-scan, map-get-int, kw-lookup, protocol-mono, vec-nth, kw-eq, ...) are
the same defn in each file; a lever's attribution is its own pair against the base, never a row read across files.

## Running a file

VS (one thread, as the scoreboard; T1's lever pair also needs `VS_T1=1`, else both pairs emit the same loop):

```
VS_MAX_THREADS=1 bin/vs run test/perf/levers/<id>.clj 100000
VS_T1=1 VS_MAX_THREADS=1 bin/vs run test/perf/levers/t1.clj 100000
```

JVM Clojure (1.11 or later: the files use `parse-long` and `parse-double`):

```
clojure -M -i test/perf/levers/<id>.clj -e '(perfc.lever-<id>/-main "100000")'
```

The answers must agree between VS and the JVM at the same n; a row whose answer differs measures something else.

The A/B verdicts of 2026-12-03 along the pair chain are a receipt: `docs/receipts/2026-12-03-levers/VERDICTS.md`.
