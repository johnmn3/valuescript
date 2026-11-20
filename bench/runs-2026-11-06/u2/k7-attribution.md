# K7 — the box table's leak: attribution (c-speed U2.0 product 4-K7)

Written 2026-11-06 07:20 PM ET. Pair 3261508d85821993 (`vs/src/vs/kernel/wasm/valuescript.wasm`); kernel
`vs/src/vs/kernel/wasm/kernel.wasm`; program runtime `vs/.work/bake-cut/wat/program-runtime.wasm` (the module
`rigs/k1_first_push_rig.py` uses; no `program-runtime.wasm` sits beside the kernel). Every line cite below was read this
session. Measured by `vs/wasm-threads/tests/kernel_direct_boxcache_unit.py` (cases b5-b7 added), receipt `rigs/k7.log`.

## 1. The measured red (rig, one run)

2^17 distinct INT32 values past 4,095 through `leg:runtime.box-i32`, nobody holding any result, tally depth 0:
live class-3 blocks (kernel `alloc_census`, after epoch advance, sweep and `tally_flush`) 12,196 -> 143,268: **grew
131,072 = every box minted, 32.00 B per element** (b5 FAIL). The same 2^17 mints inside one open tally scope, then
`tally_scope_toss`: **grew 0** (b7 PASS control). The last box the memo answers is intact (b6 PASS). So the leak is in
what depth 0 does with a box, not in the box.

Consistency with U2.0-RESULT §2 (a): `vec-reduce-plain` kept 995,905 class-3 blocks at n = 1,000,000 = n - 4,095
exactly, one per element past the small-int table (U2.0-RESULT.md:70-79). The rig's 1-per-mint at depth 0 is the same
shape. I did not measure the bench's tally depth directly; that it runs at depth 0 is inferred from this match.
(The brief's "48 B per element" is the research pair's number; on this pair the box is 32 B, `transduce`'s other 74 B are
the cells, U2.0-RESULT.md:79-83.)

## 2. One box's life (past the 4,095 table)

All in `vs/src/vs/kernel/wasm/program_runtime.vs`, `cbox_i32` (exported `leg:runtime.box-i32`), :18147-18176:

1. `v >= 4096` (:18149): slot `e` in `$bdm` (:18139, `(tmemo 0 524288)`: 65,536 entries of [value:4][box:4], this
   thread's, direct-mapped by `v * -1640531535 >> 16`, :18150). A hit that checks out is returned (:18151-18158).
2. A miss mints a fresh class-3 block: `runtime/runtime_box_i32` (runtime.vs:3355-3361: `alloc_block 3`, INT32 cid, payload
   at +16). Nothing holds it yet.
3. If no scope is open (`tally_scope_current` = 0, :18169): `tally_hold b` (:18170) — the memo's counted hold, count 1.
   The evicted occupant `old` (word at `e+4`, :18171-18172) goes to `tally_release old 1`, then `e` is overwritten
   (:18173-18174). If a scope IS open, none of this runs: the box is returned as the scope's (the comment at
   :18160-18168 says so) and the scope's toss frees it — which is what b7 shows.
4. Who holds the box thereafter: the memo (counted, until evicted) and the caller's frame (**uncounted**: a local, an
   argument, an accumulator).
5. Eviction: `tally_release old 1` (`tally.vs:2810-2827`). `old` is counted (the memo's hold) and not in a log (depth 0, no
   log), so it reaches `tl_keep_rel v 1` (tally.vs:2825, :2829) = `tl_keep_run` (tally.vs:2655-2665): **the run's scope
   holds `old` once, sets the run-kept bit `TALLY_F_KEPT`, and never lets go** (tally.vs:2646-2654: the run's scope
   "never tosses ... keeps a block by HOLDING it once ... and never lets go"). Then `tally_drop old` removes only the memo's
   hold. Net count stays 1, for ever.
6. Run end: nothing frees it. The run's keeps are never released; the process ends with the slab.

Why the run keeps it: `tally_release`'s own comment (tally.vs:2800-2809): a raw holder lets `v` go "while the program may
still hold v uncounted"; a drop alone "would free it at the next flush, under that holder". At depth 0 the uncounted holder
is a frame of the run itself, and no event in the tally says when that frame ends. So the leak is the price of a safe
release with no holder-end event: every box the memo evicts is kept by the run (65,536 stay as the memo's, the other
n - 65,536 as the run's keeps; b5's 131,072 = 65,536 memo-held + 65,536 run-kept).

## 3. The fix's design

**The brief's sentence ("a box evicted from the cache and no longer held is freed") cannot be implemented inside
`cbox_i32`'s eviction arm.** "No longer held" is not decidable there: the holder is an uncounted frame at depth 0. Freeing
at the eviction (dropping instead of releasing) is a use-after-free for any frame that still reads the evicted box
(`(let [a (inc 5000)] ... later mints that collide ... a)`); a delay or ring is a grace period, which is not correctness
(CLAUDE.md rule 12). Replacing the release by a drop is the one-line edit NOT to make.

What the tally does give: a box minted **inside a scope** is the scope's, skips the memo, and is freed at the toss
(:18160-18168; b7). So the producer fix is to give the minting loop a boundary that ends its frames' holds:

- **Design (recommended).** The runtime's reducing rows that mint an accumulator box each step — the `reduce` / `transduce`
  step loops in `core.vs` (which row exactly I have not read this session; U2.1 reads it) — run in a tally scope per
  step or per chunk, carrying the accumulator out with `tally_scope_keep` into the parent at the boundary (the S-G5 shape,
  `kernel_direct_tally.py` `s_g5_outer_scope`: "a long-lived outer scope around 200 short scopes"). Boxes minted inside
  are then the scope's and the toss frees them; the memo is not touched; the run keeps nothing. Files: `core.vs` (the
  rows) + `program_runtime.vs` only if a row export is needed (U2.0-RESULT §2 (b) already lists the `rt-afn` row as a port
  item). **This reaches a third file beyond the brief's `runtime.vs` / `program_runtime.vs`**; the brief's file line
  (c-speed-unit2-transducer-core.md:845-846 "runtime.vs and/or program_runtime.vs") should be corrected to include it.
  Unmeasured: the per-step scope's cost (a toss of a never-materialized scope is two global writes, tally.vs comment at
  `tally_scope_toss`; whether a mint materializes the log is not read) — U2.1 measures it before freezing.
- **Alternative that makes K7 moot for `transduce`.** U2.1's native reduce per representation keeps the accumulator
  unboxed (an i32 slot) so no box is minted per step; the cache is never reached. K7's rig case then stays as the guard
  for generic code that still boxes.
- **Not a fix:** bypassing the memo at depth 0 (mint, no memo, no keep): nothing outside a scope ever frees a block
  (:18164-18166), so it leaks the same 32 B, and it re-breaks `lazy-tag`'s hot-value case that the fill-only memo broke
  (:18162-18168).

## 4. Done bar

- Rig: `kernel_direct_boxcache_unit.py` b5 green (growth <= 65,536 + 64 for 2^17 mints: the cache's own residency and
  nothing else), b6 and b7 stay green, b1-b4 unchanged. Today 6/7, b5 FAIL (`rigs/k7.log`).
- Brief's bar: `transduce` kept < 4 B per element at n = 1,000,000 (`xf_bench.vs`'s `transduce` row), basis computed in the
  brief: a 65,536-entry memo of 32 B boxes is ~2 MiB = 2.1 B per element. Note the bar is per row, not per box: the
  cells (64 B + 128 B per 32, U2.0-RESULT.md:70-79) are separate units (U2.1's native reduce); K7 alone moves
  `transduce` from 106 B to ~74 B, not under 4 B. Its 1BRC effect is ~0 (brief :849).
