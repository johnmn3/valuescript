# C11 — mapcat's inner walk: where the 28.7 allocations an input element come from

Scoreboard row 7 (perfc/base PERF-SCOREBOARD.md §1, §2 item 7): `(reduce + 0 (map f (mapcat (fn [x] [x (inc x)]) (range n))))`,
28.7 allocations an input element in every fused arm. Re-derived 2026-11-30, 4:39 AM ET, box `vm` (4 cores Xeon 2.10 GHz),
load 5.4–6.1 (allocation counts do not depend on load).

## The probe and the pair

- Probe: `bench/c11/mapcat_attr.vs` (this directory). Rows r1…r8 rebuild F1's emitted inner walk by hand one form at a
  time over `i` in `[0, n)`; the difference of two rows is that form's allocations. r9 is the scoreboard row itself.
- Command: `VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 bin/vs run bench/c11/mapcat_attr.vs 100000`
  on the tree's shipped pair (`src/vs/kernel/wasm/valuescript.wasm`, builder f7a16406d0478f27), tree
  claude/perf-mapcat-c11 @ 3e28f5c0cf (the shipped pair does not carry this branch's change: it is the BEFORE).
  Counts by `vs.core/start-alloc-tracking` / `stop-alloc-tracking` (per size class), one tracked run after a warm one.
- Log: `/workspace/1brc-z/logs/c11/attr-fine-100000.log` on the box (n = 100,000) and `attr-fine-20000.log`.

The hand walk r8 reads **28.718** an input element; the row r9 reads **28.719** — the hand walk is the row.

## What F1 emits (the producer of the walk)

`src/vs/macros.vs` `-f1-body`, the `"mapcat"` arm (lines 3545–3555 at 471fbc5327, THE INNER WALK):

    (recur NXT (loop [ys (clojure.core/seq CALL) ac acc]
                 (if ys (let [y (clojure.core/first ys)] REST-OF-STEPS… (recur (clojure.core/next ys) …)) ac)) …)

with `CALL` the beta-reduced fn literal: `(let [x v] [x (inc x)])` — a vector literal built per input element, then walked
as a seq. Every allocation below is one of the forms in that emission.

## The sites, each with its count (allocations an input element, n = 100,000; class sizes in bytes)

| # | form in the emitted walk | producer (file: line at 471fbc5327) | allocs / el | by class |
| - | ------------------------ | ----------------------------------- | ----------: | -------- |
| 1 | `[x (inc x)]` — the vector literal | analyzer emits IRVector → `src/vs/core.vs:9286` `prog--vector--2` → `rt-vconj-lin` (kernel VEC): a root and a tail leaf — **the 1,152-B small vector** | 2.000 | 2 × 576 |
| 2 | the elements stored in it | Longs past the inline-int range stored boxed (68.9 % of the inputs here) | 0.689 | 0.689 × 32 |
| 3 | `(seq ys)` over the vector | `core.vs:4997` `prog--seq` → `core.vs:4956` `prog-h-seq-plain` (a vector is chunked) → `core.vs:6365` `prog-h-lzixc`: the next-chunk thunk `(fn [] (prog-h-lzixc …))`, its carrier `lazy-seq-named` (`core.vs:1505`: frame, atom, the atom's state frame, the `(fn [] (lazy-force a))` closure), and one `prog-h-lzcc` chunk cell per element (`core.vs:6345`) | 16.000 | 4 × 32 · 7 × 64 · 5 × 128 |
| 4 | `(first ys)`, element 0 | `core.vs:5024` `prog--first`: the element read back out of the cell, boxed when past the inline range | 1.345 | 1 × 32 · 0.345 × 128 |
| 5 | `(next ys)`, element 0 → 1 | `core.vs:5061` `prog--next` | 0.655 | 0.655 × 128 |
| 6 | `(first ys)`, element 1 | `prog--first` | 1.000 | 1 × 32 |
| 7 | `(next ys)` after the last element | `prog--next` → the chunk tail's carrier forced: `lazy-force` (`core.vs:1677`) runs the thunk `prog-h-lzixc` at j = n (nil) and swaps the atom | 6.000 | 5 × 32 · 1 × 64 |
| 8 | `(f y)` and `(+ ac …)` | the map step's result and the inner accumulator as boxed Longs | 0.690 | 0.690 × 32 |
| 9 | the inner `loop` (vs. a `let` chain) | the loop's carried `ys` / `ac` | 0.345 | 0.345 × 128 |
|   | **total** (r8, the hand walk) | | **28.718** | 12.37 × 32 · 8 × 64 · 6.34 × 128 · 2 × 576 |
|   | the row r9 | | 28.719 | |

So the vector literal (sites 1–2) is 2.7 of the 28.7; **walking it as a lazy seq (sites 3–7) is 25.0** — seq's chunk
machinery, built for a 32-wide chunk and a lazy tail, spent on two elements and then torn down by the final `next`.

## Why ZH=1 is worse (129.5–132.3) than ZH=0 (26.98–28.7)

`VS_ZH` is on by default on grok/zero-heap-z (analyzer.vs `zh-on?`: on unless "0"). `auto-walk-analyze`
(analyzer.vs:12795; line 12814 `zh (if (zh-on?) (zh-walk-top f5 ns) f5)`) runs the ZH walk **before** F1. Its spine
(`zh-sp-site`, analyzer.vs:10434) takes any terminal `reduce` / `count` / `last` over a provable pipeline and rewrites it
into the releasing lazy helpers — `NAME__zhsp-mc` (`zh-sp-def-mc`, 10208) and `NAME__zhsp-map` (`zh-sp-def-map`, 10196),
each a `(lazy-seq … (cons v …))` per OUTPUT element, walked by `NAME__zhsp-reduce` (10297). It never asks whether F1
would have taken the site whole. F1 then sees no site (the reduce is now over the helpers) and the inner walk never runs:
a lazy carrier (frame, atom, state frame, closure) plus a cons cell per output element per stage, plus the same
seq-of-vector walk inside `zh-sp-def-mc`.

MEASURED (bench/c11/mapcat_rows.vs, pair 67446ee45d5925ac landed from grok/zero-heap-z @ a6eeb479b9):

| n | VS_ZH | mapcat → map → reduce + | allocs / el | by class |
| - | ----- | ----------------------- | ----------: | -------- |
| 20,000 | 1 (default) | 93,477 ns | 129.51 | 68.2 × 32 · 37.2 × 64 · 22.1 × 128 · 2 × 576 |
| 20,000 | 0 | 24,504 ns | 26.98 | 10.98 × 32 · 8 × 64 · 6 × 128 · 2 × 576 |
| 100,000 | 1 (3 processes) | 96,668 – 105,613 ns | 132.33 | |

`(reduce + 0 (mapcat g (range n)))` alone under ZH=1: 85.5 / el; the map stage adds ~44 more (22 a stage-element).
This is a precedence defect, not a ZH design point: over a source that is no lazy seq — `(range …)`, `(vec …)`, a vector
literal — F1's loop builds no seq at all, so the spine has nothing to release.

## The fix (claude/perf-mapcat-c11)

1. cf74b0af52 THE FUSED SITE FIRST (analyzer.vs `zh-sp-f1-takes?`): `zh-sp-site` declines a `reduce` / `transduce` that
   F1 takes whole over `(range …)`, `(vec …)` or a vector literal. Every other source — a symbol may name a lazy seq,
   `line-seq`'s included — keeps the spine, so the zero-heap seat's stream work is untouched.
2. 3e28f5c0cf THE LITERAL INNER (macros.vs `-f1-mc-lit`, `-f1-mc-lit-walk`): a mapcat step whose fn is a
   beta-reducible literal of one param whose body is a single vector literal of 1–8 elements never builds the vector:
   each element is bound once, in order, under its own `(let [p v] e)`, and the inner walk is a counted loop selecting the
   i-th bound element — removing sites 1–7 and 9. Anything else (a named fn, a fn returning a non-literal) keeps the seq
   walk unchanged.
3. f39d434aef the records of both (scoped harvest of macros.vs and analyzer.vs; RECORDS-CHECK 18742 · stale 0 · doubled 0).

Not addressed here (next, if wanted): a mapcat whose fn RETURNS a vector at run time (not a literal) still walks it as a
seq (sites 3–7, 25.0 / el); a by-index walk over a run-time vector would take that to ~6.
