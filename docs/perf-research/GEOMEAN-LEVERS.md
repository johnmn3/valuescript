# From ×17 to ×0.81 — every lever found, with its measured share

Bench seat, 2026-12-02. John, 12-02: "your job here is to find all the ways to bring that global geomean down between
10 and 100x across the board" — "the global fixes that get us global wins, as well as medium and micro wins."

This is the input to `OPTIMIZATION-IMPL-PLAN.md`: the levers, what each one's rows spend on it today, what would be
left, what it depends on, and what needs a ruling. Nothing here was built. A number is a measurement or it says
"unknown until measured".

## 0. The result, on one page

**Where it stands** (§2): on main after Perf-C's views landed, native **×17.2**, wasmtime **×22.0** (31 rows, six of
them rewritten on 12-02 because they had stopped doing their work; BENCH-VALIDITY.md). The target is ×0.81: a factor
of 21 on native.

**Three facts decide the plan.**

1. **Compiled code is already at the JVM.** Eight rows are under ×1 on native and a ninth is at ×1.0: the typed
   loops ×0.6–×1.0, the direct calls ×0.03–×0.18, the fused lazy pipeline ×0.06. Nothing in the backend needs
   replacing.
2. **Everything over ×1 is the runtime, and it is slow in two different ways.**
   - *Taxes*: work every trip into the runtime pays whatever the operation is — the scope and the tally (on the
     stack for 30–84 % of nearly every slow row), a boxed number at every loop carry past 65,535, generic equality on
     two small integers, a function call around every kernel memory load, allocation and free bookkeeping.
   - *Paths*: the generic route an operation takes where the JVM has a load or a compare — `(first l)` is half
     equality probes, `(next s)` allocates and SHA-seals a list root, `.charAt` walks the string from byte 0,
     `swap!` proves by seven byte-wise compares that its fn is `+`, a multimethod call applies its dispatch fn
     through the generic apply path, a record that must exist is a sealed hash map.
3. **Taxes alone do not reach the target; taxes plus paths have a ceiling under it.** If every tax below were FREE
   the native geomean would be about ×5.7; with every family path free as well, about ×0.55 (§5; these are
   ceilings — what is left if the named frames cost nothing — not forecasts). ×0.81 is inside the envelope only if
   the paths are replaced, not tuned: the hand gates (§6) show what a replaced path costs today where one can be
   written by hand.

**The order the evidence supports** (detail in §4):

| order | lever | kind | rows it moves | measured today (§6) | needs a ruling? |
|---|---|---|---|---|---|
| 1 | T1 numbers stay raw across loop carries and call edges | tax, emitter | 8 rows by 14–40 %, and it empties the scope on them | vec-nth 720 → 131–158 ns; a protocol call 1,345 → 440 | no (PLAN §0: "zero boxing") |
| 2 | T2 a scope that holds nothing costs nothing | tax, emitter + kernel | every row whose iteration or callee builds nothing: 34–75 % of four today, then all of T1's | about 7 of aget-long's 9 ns is per iteration | no |
| 3 | T5 small-integer equality never enters the generic equality | tax, core.vs + emitter + runtime | 8 rows by 13–48 % | 371–577 ns a compare in user code | no |
| 4 | the family paths P2–P10, each behind its gate | path | one to three rows each, by 50–98 % | multimethod by hand ÷12.5; vec-assoc by transient ÷28 | three of them (§7) |
| 5 | T4 kernel loads without a call; T8 a def's value read once per loop | tax, kernel / native build / emitter | 18 rows by 4–35 % (a ceiling: the load stays); three rows by 9–14 % | a core fn read as a value: 431 ns | no |
| 6 | T3, T6 the tally's and the allocator's own bookkeeping | tax, kernel | 16–22 rows by 5–27 % (ceilings) | — | no (the batched flush is already the default) |
| 7 | T7 the native build optimizes across files (native only; no source change) | tax, native engine | every runtime row | **measured after this table was ordered:** thin link-time optimization on the same emitted C, 15 runtime rows 6–33 % faster, geomean ×0.775; about ×17.2 → ×14.4 on the headline if all 22 runtime rows take it. Its place in the order is by cost: a build recipe, no kernel or emitter change | no |

In the operator's terms: **global** = T1, T2, T3, T4, T5, T6 (each on 8–22 rows); **medium** = T8, P2, P4, P5, P7, P9
(two to five rows); **micro** = P3, P8, P10 and the list of §4.3 (one row or one function each).

**For John to rule on** (§7): seal at the crossing (P5); a raw long argument past a
run-time type guard (protocol calls); a def's value read without a hold; in-place `assoc` for a sole holder; native
first when the build is cheap (the interpreter tier, `INTERPRETER-TIER.md`).

## 1. Method, and what a number here means

- **Profiles.** `perf` on the warm native engine, one operation at a time, 2,000–4,300 samples each, DWARF call
  graphs, every frame named (`bench/perfc/runs-2026-12-02/prof/README.md`). Two sets: main 82d7f54737 (31 rows and
  19 gates) — the set the analysts and skeptics worked from, so **§4's shares are that tree's** — and main after the
  views (31 rows and 5 gates), which §3 and §5 use. For every row the landing did not touch the two sets agree to a
  few points. A **share** is the fraction of a row's samples with a lever's frames on the stack: what the row would
  save if those frames cost nothing. It is a CEILING. Shares overlap and must not be added; §5 unions them.
- **Analysts and skeptics.** Seven analysts, one per mechanism family, each reading the profiles, the emitted C of
  the row and the source, proposed 53 levers with a share per row. Seven skeptics then re-ran every share, opened the
  cited lines, and checked each lever against the memory model (rule 12, `docs/memory-model.md`), rule 11 (thread
  safety under the auto-parallel runtime) and John's rulings in `docs/wave8-perf/PLAN.md` §0. Every share
  reproduced. Verdicts: 7 confirmed, 42 adjusted (a share narrowed, "removes all" corrected to "part", a missing
  dependency named, a lever found already landed), 3 unsupported, 1 against a standing ruling. This document carries
  the adjusted form.
- **Removes.** *all* = the frames vanish for those rows; *most* = a fast path with a guard left; *part* = some of
  the frames' work must still happen, and how much is unknown until measured.
- **A correction to this seat's own matrix**, found by two analysts independently: its "SHA/seal" column matched an
  unnamed runtime range whose label contains `pm_defer_seal` — the guarded row wrappers (`pg_*`: `pm_enter`, a
  try-table, `pm_leave`), not SHA. Real sealing: vec-assoc 55 %, record-new 29–31 %, alloc-map2 28 %, list-walk
  14 %, map-assoc 5–7 %, atom-swap 1–2 %. `matrix.tsv` is corrected; statements made from the wrong column
  ("SHA is 43–58 % of the construction rows, a third of `swap!`") are withdrawn.

## 2. Where it stands

Both runs: the fixed tool, fresh clone and cache, one untimed prime per engine, 3 processes a side, answers 31/31 on both engines.

| | native | wasmtime leg | receipts |
|---|---|---|---|
| main 82d7f54737 (before the views), rows fixed 12-02 | ×22.3 | ×28.2 | `runs-2026-12-02/baseline-fixed-rows/` |
| **main after the views (bench/research 92e3632487 = main 9f7d6d56725 + the bench files), record rows fixed again** | **×17.2** | **×22.0** | `runs-2026-12-02/baseline-main/` |

Per row on main after the views, worst first (ns an operation; median of 3 processes):

| row | native ns | ÷JVM | leg ns | ÷JVM | JVM ns | native before the views |
|---|---|---|---|---|---|---|
| record-new | 12,169 | ×957 | 14,176 | ×1,115 | 12.7 | 10,450 |
| multimethod-call | 16,686 | ×945 | 18,458 | ×1,045 | 17.7 | 14,500 |
| char-scan | 1,168 | ×884 | 1,379 | ×1,044 | 1.32 | 1,136 |
| list-walk | 5,767 | ×575 | 6,258 | ×624 | 10.0 | 5,619 |
| alloc-map2 | 8,135 | ×470 | 9,984 | ×576 | 17.3 | 8,009 |
| vec-assoc | 26,811 | ×347 | 30,566 | ×396 | 77.3 | 26,636 |
| protocol-mono | 1,445 | ×303 | 1,596 | ×335 | 4.77 | 1,408 |
| vec-seq-walk | 4,027 | ×238 | 4,640 | ×274 | 16.9 | 4,266 |
| atom-swap | 5,184 | ×190 | 5,565 | ×204 | 27.2 | 5,298 |
| alloc-vec2 | 2,222 | ×168 | 2,621 | ×198 | 13.2 | 2,291 |
| record-field | 883 | ×157 | 1,011 | ×180 | 5.61 | 955 |
| protocol-bi | 1,488 | ×153 | 1,540 | ×159 | 9.69 | 1,393 |
| map-get-int | 2,801 | ×113 | 3,235 | ×131 | 24.7 | 2,875 |
| vec-nth | 838 | ×75.5 | 837 | ×75.4 | 11.1 | 730 |
| kw-lookup | 747 | ×68.3 | 882 | ×80.6 | 10.9 | 745 |
| vec-conj | 1,172 | ×37.5 | 1,267 | ×40.6 | 31.2 | 1,246 |
| str-concat | 1,354 | ×24.1 | 1,473 | ×26.2 | 56.2 | 1,277 |
| kw-eq | 21.6 | ×19.8 | 25.8 | ×23.6 | 1.09 | 20.0 |
| map-assoc | 2,083 | ×16.3 | 2,188 | ×17.2 | 128 | 2,080 |
| aset-long | 9.22 | ×9.71 | 11.7 | ×12.4 | 0.950 | 8.57 |
| aget-long | 9.26 | ×7.56 | 12.0 | ×9.77 | 1.23 | 8.91 |
| vec-reduce | 17.8 | ×3.50 | 23.8 | ×4.69 | 5.07 | 1,284 (÷72) |
| double-cmp | 1.9 | ×1.01 | 2.01 | ×1.06 | 1.88 | 1.84 |
| double-mul-add | 1.88 | ×0.999 | 1.88 | ×0.997 | 1.88 | 1.84 |
| double-add | 0.617 | ×0.988 | 0.626 | ×1.00 | 0.625 | 0.616 |
| long-add | 0.373 | ×0.573 | 1.33 | ×2.04 | 0.652 | 0.373 |
| defn-call-double | 1.87 | ×0.179 | 1.84 | ×0.176 | 10.4 | 1.87 |
| defn-call-long | 0.416 | ×0.084 | 1.24 | ×0.252 | 4.92 | 0.467 |
| hof-call | 0.422 | ×0.068 | 1.39 | ×0.224 | 6.2 | 0.466 |
| lazy-map-reduce | 1.42 | ×0.063 | 1.6 | ×0.071 | 22.4 | 8.47 (÷6) |
| closure-call | 0.539 | ×0.028 | 1.34 | ×0.070 | 19.1 | 0.540 |

8 of 31 rows are at or under the JVM on native. "Before the views" is the 82d7f54737 run; record-field and record-new are not comparable across the two (the rows were rewritten in between).


## 3. Where the time is

The op × mechanism matrix on main after the views (`runs-2026-12-02/prof-main/matrix.tsv`), slow rows only; % of the
row with the mechanism on the stack (columns overlap):

| row | ns | scope open | scope close | keep-set | tally (any) | alloc / free | boxing | generic arith | equality | load shim | seal | own loop |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| record-new | 12,376 | 0 | 17 | 4 | 34 | 30 | 2 | 0 | 0 | 3 | 27 | 0 |
| multimethod-call | 16,558 | 1 | 42 | 1 | 59 | 21 | 4 | 2 | 5 | 7 | 0 | 0 |
| char-scan | 1,272 | 0 | 4 | 0 | 4 | 0 | 9 | 23 | 37 | 33 | 0 | 1 |
| list-walk | 6,460 | 0 | 24 | 6 | 32 | 9 | 9 | 5 | 33 | 15 | 13 | 0 |
| alloc-map2 | 8,786 | 0 | 16 | 6 | 37 | 33 | 2 | 0 | 0 | 3 | 25 | 0 |
| vec-assoc | 26,536 | 0 | 36 | 1 | 38 | 7 | 1 | 0 | 2 | 2 | 55 | 0 |
| protocol-mono | 1,639 | 1 | 46 | 13 | 74 | 23 | 14 | 15 | 0 | 8 | 0 | 1 |
| vec-seq-walk | 4,476 | 1 | 33 | 11 | 57 | 17 | 12 | 7 | 19 | 10 | 1 | 0 |
| atom-swap | 5,494 | 0 | 16 | 0 | 29 | 7 | 7 | 4 | 16 | 10 | 2 | 0 |
| alloc-vec2 | 2,539 | 0 | 45 | 20 | 74 | 24 | 4 | 0 | 1 | 3 | 1 | 0 |
| record-field | 956 | 1 | 33 | 21 | 60 | 20 | 17 | 14 | 0 | 10 | 0 | 0 |
| protocol-bi | 1,551 | 0 | 48 | 12 | 73 | 23 | 14 | 14 | 0 | 7 | 0 | 0 |
| map-get-int | 2,971 | 1 | 23 | 6 | 39 | 21 | 11 | 8 | 25 | 14 | 0 | 0 |
| vec-nth | 830 | 1 | 42 | 23 | 72 | 26 | 19 | 18 | 1 | 7 | 0 | 0 |
| kw-lookup | 823 | 1 | 30 | 19 | 53 | 16 | 16 | 14 | 0 | 12 | 0 | 0 |
| vec-conj | 1,137 | 1 | 24 | 2 | 52 | 18 | 12 | 0 | 17 | 11 | 1 | 0 |
| str-concat | 1,405 | 1 | 57 | 0 | 64 | 33 | 8 | 0 | 0 | 10 | 0 | 0 |
| kw-eq | 22.4 | 9 | 24 | 0 | 28 | 0 | 20 | 13 | 48 | 17 | 0 | 18 |
| map-assoc | 2,032 | 0 | 25 | 1 | 57 | 32 | 5 | 0 | 0 | 4 | 6 | 0 |
| aset-long | 9.19 | 18 | 53 | 0 | 63 | 0 | 0 | 0 | 0 | 0 | 0 | 28 |
| aget-long | 9.45 | 0 | 49 | 0 | 53 | 0 | 0 | 0 | 0 | 0 | 0 | 38 |
| vec-reduce | 18.1 | 7 | 35 | 1 | 40 | 4 | 2 | 1 | 3 | 1 | 0 | 0 |

Profiles: main after the views (`runs-2026-12-02/prof-main/`), native, warm; "ns" is the profiling run's own figure.


Read across: the tally is the widest column; scope close alone is a third to a half of most rows; boxing and generic
arithmetic are 10–20 % on the rows whose accumulator passes 65,535; the keystream shim is 10–35 % wherever the
runtime reads headers or strings; generic equality is 15–48 % of the rows that go through core's predicates.

## 4. The levers

### 4.1 Taxes — paid by many rows

**T1 — numbers stay raw across loop carries and call edges.** *emitter* · PLAN §0.1's U1, not yet built.
- Today: a loop's accumulator is a raw i64 only while every operand of its fold is a kind the rung knows
  (`jit_wasm.vs` `w5-rung-fold-mt` 3598–3603, `w5-rung-call-mt` 3604–3631). One call of unknown result kind —
  `(nth v i)`, `(get m k)`, `(:a r)`, `(pm t i)`, `@a` — boxes the accumulator: `num-add/2` → `n_arith` → `mk_lng` →
  `alloc_block` once the sum passes 65,535, then `leg:r.cy` (keep the new box, drop the old), then the scope close
  frees the old box through the zero queue.
- Lever: keep the carry in an i64 local; unbox the unknown operand behind a guard, leaving to the boxed body when it
  is not a long.
- Share (box + generic add): vec-nth 17–18 %, protocol-bi 15, protocol-mono 13–14, record-field 14, kw-lookup
  13–14, map-get-int 6–9; plus the keep-set of the number, `leg:r.cy`: vec-nth 22, kw-lookup 19, record-field 18,
  protocol-mono 14, protocol-bi 12, map-get-int 7. With no box born the iteration frees nothing, which is what lets
  T2 apply to these rows.
- Removes: most (a typekey load and a guard remain per iteration).
- Not reached by it: vec-reduce and atom-swap (`+` passed as a value into core's `reduce` / `swap!`), and the
  second `r.cy` of list-walk and vec-seq-walk, which keeps the seq.
- Dependency the skeptic found: the existing guarded frame tests ONCE at entry and picks one of two whole bodies
  (`jit_wasm.vs` 3436–3446); a mid-loop exit to the boxed body with live bindings is new machinery.
- Measured bound: on the wasmtime leg with every number under 65,536 the rows free 0 blocks an operation and
  protocol-mono goes 1,937 → 654 ns (`origin/perfc/p4-scopes`, docs/wave8-perf/P4-scopes.md); gate `nth-acc-small`
  (§6).
- Rule check: none broken; "zero boxing for any numbers" is John's.

**T2 — a scope that holds nothing costs nothing.** *emitter + kernel-tally*
- Today: a loop iteration opens and closes a scope unless `w5-sc-pure?` proves it pure (`jit_wasm.vs` 11621–11641),
  and that proof accepts a call only as a rung-typed numeric call or a memory arm — every other call is impure
  (`:else false`). An EMPTY close is three calls that are not inlined (`leg:r.sc` → `tally_scope_close` → `tl_desc`
  + `tally_scope_toss`; `tally.vs` 3651–3676, 3506–3530): a memory load, about six global reads, a store.
- Share (`leg:r.so|leg:r.sc|rt-scope-open-mark`): lazy-map-reduce 84 % (already ×0.4), aset-long 74.5, aget-long
  61, kw-eq 34 — the rows that build nothing today. Once T1 lands, the same legs on the rows it empties: vec-nth 44,
  protocol-mono 47, record-field 33, kw-lookup 31, map-get-int 25, str-concat 56.
- Three ways, cheapest first:
  1. kernel only — test "did this scope ever materialize" before the `tl_desc` call and the memory load;
  2. emitter — an inline empty-scope path (open = a depth bump, close = a compare);
  3. emitter — more purity proofs: an inline typed-array read or store, a runtime row that builds and holds nothing
     (`identical?`), a callee proven pure per form.
- Removes: all where a proof fires; most otherwise.
- Skeptic's cautions: aget's scope is opened *marking* (it sets a read-floor bit every open), so the inline close
  must clear it; aset's scope is not a marked one and has a different cause that nobody read; lazy-map-reduce's fold
  runs through closures no proof covers. The read floor must hold (`docs/memory-model.md`).
- Measured after the skeptics (§6, BENCH-VALIDITY.md §8): `rem` and `quot` by a constant are a third cause on their
  own — the loop of `(+ acc (rem i 1000))` opens and closes a scope every iteration (9.03 ns against 0.43 for
  `bit-and`), though the arithmetic is typed and the divide is a multiply-shift. The proof takes a call as pure only
  when `w5-sc-numeric-call?` knows it (`jit_wasm.vs` 11600, 11631); `VS_RUNG=why` prints the node that blocks an
  elision (`SCOPE-OPEN … first-impure=…`, 11596). aget-long and aset-long need the `rem` proof AND the array arm's.
- Refused route: a per-thread data stack for scope temporaries (PLAN §0: an arena).

**T3 — the tally's own bookkeeping.** *kernel-tally* · ceilings; the removable part is unknown until measured.
- `tl_desc` (tally.vs:379), the descriptor derivation: 10–17 % of 22 rows (protocol-mono, multimethod, protocol-bi
  17; vec-seq-walk, vec-nth 16; alloc-vec2, map-assoc 15). One box's life derives its descriptor from about eight
  entry points. Lever: derive once per operation. A descriptor kept in a shared queue entry needs its rule-11
  argument written.
- The flush at every materialized toss (`tally_flush` → `tl_flush_round`): alloc-vec2 35 %, vec-nth 27,
  protocol-mono and -bi 20, record-field and vec-assoc 19, kw-lookup 18. The share includes the frees themselves
  (8.3 of protocol-mono's 19.6), which stay. **Correction, 2026-12-02 evening:** the batched flush is already the
  boot default — `boot.vs` 13955–13956 and 14091 store mode 1 on every boot since the W2b landing (2026-11-13); any
  other `VS_TALLY_FLUSH` value is the strict opt-out, and the "opt-in, for measurement" comment at tally.vs:2091,
  which this section first repeated, is stale. Every profile in this file was taken under batched, so these shares
  are what is left WITH batching. No ruling is owed; what strict costs beside it is unknown until measured.
- The keep-set (`tally_keep_set`, tally.vs:3253–3276): confirmed; only matters for carries that are real structures
  once T1 lands (alloc-vec2 20 %, alloc-map2 6, list-walk, vec-seq-walk).
- The scope log (`tl_log_note|tally_log_close|tl_close_to`): vec-nth 15 %, map-assoc 13, protocol-mono 12,
  record-field 11, alloc-vec2 10 — found by a skeptic; no lever owns it yet.

**T4 — kernel loads without a call.** *kernel-other, or the native build*
- Today: every kernel data load is `ks_load8/32/64` (ks.vs:360–382): load, test the global `KS_ON_G`, return the
  raw word when encryption is off; `ks_load64` is two `ks_load32` calls. On native it is a real call from 192
  emitted C files (no link-time optimization: `vs-aot.c:891`).
- Share (`^ks_(load|store)`): char-scan 35 %, list-walk 15, map-get-int 14, kw-eq 13, kw-lookup 12, record-field
  11–12, str-concat 11, vec-seq-walk 10 … 18 rows.
- Removes: part — the load and its cache miss stay; the split is unknown until measured. On char-scan most of the
  loads go away with P7 (the string walk), not with this lever.
- Three ways: a plain load selected at emission when encryption is off (both engines; must still hold for a domain
  that turns the keystream on after boot); `static inline` in the emitted C; link-time optimization (T7).
- Gate owed: an always-inline build measured on char-scan and kw-eq.

**T5 — equality on small integers never enters the generic equality.** *core.vs + emitter + program_runtime*
- Today: `=` in test position is rewritten to `values-equal` (`program_runtime.vs` `sv_fix_test` 13343,
  `sv_eqname` 13383–13393) → `eqv_raw` → `eqv_m`, which runs the collection ladder — `lzfam_p`, `arr_kind`,
  `seqkind`, `mapp`, each twice — before any scalar test. Core's own predicates pay it on every call:
  `(= (type-byte c) 18)` in `prog--nth--2` (core.vs:5307), `(= 1 (js/kr.runtime_atom_p x))` in `-atom?`
  (core.vs:3523), `(= (lazy-tag x) 1145259090)` in `prog-h-reduced?` (core.vs:7397; that constant is over 65,535, so
  each test also allocates a box).
- Share (`values-equal` alone, the floor the skeptic recommends): list-walk 35.5 %, char-scan 29, map-get-int 25,
  vec-seq-walk 18, vec-conj 15.5, atom-swap 15, vec-reduce 13, multimethod-call 5. With the char compare
  (`num-equals/2`) char-scan is 43–48 %.
- Three ways, cheapest first:
  1. core.vs source only, on the fast loop — respell the hot predicates on rows that answer a canonical boolean
     (the `rt-int32?` pattern, core.vs:1683);
  2. program_runtime — a front door in `eqv_m`: two distinct immediates are unequal before the ladder;
  3. emitter — `=` against an integer literal as a raw compare when the other side is a known raw scalar.
- Removes: most for integer compares. NOT established for chars: `eq_raw`'s own comment says a char read from a list
  node may be a distinct block with equal bytes, so a pointer miss does not prove inequality.
- Also here: `map-get-int` calls `prog-h-ident-key?` on every get (26.5 % of the row) — an integer key can skip it.

**T6 — one straight-line allocate and free.** *kernel-alloc* · ceiling, removes part.
- `alloc_block|free_block_off` inclusive: map-assoc 30 %, vec-nth 23, alloc-vec2 22.5, protocol-mono 20.5,
  record-field 17. The bookkeeping the lever targets (`tl_log_note`, `track_alloc_bump`, `tl_forget`, `page_of`,
  twice-derived page and descriptor): 19–24 % on alloc-vec2, record-new, str-concat, vec-nth, map-assoc.
- Where the block is a number, T1 removes it first; the durable rows are those where a block must exist.
- Rule check: free lists stay out of band, nothing zeroed, `tl_forget` before dispatch kept.

**T7 — the native build inlines across files.** *native engine* · native only · **measured 12-02 3:22–3:43 PM ET.**
- The module is about 560 C files compiled `-O2 -fPIC … -fvisibility=hidden`, no `-flto` (`vs-aot.c:891`); the
  kernel alone is 128 files, so `tally_scope_close → tl_desc → tally_scope_toss` and every `ks_load32` are calls.
  Immutable wasm globals are loaded from memory on every use (`ModC.java` 1293–1296): `page_of` executes a hardware
  divide by a constant it reloads.
- Bound from data already in hand: the wasmtime leg folds those globals and is still within ×1.02–×1.22 of native on
  every runtime row, so folding alone is worth a few percent. Inlining is the open part.
- The measurement: the kernel as one translation unit, or `-flto`, on the same emitted C.
- **Measured** (`bench/perfc/runs-2026-12-02/lto/`): the 563 C files of main's `prof_rows` module, built three ways
  with the host's clang 18.1.3 and the product's flags — `-O2` as the product does; `+ -flto=thin` linked by lld;
  `+ -flto` (one whole-program optimization) — and the same ops timed on each and on the product's own `module.so`
  (clang.wasm 22, `-O2`). One process an op, 4 s each, box to itself, load 1.0–1.4. ns an op:

  | op | product | -O2 | thin LTO | full LTO | thin ÷ -O2 |
  |---|---|---|---|---|---|
  | long-add | 0.424 | 0.465 | 0.409 | 0.436 | — |
  | defn-call-long | 0.490 | 0.538 | 0.468 | 0.545 | — |
  | aget-long | 9.43 | 9.52 | 8.92 | 8.85 | 0.94 |
  | kw-eq | 22.1 | 21.7 | 14.6 | 16.7 | 0.67 |
  | vec-nth | 841 | 777 | 590 | 606 | 0.76 |
  | kw-lookup | 808 | 817 | 631 | 593 | 0.77 |
  | record-field | 931 | 981 | 742 | 720 | 0.76 |
  | protocol-mono | 1,425 | 1,493 | 1,213 | 1,189 | 0.81 |
  | map-get-int | 2,929 | 2,931 | 2,037 | 2,152 | 0.70 |
  | char-scan | 1,291 | 1,225 | 877 | 852 | 0.72 |
  | list-walk | 6,749 | 5,470 | 4,391 | 4,799 | 0.80 |
  | vec-conj | 1,223 | 1,077 | 961 | 993 | 0.89 |
  | str-concat | 1,411 | 1,411 | 1,055 | 1,088 | 0.75 |
  | map-assoc | 2,086 | 2,095 | 1,657 | 1,629 | 0.79 |
  | atom-swap | 5,319 | 4,975 | 3,875 | 4,191 | 0.78 |
  | multimethod-call | 16,248 | 16,399 | 12,351 | 12,453 | 0.75 |
  | alloc-vec2 | 2,307 | 2,409 | 1,894 | 1,812 | 0.79 |

  - Over the 15 runtime rows: thin ÷ -O2 geomean **0.775** (0.67–0.94); full ÷ -O2 0.788 — full buys nothing over
    thin. Host clang 18 at `-O2` ÷ the product's module 0.975: the two compilers agree, so the gain is the
    cross-file optimization, not the compiler.
  - On the headline: 22 of the 31 rows are runtime rows; if each takes 0.775, ×17.2 → about ×14.4. The typed loops
    do not move (they were already one function).
  - What it cost here, 4 cores, host tools: `-O2` 26.5 s compile + 0.3 s link; thin 14.3 s + 52.6 s; full 16.7 s +
    93.7 s. Under clang.wasm on wasmtime, and with the per-file object cache (an LTO object is bitcode; the link
    redoes the cross-file work unless ThinLTO's own cache is kept): unknown until measured.
  - Not separated: how much of the 22 % a handful of always-inline kernel leaves would take (`ks_load32`,
    `tl_desc`, the scope legs) without any link-time optimization. One process an op: a cell is good to about ±8 %
    (list-walk read 5,470 and 6,749 on two builds of the same code); the direction is the same on all 15 rows.

**T8 — a def's value read once per loop.** *emitter*
- `prog:lookup-value`: protocol-mono 14 %, protocol-bi 13 (the protocol table's var, read every call), atom-swap 9
  (`+` read by name each iteration: an identity-cache miss, then a by-string scan).
- Lever: hoist the read out of the loop — the hold moves from per iteration to per call. No cache, no ruling.
- The variant that reads without a hold (`global-read-direct`) is a use-after-free under a concurrent redefinition
  unless a def's old value is permanent: **needs a ruling**.

**T9 — the guarded row wrappers** (Perf-C's M3). *program_runtime* · not sized.
- `pg_*`: `pm_enter` (an atomic load + `pm_tick`), a try-table, `pm_leave` around each kernel call. Its inclusive
  share is the kernel work it wraps; its SELF share has not been measured and must be before it is dismissed.
- Where it clearly bites: byte-at-a-time reads, one guard per byte — `rt-known-swap-fn?` (P8), `pg_string_byte_at`.

### 4.2 Paths — one family each

Each is a ceiling of "most of the row"; what the replaced path then costs is in §6 where a gate exists.

**P1 — records.** The views are landed on main (87094f05d3): a record built and read inside one frame is never
built. A record that must EXIST — passed in, carried, stored — is unchanged: a field read 909 ns, a construction
11,729 ns (§2; probe `v2_rows.clj`). The lever that remains is PLAN's M5b, `record-struct`: one fixed-layout block,
a keyword field read as a slot read (65 % of the old record-new under `rt-kvmap-own`). Its real cost is the rest of
the record contract (assoc of a non-field key, dissoc, `=`, hash, ExtCID of an escaped record); the content-identity
question belongs with the rulings.

**P2 — protocol calls** (×365, ×127). 1.4–1.6 µs a call, of which dispatch proper — the table var's read plus the
table lookup — is 19 % / 18 %; 74–75 % is scope close + keep-set + boxing of `i`, the result and the accumulator
(T1, T2). So:
- a call-site cache (type word → method, direct call; PLAN P1 M5c) needs no ruling and is worth the 18–19 %;
- passing the long argument and result raw past a RUN-TIME type guard is what would take the rest, and PLAN §0.1 says
  protocols "call the generic entry": **needs a ruling**.

**P3 — multimethod call** (×563; 14.5 µs). Confirmed. `vfn_acc` is 71 % of the row: the dispatch fn is applied through
the generic apply path (`prog-h-hof-applyv`), `prog-h-mm-best` reads the hierarchy before the exact-key test and
returns a fresh `[true v]`, and the state atom is dereferenced twice. Lever: one deref, the dispatch fn called
directly, the exact-key hit first. A kernel port (`program_runtime.vs` `mfn_call`), so a probe pair, not the fast loop.

**P4 — keyed get** (map-get-int ×120, kw-lookup ×65). `prog--get--2` is 74 % of map-get-int: `-c2-get3` runs
`line-view?`, `prog-h-tuple?`, `type-byte`, `prog-h-ident-key?` before the probe (core.vs:3389–3405), and only a
keyword takes the direct door (5397–5405). Lever: integer keys take the direct probe (51.6 % of map-get-int for the
first two parts). On kw-lookup the whole lever is about 15 %, not the 40 % first claimed: the hash probe itself
(`hm_get` 9 %) stays.

**P5 — walking a seq** (list-walk ×685, vec-seq-walk ×255; 4.3–5.6 µs an element).
- `(first l)`: `prog--first` (core.vs:5024) is dispatch — interface-method lookup 15 %, `prog-h-ea?` 15 %,
  `vs-first` 56 % probing brand fields by string key and comparing type bytes with generic `=`; the read itself is 4 %.
- `(next s)`: `list_rest` (list.vs:235) allocates a fresh list root and SHA-seals it every step (28 % + 21 % of the
  `next`-only gate).
- `(seq v)`: builds a chunk of up to 32 cells, each a 4-slot frame with two tallied stores and a per-element string
  compare of a class name (`prog-h-lzixc`, core.vs:6378); 64–71 µs a call is 32 cells at about 2 µs. (This seat's
  earlier "(seq v) is O(n)" was wrong: it is one chunk.)
- Lever `seq-loop-cursor`: lower `seq` / `first` / `next` on a loop local to a cursor in locals. Ceiling 79 % /
  71 %; what remains (a nil test, a kind switch, the node read, a second generic body for the fallback) is unknown
  until measured. It is new work: the landed doseq cursor changes the `doseq` macro, not a hand loop.
- The list step without a seal per `next` needs the P5 ruling.

**P6 — reduce.** Landed: the vec-cursor range kernel is on main, and vec-reduce reads 16.5 ns there against 1,284
(§2). What it does not take — a reduce with any fn but `+`, or over `(map f v)` — still runs `prog--reduce--3`:
`prog-h-reduced?` is 37 % of it (the boxed constant compare of T5). `(reduce + acc (map f1 v))` over a real vector
costs 748 ns an element on main (probe).

**P7 — characters and strings** (char-scan ×842; str-concat ×22).
- `.charAt` lowers to core `nth` (analyzer.vs:17461). At index 0 it costs 778 ns: two type-byte `=` tests through
  `values-equal` are 48 % (T5). It grows 0.6–0.7 ns a character of index: `str_upos` walks from byte 0 for any string
  of 10,216 bytes or fewer (`str_uwalk`, 8 bytes a step through the load shim): 23 % of the row, 34 % at index 999.
- `(= c \a)` goes through `num-equals/2` → `eqv_m`: 20 % of the row; 201–233 ns alone.
- Lever `nth-direct-leaf`: receiver kind first, O(1) position on an ASCII string. Its own part of the 75.5 % is the
  walk plus the skipped ladder; the rest is T5's.
- str-concat: scope close 56 %, `prog--str--2` 55 %, and 14.6 % counting a string that was just built with a known
  length.

**P8 — atoms** (atom-swap ×222; 5.3 µs).
- One `(swap! a + i)`: the known-fn test `rt-known-swap-fn?` 29 % — seven byte-at-a-time compares of the fn's
  name, each through a guarded wrapper (confirmed); `+` read by name 9 %; the commit loop 53 % (applying `+` 13.5 %,
  generic equality 11 %, CAS 8 %, retire 7 %); boxes for sums past 65,535 12 %. Nothing is sealed on a swap.
- A bare `@a`: 826–915 ns, of which the kernel read is 8 %; the test chain before it 19 % (`-atom?` is
  `(= 1 …)`, T5); scope close 46 %, keep-set 21 %, the boxed add 14 %.
- Lever `swap-known-arith-entry`: a dedicated entry for a core arithmetic fn decided at compile time — about 45
  points of the row plus the 9 % lookup; CAS, pin and retire (17.5 %) stay.
- `known-swap-fn-test` alone (two compares on raw loads): the 29 %, for dynamic sites too.
- `reset!` re-finds a var by name on every call (12–17 % of the gates): confirmed, gate-only.
- A volatile is an ephemeral atom by ruling (core.vs:11636–11646). A plain-write `vswap!` contradicts it and loses
  updates under the auto-parallel runtime: **dropped**.

**P9 — building values that must exist** (alloc-map2 ×510, vec-assoc ×365, alloc-vec2 ×159, vec-conj ×39, map-assoc ×18).
- Seal at the crossing (PLAN P5): real sealing is vec-assoc 55 %, alloc-map2 28, list-walk 14, map-assoc 7.
  Confirmed, and the vector-only step uses machinery that exists (`pvassoc` under the defer flag; readers already
  seal on demand). `origin/perfc/p5-seal` is "not a landing: no pair yet". **Needs John's ruling.**
- vec-assoc without the path copy: an in-place write for a sole holder needs a ruling; the route that needs none
  is the analyzer's existing loop rewrite (`assoc` → `assoc!`) extended to an accumulator initialised from an
  argument through `(transient v)` — gate `vec-assoc-transient`.
- Map literal and `assoc` without the staging vector, the pairs blocks and a key minted and freed per call
  (`rk_kvmapown`): map-assoc 15 %, alloc-map2 13, map-get-int 11.
- vec-conj has no owner yet: `persistent!` 30 %, `values-equal` under `conj!` 15.5, `tally_store` 16, boxing 10.

**P10 — `identical?` inline** (kw-eq ×19). Confirmed: the emitter has no arm for it; `ident_raw` runs `numk` on both
operands before the pointer compare. 47 % of the row; the row then still pays its scope (34 %, T2).

### 4.3 Micro wins — small, local, mostly on the fast loop

Each is one function or one emitter arm; the share is of the row named, on the profiled tree.

| fix | where | share today |
|---|---|---|
| `identical?` as an inline handle compare | emitter (no arm exists) | kw-eq 47 % |
| `rt-known-swap-fn?`: two compares, or at least stop after the first miss of the seven | program_runtime `f_ksw` | atom-swap 29 % |
| `prog-h-ident-key?` not called for an integer key | core.vs:21849 and `-c2-get3` | map-get-int 26.5 % |
| `-atom?` / `-volatile?` answer the kernel's 0/1 directly, not `(= 1 …)` | core.vs:3523–3525 | map-get-int 12–16 %, list-walk 5, multimethod-call 4 |
| `prog-h-reduced?`: the lazy tag compared raw (its constant is over 65,535: a box per test) | core.vs:7397 | 37 % of the generic reduce path (vec-reduce before the range kernel) |
| `count` of a string: read the length from the leaf header | core's `count` on text (`char-count`, `rt-text?`); not opened line by line | str-concat 14.6 % |
| `deref`: test the atom tag first (a future is tested first today) | core.vs:1174–1200 | 19 % of a bare `@a`; 2.4 % of multimethod-call |
| `reset!`: no var found by name on every call | core.vs:11210 | 12–17 % of the `reset!` gates |
| a literal-keyword map read as one row; the keyword carries its hash | core.vs:5397–5405 | kw-lookup about 4 % (the hash) + 10 % (the tests before the probe) |
| no class-name string compare per element when a vector's seq cells are built | core.vs:6378 | vec-seq-walk 4.9 % |
| the multimethod state read once per call | program_runtime `mfn_call` | inside multimethod-call's 71 % (not separable in the profile) |
| `rem` / `quot` by a constant counted pure by the scope proof | emitter `w5-sc-numeric-call?` (`jit_wasm.vs` 11600) | 8.6 ns an iteration of any typed loop that divides by a constant (gate rem-const 9.03 ns against and-const 0.43); a precondition of T2 on aget-long and aset-long |

### 4.4 Dropped, unsupported, refused

| lever | why |
|---|---|
| typed call edges as a separate lever | its frames are almost entirely T1's; about 1–3 % of three rows is its own |
| a first -O1 native tier; compiler-flag micro items | no measurement supports either |
| SHA-256 through the CPU's extension | mitigates work P5 deletes; an identity-corruption risk across hosts |
| a small numeric vector as a tuple by default | no scoreboard row has that shape |
| plain-write `vswap!` | against a standing ruling, and unsafe under the auto-parallel runtime |
| hoisting a scope out of a loop | the iteration scope is what frees the iteration's temporaries |
| a per-thread value stack | refused by PLAN §0 |

## 5. The ceilings

A row's floor under a set of levers is its time × the share of its samples with NONE of their frames on the stack: what is left if every named frame cost nothing. It is a ceiling on the levers' gain, not a forecast — a *part* lever leaves some of its frames' work, and a replaced path costs something (§6). Profiles and times: main after the views, native.

**Taxes only** (T1–T8 free): ×17.2 → **×5.70**. **Taxes and paths** (every lever of §4 free): → **×0.55**. (Applying the native shares to the leg's times, indicative only: ×22.0 → ×7.28 → ×0.70.)

Greedy order — at each step the lever that lowers the geomean most, given the ones above it (overlaps are unioned, so a lever's step is what it adds):

| step | lever | removes | geomean after | this step |
|---|---|---|---|---|
| 1 | T3-tally-internals — the tally's own bookkeeping: one descriptor derivation, the scope log, the flush at every toss | part | ×11.89 | ÷1.44 |
| 2 | P9b-aggregates-direct — map / record / vector construction without staging vectors, key mints and per-call temporaries | part | ×8.75 | ÷1.36 |
| 3 | P4-get-door — keyed get: integer and keyword keys take the direct probe | part | ×6.90 | ÷1.27 |
| 4 | T1-raw-numbers — numbers stay raw across loop carries: no box, no generic add, no keep-set of a number | most | ×4.96 | ÷1.39 |
| 5 | T2-scope-free-when-empty — an iteration or call that builds nothing opens no scope; an empty scope closes inline | most | ×2.89 | ÷1.71 |
| 6 | P5-seq-cursor — first / next / seq on a loop local lowered to a cursor | most | ×2.05 | ÷1.41 |
| 7 | P7-nth-direct — nth / .charAt: receiver kind first, one leaf read; O(1) char position on ASCII | most | ×1.65 | ÷1.24 |
| 8 | T5-scalar-eq — equality on small integers, tags and literals never enters the generic value equality | most | ×1.34 | ÷1.23 |
| 9 | P9c-str-direct — str writes its arguments into one destination; count of a fresh string reads the header | part | ×1.16 | ÷1.16 |
| 10 | P9a-seal-at-crossing — a block is sealed when its identity is asked for, not when it is built (needs John's P5 ruling) | most | ×1.06 | ÷1.10 |
| 11 | T8-global-read-hoist — a def's value (protocol table, core fn) read once per loop, not per iteration | most | ×1.00 | ÷1.06 |
| 12 | P2-protocol-site-cache — protocol call site: cached type -> method, direct call | most | ×0.80 | ÷1.24 |
| 13 | P8-swap-known-fn — swap! of a core arithmetic fn through a dedicated entry; the known-fn test as two compares | part | ×0.69 | ÷1.17 |
| 14 | T4-ks-shim — kernel data loads without a call when encryption is off | part | ×0.65 | ÷1.06 |
| 15 | T1b-number-carry-keep — …and the keep-set (r.cy) that carried the boxed number | most | ×0.61 | ÷1.06 |
| 16 | T6-alloc-fast-path — one straight-line allocate and free per size class | part | ×0.58 | ÷1.06 |
| 17 | P3-multimethod-exact — multimethod: one deref, the dispatch fn called directly, exact-key hit | most | ×0.55 | ÷1.05 |

Adding under 1 % each at that point: P6-reduce-kernel.

What the taxes-only floor leaves, row by row (native). The residual is the row's generic path — the part only a replaced path removes:

| row | now | ÷JVM | left with every tax free | ÷JVM | % of the row |
|---|---|---|---|---|---|
| record-new | 12,169 | ×957 | 5,441 | ×428 | 45 |
| multimethod-call | 16,686 | ×945 | 3,497 | ×198 | 21 |
| alloc-map2 | 8,135 | ×470 | 3,277 | ×189 | 40 |
| vec-assoc | 26,811 | ×347 | 14,521 | ×188 | 54 |
| char-scan | 1,168 | ×884 | 239 | ×181 | 20 |
| list-walk | 5,767 | ×575 | 1,297 | ×129 | 22 |
| atom-swap | 5,184 | ×190 | 2,037 | ×74.8 | 39 |
| record-field | 883 | ×157 | 188 | ×33.5 | 21 |
| vec-seq-walk | 4,027 | ×238 | 521 | ×30.8 | 13 |
| alloc-vec2 | 2,222 | ×168 | 319 | ×24.1 | 14 |
| protocol-mono | 1,445 | ×303 | 95.6 | ×20.1 | 7 |
| map-get-int | 2,801 | ×113 | 491 | ×19.9 | 18 |
| kw-lookup | 747 | ×68.3 | 192 | ×17.5 | 26 |
| protocol-bi | 1,488 | ×153 | 118 | ×12.2 | 8 |
| vec-nth | 838 | ×75.5 | 81.3 | ×7.32 | 10 |
| vec-conj | 1,172 | ×37.5 | 180 | ×5.76 | 15 |
| map-assoc | 2,083 | ×16.3 | 525 | ×4.12 | 25 |
| str-concat | 1,354 | ×24.1 | 220 | ×3.91 | 16 |
| kw-eq | 21.6 | ×19.8 | 4.08 | ×3.74 | 19 |
| aget-long | 9.26 | ×7.56 | 3.6 | ×2.94 | 39 |
| aset-long | 9.22 | ×9.71 | 2.65 | ×2.80 | 29 |
| vec-reduce | 17.8 | ×3.50 | 8.73 | ×1.72 | 49 |

22 rows stay over the JVM with every tax free: record-new, multimethod-call, alloc-map2, vec-assoc, char-scan, list-walk, atom-swap, record-field, vec-seq-walk, alloc-vec2, protocol-mono, map-get-int, kw-lookup, protocol-bi, vec-nth, vec-conj, map-assoc, str-concat, kw-eq, aget-long, aset-long, vec-reduce. Those are the rows whose paths must be replaced (§4.2).


## 6. Hand gates — what a replaced path costs today

Each gate is a row's loop with one thing changed, measured on main after the views (`bench/perfc/h_gates.clj`, `h_gates2.clj`; warm, one process an engine; JVM at n = 1e6). ns an operation.

| gate | native | leg | JVM | native ÷ JVM | what it shows |
|---|---|---|---|---|---|
| long-add | 0.373 | 0.923 | 0.473 | ×0.79 | the typed loop: the floor every gate is read against |
| vec-nth | 720 | 813 | 10.8 | ×66.6 | the row |
| nth-acc-small | 158 | 212 | 10.1 | ×15.6 | vec-nth with the sum kept under 65,536: no number block is ever made (T1's box, keep and free removed; the generic add and the scope stay) |
| nth-acc-long | 131 | 148 | 5.90 | ×22.2 | vec-nth with the read's result declared `long`: does the loop keep a raw accumulator today? |
| protocol-mono | 1,345 | 1,599 | 4.63 | ×290 | the row |
| proto-result-unused | 440 | 505 | 0.194 | — (the JVM folds it) | the protocol call with its result only nil?-tested: the call without the boxed sum |
| deref-result-unused | 239 | 269 | 1.98 | ×121 | `@a` with its result only nil?-tested: a deref without the boxed add |
| aget-long | 9.17 | 12.0 | 1.22 | ×7.49 | the row |
| aget-shape-no-read | 8.38 | 10.2 | 0.839 | ×9.98 | aget-long's loop with no aget: what the row costs once its iteration opens no scope (T2) |
| aget-2x | 11.1 | 14.8 | 2.53 | ×4.39 | two reads an iteration: the scope is paid per iteration, not per read |
| cell-array | 9.48 | 11.6 | 0.438 | ×21.6 | a counter in a long-array slot: what a thread-confined cell costs in typed code today (against swap!) |
| walk-array | 8.77 | 11.0 | 4.90 | ×1.79 | a walk as an index loop over a typed array: the cost a seq cursor lowers toward (P5) |
| eq-count | 577 | 581 | 2.25 | ×256 | `(= (count v) 1000)`: equality of two small integers in user code (T5) |
| eq-small-int | 371 | 375 | 9.68 | ×38.3 | `(= (nth v 0) 1)`: a miss between two small integers |
| char-ident | 101 | 101 | 0.000 | — (the JVM folds it) | `(identical? c \b)` on a char |
| char-eq | 417 | 413 | 2.03 | ×205 | `(= c \b)` on a char: the generic path |
| pair-locals | 0.032 | 0.718 | 0.000 | — (the JVM folds it) | alloc-vec2's work with the pair in two locals: the floor of a pair that is never built |
| vec2-long | 2,635 | 2,791 | 18.5 | ×143 | the carried two-element vector with elements declared `long` |
| deftype-new-call | 3,438 | 3,416 | 9.71 | ×354 | a deftype built and read through its method each iteration |
| list-nth0 | 500,637 | 604,022 | 13.2 | ×37,797 | one `(nth l 0)` per element in an index loop |
| list-first-rest | 5,108 | 5,624 | 12.1 | ×422 | `(first (rest l))` |
| vec-reduce | 16.5 | 23.3 | 6.08 | ×2.72 | the row (the range kernel on main) |
| reduce-fn | 1,526 | 1,539 | 5.74 | ×266 | reduce with `(fn [a x] (+ a x))` in place of `+`: the path the range kernel does not take |
| charat-63 | 711 | 734 | 0.778 | ×913 | `.charAt` at index 63 |
| str-concat | 1,415 | 1,614 | 64.2 | ×22.1 | the row |
| str-of-int | 984 | 1,012 | 15.9 | ×61.9 | `(count (str i))`: one argument |
| multimethod-call | 14,836 | 16,509 | 17.2 | ×865 | the row |
| mm-by-hand | 1,191 | 1,372 | 19.4 | ×61.3 | the dispatch by hand: the method table read once, `(get ms (:kind x))`, the method called (P3) |
| atom-swap | 5,127 | 5,495 | 29.2 | ×175 | the row |
| atom-swap-fn | 4,407 | 4,280 | 31.5 | ×140 | `swap!` with a fn literal in place of `+` read by name |
| vol-reset | 4,385 | 4,315 | 20.5 | ×214 | `(vreset! a (+ @a i))` |
| fnval-read | 431 | 473 | 0.491 | ×878 | a core fn read as a value each iteration, nothing called (T8) |
| vec-assoc | 27,028 | 30,191 | 76.6 | ×353 | the row |
| vec-assoc-transient | 965 | 1,037 | 18.7 | ×51.7 | the same updates through `(transient v)` / `assoc!` (P9) |

**Reading the gates.**

- **T1 is measured.** vec-nth costs 720 ns; 158 ns when no number block is ever made (`nth-acc-small`); 131 ns when
  the read is wrapped in `(long …)`, which keeps the accumulator raw on today's build. The box, its keep-set and its
  free are 78–82 % of the row, and a one-word hint already removes them: the lever is making that automatic. What is
  left — 131 ns against a JVM that reads 5.9 with the same hint — is the `nth` call and the scope.
- **The same on a call and on a deref.** A protocol call whose result is not summed: 440 ns against 1,345. A bare `@a`
  whose result is not added: 239 ns (with the boxed add it is 827–915). The JVM deletes the work of these two gates,
  so they have no ratio.
- **P3 is measured.** The multimethod's dispatch written by hand — the method table read once, `(get ms (:kind x))`,
  the method called — costs 1,191 ns against 14,836: ÷12.5. It is still ×61 of the JVM: the generic `get`, a call
  through a fn value and the boxed sum remain.
- **P9 is measured.** vec-assoc through `(transient v)` / `assoc!`: 965 ns against 27,028, ÷28. (The JVM's transient
  is 18.7 ns; its persistent `assoc`, the row, 76.6.)
- **T5 is measured in user code.** `(= (count v) 1000)` costs 577 ns and a miss between two small integers 371 ns,
  in a loop that is otherwise 0.37 ns. `(= c \b)` on a char costs 417 ns; `(identical? c \b)` 101.
- **T8 is measured.** Reading a core fn as a value costs 431 ns a read, with nothing called.
- **What typed array code costs today.** A walk over a long-array by index is 8.8 ns an element and a counter kept in
  an array slot 9.5 ns an update — ×450–×650 under a seq walk (4.0–5.8 µs an element) and a `swap!` (5.1 µs), and
  still ×1.8 and ×22 over the JVM. A second read in the same iteration adds 1.9 ns to aget-long's 9.2: about 7 ns of
  that row is per iteration, not per read.
- **`(rem i 1000)` costs a scope, not a divide** (probe `bench/perfc/rem_gates.clj`, BENCH-VALIDITY.md §8). A typed
  loop over `(+ acc (rem i 1000))` costs 9.03 ns an iteration on native and 10.3 on the leg; the same loop over
  `(bit-and i 1023)` costs 0.43 and 1.06 (JVM 0.87 and 0.73). The native code multiplies and shifts — no divide
  instruction — but the loop calls `leg:r.so` and `leg:r.sc` every iteration, which the `bit-and` loop does not.
  `quot` the same (7.92 ns). So the two array rows have three separate causes of their per-iteration scope — the
  `aget` (opened marking), the `aset`, and the `rem` — and each costs the whole 8.6–8.8 ns alone: aget with a mask
  in place of the `rem` is 8.76 ns, aset with a mask 8.59. T2 moves those rows only when it proves all of them.
- **Not chosen today.** A pair held in two locals is free (the loop folds). A carried two-element vector costs
  2,635 ns whether or not its elements are declared `long`: no tuple is picked. A deftype built and called through
  its method each iteration: 3,438 ns.
- **The generic reduce.** `(reduce (fn [a x] (+ a x)) acc v)` costs 1,526 ns an element where `(reduce + acc v)`
  costs 16.5: the range kernel takes `+` alone.
- **`swap!` with a fn literal** in place of `+`: 4,407 ns against 5,127. The known-fn test is not what a literal
  pays; the unknown-fn loop is as slow. `(vreset! a (+ @a i))`: 4,385 ns.
- **A defect met by a gate** (not on the scoreboard; for its owner): `(nth l 0)` on a 1,000-element LIST costs
  500,637 ns a call, against 13 ns on the JVM. Whatever `nth` does with a list, it does it to the whole list.


## 7. What needs John's ruling

| ruling | lever | what it decides | the numbers |
|---|---|---|---|
| seal at the crossing, not at construction (PLAN §4 item 3) | P9, P5 | whether an unpublished value has an ExtCID before something asks | vec-assoc 55 %, alloc-map2 28, list-walk 14, map-assoc 7 |
| ~~the batched flush as the default~~ — not a ruling: it has been the boot default since 2026-11-13 (`boot.vs` 13955–13956, 14091; §4.1 T3) | T3 | — | the T3 shares were measured under it |
| a raw long argument and result past a RUN-TIME type guard | P2 | whether a protocol call may take a typed entry its site proves only at run time (PLAN §0.1 says the generic entry) | the 74 % of the protocol rows that is not dispatch |
| a def's value read without a hold | T8 variant | whether a redefined def's old value is permanent | protocol 13–14 %; the hoist needs no ruling and takes most of it |
| in-place `assoc` for a sole holder | P9 | whether "an in-place store is a write" extends to a persistent vector the program has read | vec-assoc's scope share (36 %); the transient rewrite needs no ruling |
| native first when the build is cheap | interpreter tier | reverses BUILD-CUTOVER §5b R3's default | `INTERPRETER-TIER.md`: a cached native build is 3.4 s, the interpreter's IR 3.8 s |

## 8. Bench integrity: levers that would empty a row

The scoreboard was repaired twice on 12-02 because a row stopped doing its work on one side (BENCH-VALIDITY.md §3,
§5). Two levers here would do it again, and their gain must not be banked from the row as written:

- **The unshared atom** (`origin/perfc/unshared-atom`, extended to an explicit loop): atom-swap's atom is a
  frame-local that never escapes, so the row would become a local add against the JVM's CAS. The real-program win
  stands (Perf-C: a museum atom counter 15,976 → 12.2 ns); the row must then pass its atom in as an argument.
- **Aggregates never built in the frame**: already the case for records on main; alloc-vec2 and alloc-map2 carry
  their value to the next iteration and are still built (2,136 and 8,340 ns on main).

**The stored table.** None of the 31 rows stores a built value, and a frame-local value is what a compiler elides.
By the coordinator's ruling (12-02, 2:12 PM ET) the scoreboard now prints three more rows beside the 31, with their
own geomean and outside the headline: a record, a two-key map and a two-element vector, each built and stored through
an atom every iteration (the atom an argument, so eliding a frame-local atom cannot empty them). Built and stored
costs 7.4–14.3 µs against the JVM's 24–27 ns: STORED GEOMEAN native ×400, wasmtime ×453 (BENCH-VALIDITY.md §7).
The target stays on the 31; these three are where P1, P9 and T6 show up when a value must exist.

A defect met while building those rows: a value replaced in an object-array slot is not freed, and a loop doing
that ends "out of memory: no memory left in the slab" (`runs-2026-12-02/v2/vs-native-run1-oom.txt`). The atom's write
is the store that frees. Routed to Perf-C by the coordinator.

## 9. Unknown until measured

- What T1's mid-loop exit costs per iteration, and whether the guard keeps the rows' answers on non-long operands.
- The removable part of every *part* lever: T3 (descriptor, log, flush), T4 (call against load), T6.
- T7: measured for whole-module link-time optimization (§4.1). Still unknown: its build cost under clang.wasm and
  with the object cache, and how much of it a few always-inline kernel leaves would take alone.
- T9: the guarded wrappers' self time.
- The cursor's per-step cost (P5) and whether chars are canonical blocks (T5 for chars, P7, P10).
- Why aset-long's loop opens a scope with no `rem` in it (gate aset-and), and which node of a `rem` fails the
  purity proof (`VS_RUNG=why` names both); what `U_1503` under `lookup-value` does on the protocol rows.
- How far the headline's ±4 % run-to-run spread narrows with more processes a side (BENCH-VALIDITY.md §7).
- The front's compile latency (32 s for a 100-line program), outside the scoreboard.
- §4's shares on main after the views, lever by lever: they are the profiled tree's (82d7f54737). §3 and §5 are
  re-profiled on main and agree for the rows the landing did not touch; the two record rows were rewritten in
  between, so §4's record shares describe the old rows.

## 10. Receipts

- Profiles, matrix, the query tool: `bench/perfc/runs-2026-12-02/prof/` (the per-op reports and stacks at
  `bench/research@3a213986aca`).
- Baselines: `runs-2026-12-02/baseline-fixed-rows/` (82d7f54737), `baseline-main/` (main after the views).
- The profiles on main: `runs-2026-12-02/prof-main/{matrix.tsv,batch.txt}`.
- Probes and gates: `v1/`, `v2/`, `q6-gates/`, `h-gates/`; sources `bench/perfc/{v1_rows,v2_rows,q6_gates,h_gates,h_gates2}.clj`.
- The analysts' 53 levers with the skeptics' verdicts, verbatim: `receipts/levers-all.json` on the mailbox branch
  `bench/research-updates` (257 KB; kept out of this tree).
