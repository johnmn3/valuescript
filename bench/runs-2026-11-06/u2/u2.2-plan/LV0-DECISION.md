# U2.2 LV-0 — the line view's representation: DECIDED (slab struct)

_Decided 2026-11-07 by the successor lane, on the LV map's settling probe run on the installed
pair `61a516ab` (verified by sha before the compile) plus the tally/code reading the LV map
banked. Probe: `lv0_probe.vs`, output `probe-out/lv0_probe.out`, data `probe-data/v500k.txt`
(500,000 lines, 6,407,294 bytes — a generated stand-in in measurements format; the decision
turns on per-build costs and freeing behaviour, not on the canonical file's bytes)._

## The probe's numbers

| candidate                                                              | build ×1 | build ×1000           | readback                                    |
| ---------------------------------------------------------------------- | -------- | --------------------- | ------------------------------------------- |
| frame — `(frame-create 'LV01 6)` + 6 slot stores                       | 34 µs    | 25 µs/build (25 ms)   | leaf identical?, hi = byte count: true/true |
| struct — `vs.core/line-range-of` (the struct genus as it exists today) | ~115 ms  | ~345 ms/build (345 s) | first line correct                          |

Box load was ~30 throughout; the frame's 25 µs and the struct's ≥115 ms were read minutes
apart in the same run, so load is common to both and cannot explain a >4,000× gap. U1's
quieter-box read of the same constructor was 34 ms (u1/RESULT.md, flagged there as
unattributed). The struct number is therefore ≥34 ms in every measurement ever taken —
**34× over the ≤ 1 ms construction bar at best** — while the frame passes with 40× headroom.

**Attribution (static, core.vs:16216–16252):** `line-range` calls `line-range-shape` on
EVERY build, and the build path makes **three `rt-var-find` calls through the var registry**
(shape, word, lay) before the struct alloc and its four stores. The cost is the per-build
var finds, not the struct block: the block alloc + stores are the same operations the frame
candidate measures at 25 µs. Holding the shape/word/lay once is the standard pattern and is
core.vs work inside LV-1's own constructor row.

**Drop leg (honest limit):** snapshot pages/regions were flat after a scope drop for BOTH
candidates (897 pages, 56 regions throughout) — page granularity cannot see 1,000 small
blocks, so the probe does not decide freeing. Freeing rests on the code reading the LV map
banked firsthand: a raw frame's stores hold their values and `tl_freeable` refuses it
(tally.vs:1062–1068) — a frame view, its leaf and its caches stay for the run; the tally
reads a struct's ref fields by shape and can free it (tally.vs:1047–1058). A
block-class-granular drop read (snapshot `:classes`) is owed by the LV lane in pair 1.

## The decision: **slab struct** (LineRange's genus), with a new typekey/shape for the view

1. **Freeing is decisive.** The struct is freeable today with no kernel edit. The frame is
   freeable only with a new `tl_value_form`/`tl_edges` row in tally.vs — a kernel-source
   edit and a kernel rebuild (the charge named at U2.1-CHANGES.md:51, 1,236 + 360 s) that
   U2.2-CHANGES §2's build order does not contain — and a generic value-form row is unsafe
   while raw ints sit in slots (tally.vs:990–995); the view's lo/hi/lim ARE raw ints, so
   the frame would need a bespoke arm on the LZST precedent, designed and proven inside a
   unit whose frozen list never budgeted it.
2. **Construction is fixable on the struct route, structural on neither.** The frame's
   25 µs is the slab floor both candidates share; the struct's measured cost is a named
   mechanism (per-build `rt-var-find` ×3) with its fix inside LV-1's constructor row:
   hold the view's shape/word/lay once (first-use claim, the same lazy pattern LV-1
   already specifies for the caches). The SPL done-bar row (split-ms ≤ 1 ms at 500k) and
   `line_view_test` verify that fix on probe pair 1; if a shape-held struct constructor
   still misses 1 ms, this decision reopens on that evidence.
3. **The struct's other costs are already priced.** The 11 struct-gated core sites and
   port `cnt`'s refusal are enumerated LV-2/LVp rows of the frozen change list. The frame
   route's costs (tally row, rebuild, bespoke arm) are priced nowhere.

## What this settles downstream

- LV-1's constructor holds the view's shape/word/lay once; no per-build var finds.
- No kernel leg enters U2.2's build order for LV; §2 stands as written.
- The census D1 assumption (a typekey FRAME, type-byte −1) is superseded: the view is a
  struct (type-byte 26 genus) with its own shape; the §1e ledger row records the
  line-view typekey as a struct shape, and seqkind kind 5 stands as LVp-1 has it.
- Cache/protocol questions in the LV map (claim-first vs loser-frees; closure slot vs
  port-native cache) are NOT settled by this probe — they ride to the planner merge's
  decision list unchanged.
