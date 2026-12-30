# Unit 8 — retire the shape passes

Skeleton spec for unit 8 of `docs/type-system/PLAN.md`. Written 2026-12-11 (ET) at main `73cc31ba0f2`; the line numbers
below were re-read at `6b982c40dcc` (the files cited did not change between the two). Every line number was read this
session; anything not read is marked NOT VERIFIED.

## 0. The unit

Units 2, 3 and 5 restate the analyzer's shape passes as typed rules: unboxing from the type table, ownership and
effect rows from per-definition summaries, and fused pipelines planned from types. Unit 8 deletes each shape pass that
a typed rule now covers. Each deletion is its own commit, and the commit says which rule covers the pass and quotes the
A/B receipt. The A/B is: the pass's pins stay green with the pass switched off, and the board does not move. The pins
stay as pins (PLAN §6, line 312: "As each lever moves onto types, its shape pass is retired in a commit that says why,
and its tests stay as pins."). A pass that no typed rule covers stays, and §1.2 gives the reason for each one. The unit
adds no rule and no speed. Its only product is a smaller analyzer whose fast paths all come from typed facts.

The plan's row, verbatim (`docs/type-system/PLAN.md:343`):

> | 8 | **Retire the shape passes** that units 2, 3 and 5 subsume, one commit each, saying why | `analyzer.vs` no longer holds the retired passes; their tests pass on the typed rules | none: the board must not move |

## 1. What exists today

### 1.1 Where the passes are entered

- **The whole-program hook.** `auto-walk-analyze` is at `src/vs/analyzer.vs:16324-16357`. `auto-walk-eligible?` starts
  at :16244, and `vs-analyze` calls `rd-hook?` (DEFER) at :16370 before it. For each root form the order is:
  - KSR, `ksr-walk-top`, :16327;
  - F5 `agg-walk-top` and F6 C9 `f6-c9-top`, :16342-16343;
  - ZH, `zh-walk-top`, :16346;
  - F1, `f1-walk-top`, :16349;
  - `zh-splice`;
  - the `->>` arrow walk, `(vs.macros/auto-walk-form f1 true)`, :16351.
- **Per-form hooks.**
  - `vs-analyze-list` (:6798) enters SBV at :6817 (`sbv-reduce-form`). It enters THE LINE SOURCE at :6823, THE
    UNSHARED ATOM and ESC at :6824 (`ua-let-form`, which calls `esc-sra-let` at :6669), THE VIEW IN FLIGHT at :6825
    (`rv-form`) and THE COUNTED RANGE at :6826 (`rng-doseq-form`).
  - `vs-analyze-list-tail` enters `rv-pinned-form` at :5120.
  - `vs-let-core` (:1293) enters SBV at :1296 and L21 at :1298 (`lu-let-form`).
  - `vs-loop` (:1332) enters THE VIEW CARRIED at :1334 (`cvw-loop-form`), L21 at :1348 and SBV at :1351.
  - `vs-analyze-vector` enters THE SMALL VECTOR at :537-540.
  - `rvm-hit` is called at :3768.
  - L21's other entries are :586, :609 (`lu-literal-form`), :788 (`lu-stmt-form`) and :1917 (`lu-note-def!`).
- **ZH's sub-passes.** `zh-walk` drives ZH's reduce site, OWNED LOOP, zh-sp, SEQ CURSOR and its FOLD, TEXT CURSOR,
  rm-site and the T8 hoist. They are reached only through it, so `VS_ZH=0` (:12354) turns all seven off at once.
  `VS_F1=0` (:6995) also removes the verdicts that AGG, ZH and PAR read (the F1 header, :6988; `auto-walk-eligible?`
  :16283-16290). **Neither switch is a single-pass A/B.**
- **The kernel.** THE IN-FRAME VIEW `dvw` is `src/vs/kernel/wasm/program_runtime.vs:18845-19523`. It is entered from
  `clobox` (:19524) by `(dvw_walk (wasm/+ hold 24))` at :19536.
- **The rung.** Its per-rule switches are `w5-f3-on-bit` / `w5-f3-read-mask`, `src/vs/jit_wasm.vs:2182-2189`. They
  read `VS_F3a b c d e f h i j r`, `VS_RUNG` and `VS_T1`.
- **The switches do not reach the guest.** `src/vs/main/build.vs` `guest-env-args` (:251-260) is the `--env` list the
  front hands the builder (`builder-argv`, :635-639). It names none of `VS_ZH`, `VS_SBV`, `VS_KSR` or `VS_PAR`, nor
  `VS_F3i` or `VS_F3j`.
  - `guest-switches` (:262-265) is what the compile cache keys on (the "switches" line, :2093; `lib-stream-dir`,
    :1127). It names none of `VS_ZH`, `VS_SBV`, `VS_KSR` or `VS_PAR` either.
  - build.vs:253-256 records the same defect for `VS_T1`: a module byte-equal with and without the switch.
  - `scripts/mesh-fast:6` (`GUEST_SWITCHES`) does name `VS_ZH`, `VS_KSR`, `VS_SBV`, `VS_PAR` and `VS_ESC_TRACE`.
  - So `VS_ZH=0 bin/vs test …` can run the pass it means to turn off. NOT VERIFIED by a run (§3 step 0 measures it).

### 1.2 The retirement map

Columns:
- **lines**: the section header to the next header, inclusive, read with `sed -n` at this tree.
- **gate**: the switch the pass reads. "none" means no switch exists.
- **pins**: files under `test/vs/` unless another path is given.
- **by**: the unit whose rule subsumes the pass, or STAYS with the reason.

Sizes measured here: `analyzer.vs` is 23,850 lines (`wc -l`), not 23,597 (PLAN.md:22). `jit_wasm.vs` is 19,579
lines, `macros.vs` 9,666 and `program_runtime.vs` 97,062.

| # | pass | where | lines | gate | entry | pins | by |
|---|---|---|---|---|---|---|---|
| 1 | THE SMALL VECTOR (tuple) | analyzer.vs 469-536 | 68 | `VS_TUPLE=force` :477 / `=lit` :517, opt-in | `vs-analyze-vector` :537 | `small_vector_tuple_test.vs` (mk2 :11) | **u2**: the table's tuple `[T…]` (`docs/wave8-perf/P3-immediates.md:159`). Removal written 2026-12-18, NOT BUILT, NOT TESTED (§3.2) |
| 2 | the rung's per-rule switches, `w5-body-rung-frame?`, `w5-rung-mt-static`, T1's one-accumulator premise | jit_wasm.vs 2182-2189; :3960; :3843; :12796 (`w5-t1-plan` :12812) | — | `VS_F3a`…`VS_F3r`, `VS_T1` | the rung (`w5-rung-mt` :3717) | `jit_long_rung_test.vs` (P1-P6 :24-29, bound :39), `rung_loop_test.vs` | **u2** (`U2-unboxing.md` §3 step 8, §6 "This unit → unit 8") |
| 3 | ESC | analyzer.vs 6378-6797 (with `ua-let-form` 6668, `ua-let-form1` 6723-6797, `esc-sra-let` 6568, `esc-zh-loop` 6630) | 420 | none (`VS_ESC_TRACE` :5925 traces only) | :6824 → :6669 | `escape_analysis_test.vs` (q-vol :15 … r-unseen-callee :64; bounds :95-116) | **u3**: binding classes (`U3-effects-ownership.md` §2.3) |
| 4 | THE UNSHARED ATOM | analyzer.vs 5897-6377 | 481 | none | :6824 | `unshared_atom_test.vs` (q-counter :12, q-dotimes :15; <100 at :331-339) | **u3**: a cell whose effect row stays in its frame (PLAN §6) |
| 5 | ZH's OWNED LOOP ACCUMULATOR | analyzer.vs 12737-12906 (`zh-loop-site` 12830) | 170 | `VS_ZH` (with all of ZH) | `zh-walk` | `zh_local_seed_test.vs`, `linear_accumulator_test.vs` | **u3**: "an owned value consumed once" |
| 6 | KSR | analyzer.vs 14067-16243 | 2,177 | `VS_KSR` :14091 | :16327 | `k6_ksr_local_init_test.vs`; museum `c17-keyed-state/map_loop_state.vs` | **u3**: owned state, scalars from the table (the plan's §1 row "keyed state is scalars") |
| 7 | SBV | analyzer.vs 946-1282 | 337 | `VS_SBV` :962 | :1296, :1351, :2766, :6817 | `sbv_static_binding_vecs_test.vs` (fib :13) | **u3**: a binding that only its frame reads is never built |
| 8 | THE VIEW IN FLIGHT · ITS METHODS · CARRIED | analyzer.vs 3599-3835 · 3836-4088 · 4089-4460 | 237 · 253 · 372 | none | :6825, :5120 · :3768 · :1334 | `view_type_test.vs`, `view_method_test.vs`, `view_carried_test.vs`, `view_door_test.vs` (<20 / <100 bounds) | **u3**: "ESC, ZH, L21 and the views are ownership" (PLAN.md:309) |
| 9 | THE IN-FRAME VIEW (`dvw`) | program_runtime.vs 18845-19523 | 679 | none | `clobox` :19536 | `view_door_test.vs` | **u3**, through a kernel port landing (§3 step 3e) |
| 10 | L21 LAST-USE FREES | analyzer.vs 23185-23850 | 666 | none | :586, :609, :788, :1298, :1348, :1917 | `lu_noret_test.vs` (calls `an/lu-let-form`, `an/lu-noret?`, `an/lu-note-def!`), `supersede_carry_scope_test.vs`, `test/xfail/vs-temporaries/lu_frees_test.vs` (red) | **u3**: last use from the ownership summary |
| 11 | `purity-infer` | macros.vs 5120-5453 and 8679-8855 (`purity-infer2` 8780, `purity-infer` 8837, `inferPurity` 8849) | 334 + 177 | none | none: no caller in `src/vs` (grep; `U3-effects-ownership.md:233` agrees) | `test/vs/u3_effect_rows_test.vs:123-137` (in `test/xfail/type-system/u3/` until 2026-12-16) calls `inferPurity` | **u3**: the effect row; deletion only. `purity-join` (5382) STAYS, because `f1-join` (analyzer.vs:7011) reads it. Removal written 2026-12-18, NOT BUILT, NOT TESTED (§3.2); `purity-sym` stays too |
| 12 | F1's head-name purity | analyzer.vs 7022-7393 (`f1-core-head?` … `f1-arg-purity`) | 372 | `VS_F1` | `f1-step-pure?` :7703, called by F6 DIRECT :9850, C9 :11305 / :11676, rm-site :13856 | `canonical_form_test.vs`, `fold_fusion_test.vs`, `fuse_profiles_test.vs`, `reduce_map_fused_test.vs` | **u3 + u5**: `f1-step-pure?` keeps its name and answers U3's `eo-purity` of `row-of`; U5's `pl-legal` (`U5-fused-pipelines.md` §2.3) |
| 13 | THE LINE SOURCE | analyzer.vs 5785-5827 | 43 | none | :6823 | `d2_line_source_test.vs` (<400 a line, :86) | **u5**: the `:lines` cursor (U5 §2.4) |
| 14 | THE COUNTED RANGE | analyzer.vs 5828-5896 | 69 | none | :6826 | `unshared_atom_test.vs` (its header, :1-2) | **u5**: the `:range` cursor; U5 §6 names "THE COUNTED RANGE's doseq arm" |
| 15 | SEQ CURSOR and its FOLD | analyzer.vs 13425-13642 | 218 | `VS_ZH` | `zh-walk` (`sc-fold-site` 13554, `sc-loop-site` 13597) | `seq_fold_test.vs` (sum :9) | **u5**: the `:seq` / `:list` cursors |
| 16 | TEXT CURSOR | analyzer.vs 13643-13833 | 191 | `VS_ZH` | `zh-walk` (`tc-loop-site` 13810) | `text_cursor_test.vs` | **u5**: the `:str` cursor |
| 17 | rm-site (P6) | analyzer.vs 13834-13873 | 40 | `VS_ZH` | `zh-walk` (`rm-site` 13852) | `reduce_map_fused_test.vs` (sum-inc :7) | **u5**: `:law/reduce-map` |
| 18 | zh-sp, THE LAZY SPINE | analyzer.vs 12907-13424 | 518 | `VS_ZH` | `zh-walk` (`zh-sp-site` 13338) | `zh_bare_source_test.vs` (count-pipe :26) | **u5** (PLAN.md:253) |
| 19 | ZH's reduce site (in-place step) | analyzer.vs 12318-12736 | 419 | `VS_ZH` :12354 | `zh-walk` (`zh-site` 12884) | `linear_accumulator_test.vs`, `zh_with_redefs_test.vs` | **u5** sink rules over U3's `own-of`: PLAN.md:253 "the linear-accumulator half of ZH" (§7 Q2) |
| 20 | F6 LIN | analyzer.vs 11704-11951 | 248 | `VS_F6` (macros.vs:4029) | `f6-lin-site` 11837 | `linear_accumulator_test.vs` (its header, :1) | **u5**: an owned sink |
| 21 | the `->>` hook (analyzer side) | analyzer.vs 6887-6950 | 64 | none | :16351 | `canonical_form_test.vs` | **u5** (PLAN.md:253). The macros' `auto-walk-form` (macros.vs 3017-3192) STAYS, because the user macros `auto>>` and `expand-auto-ns` (:3206) call it |
| 22 | PAR | analyzer.vs 8594-8822 | 229 | `VS_PAR` :8605 | `par-or-emit` | `par_*_test.vs`, `fold_par_test.vs` | **STAYS**: the plan has no typed rule for a parallel split |
| 23 | F6 C9 | analyzer.vs 11212-11703 | 492 | `VS_F6` | :16343 | `c9_*_test.vs` | **STAYS**: cross-chunk merge. Its gate re-points with row 12 |
| 24 | F6 DIRECT, F6 S1, F6 FWD, ROUTE U | analyzer.vs 9654-10337, 9432-9653, 11952-12317, ~8235 | 684, 222, 366, — | `VS_F6`, `VS_F6_FWD` :11977, `VS_F6_ROUTE_U` :8295 | — | `def_elision_world_test.vs` (FWD), `fold_site_test.vs` (DIRECT; NOT VERIFIED as its main pin) | **STAYS**: no typed rule for these. The F6 roster (macros.vs `-f6-pure-fn?` 4059, `f6-stage-purity` 4299) stays because macros.vs cannot call the analyzer (U3 §2.4 :235) |
| 25 | DEFER | analyzer.vs 10338-11211 | 874 | none | `rd-hook?` :16370 | — | **STAYS**: a deferred def is a load-order rule, not a value fact |
| 26 | F5 AGG, BYTE ROW, O6.2 splice / census, MEANING SHIFTS | analyzer.vs 8902-9170, 9171-9431, 4795-4948; macros.vs 5454-6572, 6573-, 7633-, 8656 | 269, 261, 154; — | `VS_F5` :8909, `VS_F5_SPLICE` | :16342 | `agg_splice_barrier_test.vs`, `agg_stage_splice_test.vs`, `byte_row_test.vs`, `pscr_agg_test.vs` | **STAYS**: the byte row and the aggregate splice have no typed rule |
| 27 | T8 hoist and the `zh-walk` driver | analyzer.vs 13874-14021, 14022-14066 | 148, 45 | `VS_ZH` | `h8-loop-site` 13987 | `t8_hoist_test.vs` | **STAYS**: a hoisted core read is a lookup, not a shape of value. The driver stays to reach it, and `VS_ZH` becomes T8's switch |
| 28 | GET / STR / TRANSIENT WRITE / RESET doors | analyzer.vs 4949-4998, 4999-5047, 5048-5088, 5089-5116 | 50, 49, 41, 28 | none | `vs-analyze-list-tail2` | `get_door_test.vs`, `get_site_door_test.vs` | **STAYS**: the doors are the `Any` path every typed rule falls back to |
| 29 | kernel `il_root`, `uq_root`, `bw_root`, `sv_walk`; `sr_root` | program_runtime.vs 16500, 16857, 18843, 15333; 17345 | — | none | `clobox` | `sra_tuple_test.vs` (sr) | **STAYS**: the inliner and the walks are THE TALLY's (CLAUDE.md, "Memory is reclaimed by THE TALLY"). `sr_root` is NOT VERIFIED: the comment at :16864 says "no entry yet", but `clobox` calls it |

The status of rows 1-21 as of 2026-12-18, each with its replacing definition or the source shape nothing else
covers, is the table of §3.3.

These rows are absent from the plan's §1 table (PLAN.md:26-37): 1, 2 (the switches), 7, 13-17, 22-29. The plan's
"F6 LIN, C9, DIRECT, DEFER" row (PLAN.md:30) mixes one subsumed pass (LIN) with three that stay.

### 1.3 Dependencies between the passes (they fix the order)

- ESC calls ZH's loop site and helpers: `zh-loop-site`, `zh-half`, `zh-hoist-lets`, `agg-defs`, `f6-direct-def-ent`
  and `f6-row-defn-parts` (analyzer.vs:6398-6399, `esc-zh-loop` :6630). **ESC retires before OWNED LOOP.**
- THE VIEW CARRIED and ITS METHODS read THE VIEW IN FLIGHT's tables (`rvm-note!` and the others, :3455; the view-types
  noting, :4425). **CARRIED and METHODS retire before IN FLIGHT.**
- `dvw` serves the `rt-kvmap-own` lowering of L21 C3 (`dvw_kvl`). **`dvw` retires with or after L21, in a kernel
  landing.**
- F1's site vector `[mode F INIT kinds fns X …]` is read by PAR (`par-site?`), C9 (`f6-c9-walk-f1`), AGG (macros.vs
  5458-5461) and F6 DIRECT arm A (`rd-f1-site`). U5 keeps F1's walk and emitter (U5 §1.1: "U5 keeps its walk and
  emitter and replaces its *gates*"). **Only F1's gates retire (row 12), never its walk.**
- `f1-note-def!` (:7514) and `agg-defs` feed AGG, ZH and PAR's verdicts. **They stay** (U3 calls `eo-note-def!` beside
  it, U3 §2.4).
- Retiring a switch means removing it in the same commit from:
  - museum.vs:231 (`lane-switch`) and `museum_run.vs:73`;
  - the tests at `museum_test.vs:172-174`;
  - the `lanes` column of `test/perf/museum/manifest.tsv`;
  - build.vs's two lists and `scripts/mesh-fast:6`.

  This holds for `VS_SBV`, `VS_KSR` and `VS_TUPLE`. `VS_ZH` stays (row 27).

## 2. Interfaces

### 2.1 `VS_SHAPE_OFF` — the per-pass A/B switch (owner: unit 8; lives only until the last retirement)

- **What it is.** A comma list of pass keys, read once a process in `f1-on?`'s pattern (analyzer.vs:6992-7000, an atom
  holding the parsed set). An unset value means every pass runs.
- **Where it is checked.** At each pass's entry, before any other test: the entry returns its input form unchanged (or
  nil where the hook expects nil) when its key is in the set.
- **Keys and hooks:**
  - `tuple` :537
  - `esc` :6669
  - `ua` :6824
  - `zh-loop` (`zh-loop-site`)
  - `ksr` :16327
  - `sbv` :1296 / :1351 / :2766 / :6817
  - `rv` :6825 / :5120
  - `rvm` :3768
  - `cvw` :1334
  - `lu` :586 / :609 / :788 / :1298 / :1348
  - `ls` :6823
  - `rng` :6826
  - `sc`, `tc`, `rm`, `zh-sp`, `zh-reduce`, `f6-lin`: their `zh-walk` / `f6` site functions
  - `arrow` :16351
  - `dvw`: the kernel; see Q1.

  The test skeletons spell the keys exactly this way (`test/xfail/type-system/u8/*`).
- **The guest has to see it.** It is added to `guest-env-args` and to `guest-switches` (build.vs:251-265), so that the
  compile cache keys on it. `VS_ZH`, `VS_SBV`, `VS_KSR`, `VS_PAR`, `VS_F3i` and `VS_F3j` go into the same lists.
  `scripts/mesh-fast:6` already has the first four.
- **A front change needs packs.** build.vs is a front source, so the change needs a front seed and packs before main
  moves (CLAUDE.md "Main moves only with its packs"). NOT VERIFIED that build.vs is a `src/vs/main/front.sources` row.

### 2.2 What each retirement commit changes

- The pass's defns are deleted, and so is its hook line. A hook that dispatched to the pass now goes straight to
  what it called next.
- Its `VS_SHAPE_OFF` key is removed. So is its own switch where one existed, with the edits listed in §1.3.
- Its pins are not edited, except where a pin calls a deleted internal function:
  - `lu_noret_test.vs` calls `an/lu-let-form`, `an/lu-noret?` and `an/lu-note-def!`.
  - `u3_effect_rows_test.vs` calls `vs.macros/inferPurity`.

  Each such pin is restated against the typed rule's public query (U3's `own-of` / `eo-purity-of-form`), in the same
  commit, and the commit message says so (test/xfail/type-system/README.md: a skeleton shown wrong is rewritten in a
  commit that says why).
- The row in §1.2 of this spec changes to "retired at <commit>" in the same commit (CLAUDE.md, rule 13, "Ledgers move
  with the work").

### 2.3 Commit message shape

```
analyzer.vs: retire <PASS> — unit <N>'s <rule> covers it

What it proved: <the pass's claim, one line, from its section header>.
Covered by: <unit N's rule and function, e.g. U3 own-of :consumed at the loop's recur>.
A/B (receipt docs/receipts/<date>-u8-ab/<key>.txt): pins <files> green with VS_SHAPE_OFF=<key>;
  allocations <pin: before → after>, each within the pin's bound; board <geomean before → after>, under 4 %.
Kept as pins: <files>. Restated: <file:deftest, why> (or "none").
Removed: <defns>, hook <file:line>, switch <VS_…> (museum lane, build.vs lists, mesh-fast) (or "none").
```

## 3. Steps, in dependency order

Marks: **(P)** needs a probe pair (`vs build --link <work>`, [price:probe-pair]). **(L)** needs a landing (a by-form
build over the merged tree, then tier 2). **(F)** is a front change with its packs. Unmarked steps are reads and test
runs only.

0. **Measure switch reach.** For `VS_ZH=0`, `VS_SBV=0` and `VS_KSR=0`, compile one pin both ways with an empty cache
   and compare the modules byte for byte (the method of build.vs:253-256). No build.
   - Reds: `ab_switches_test.vs` (TS-U8.10) stays red. This step gives the receipt for §1.1's NOT VERIFIED.
1. **(F)(P) Add `VS_SHAPE_OFF`.** Add the §2.1 switch to analyzer.vs and the kernel, and the list entries to build.vs.
   - One probe pair carries everything in the switch. Freeze the change list first (CLAUDE.md, rule 22).
   - Turns green: `ab_switches_test.vs`, and the first assertion of each per-pass deftest under its key.
2. **The A/B, per pass, on step 1's pair.** No build.
   - Run each pass's pins with its key off.
   - Run the board both ways.
   - Run the museum lanes that use the pass.
   - Write one receipt per pass under `docs/receipts/2026-12-NN-u8-ab/`.
   - A pass is retirable only when all of these hold:
     - its pins pass;
     - every allocation is within the pin's bound;
     - the board is within 4 %;
     - the unit that subsumes it has landed.
3. **Deletion commits, one per pass, in this order.** Each commit is the edit of §2.2. None needs a pair on its own,
   because they land together in step 4.
   - a. **u2:** row 1 (tuple), then row 2 (switches, body scan, the T1 premise). Turns green: `retire_by_u2_test.vs`
     (TS-U8.1).
   - b. **u3 cells:** row 3 (ESC), then row 4 (UA). Turns green: `retire_by_u3_test.vs` TS-U8.2.
   - c. **u3 owned state:** row 5 (OWNED LOOP; after 3b), then row 6 (KSR). Turns green: TS-U8.3.
   - d. **u3 never built:** row 7 (SBV), then row 8 (CARRIED, then METHODS, then IN FLIGHT). Turns green: TS-U8.4
     (except `dvw`).
   - e. **(L) kernel:** row 10 (L21), then row 9 (`dvw`, a `program_runtime.vs` port edit). Turns green: TS-U8.5 and
     the `dvw` case of TS-U8.4.
   - f. **u3 effects:** row 12 (re-point `f1-step-pure?`), then row 11 (delete `purity-infer`). Turns green: TS-U8.6.
   - g. **u5:** rows 13-21, sources first (13-16), then fusions (17-21). Turns green: `retire_by_u5_test.vs`
     TS-U8.7 and TS-U8.8.
4. **(L) One landing for all of step 3.**
   - The by-form build over the merged tree.
   - Tier 2: `scripts/gate-battery`, `scripts/host-smoke`.
   - The whole suite, judged by its `RESULT:` / `VS-TEST:` lines.
   - The board re-run.
   - Turns green: `stays_test.vs` (TS-U8.9) and every u8 file.
5. **Move the green files** from `test/xfail/type-system/u8/` to `test/vs/`, in the commit that turns each green
   (test/xfail/type-system/README.md). Remove `VS_SHAPE_OFF` once its last key is gone, in a commit that says why.

### 3.1 Status, 2026-12-17 (C, on John's order to implement every lane; NOT BUILT, NOT TESTED)

- **Step 1 written.** `VS_SHAPE_OFF` is in analyzer.vs (`shape-off-keys`, `shape-off-parse`, `shape-off?`, before THE
  SMALL VECTOR). Each key is asked at its pass's entry, before any other test, and the pass answers what it answers for
  a form it does not take:
  - wrapped at the defn's entry: `esc-sra-let` (esc), `zh-loop-site` (zh-loop), `ksr-walk-top` (ksr, the form),
    `rv-form` (rv), `rvm-hit` (rvm, -1), `cvw-loop-form` (cvw), `lu-let-form`, `lu-loop-form`, `lu-literal-form` and
    `lu-stmt-form` (lu; the statement unchanged), `line-src-form` (ls), `rng-doseq-form` (rng), `sc-loop-site` (sc,
    which reaches `sc-fold-site`), `tc-loop-site` (tc), `rm-site` (rm), `zh-sp-site` (zh-sp), `zh-site` (zh-reduce),
    `f6-lin-site` (f6-lin);
  - inline: `tuple-force?` and `tuple-lit?` (tuple); `ua-let-form`'s second half (ua; ESC keeps its own key);
    `vs-analyze-list-tail`'s pinned view (rv); `auto-walk-analyze`'s `->>` walk (arrow); SBV's four entries through
    `sbv-shape-on?` (sbv), so THE VIEW CARRIED, which reads `sbv-on?`, keeps its own key.
  - build.vs `guest-env-args` and `guest-switches` carry `VS_SHAPE_OFF`, `VS_ZH`, `VS_SBV`, `VS_KSR`, `VS_PAR`, `VS_F3i`
    (and `VS_F3j` in the env list). build.vs is a front source: the landing re-seeds the front and its packs.
  - `dvw` takes no key: §7 Q1's recommendation, which this step follows, measures it by deleting it in step 3e's
    landing against step 1's pair.
- **Steps 2 to 5 are not done.** Each deletion is conditional on its A/B: a pass whose pins fail with its key off, or
  whose board row moves past 4 %, stays (§0, §3 step 2). Which of rows 1 to 21 are deleted is decided by those
  measurements, so no deletion commit is written before they run.

### 3.2 Status, 2026-12-18 (steps 2 to 5 taken pass by pass, by source; NOT BUILT, NOT TESTED)

No build and no test ran for this entry, so no A/B of step 2 exists. A pass was removed only where the removal cannot
change a default compile (row 1: its lowering ran only under a switch that is off unless set; row 11: no caller). Every
other row was read against what units 2, 3 and 5 put in the tree, and stays where the replacing rule is not there.

**Written 2026-12-18, NOT BUILT, NOT TESTED:**

- **Row 1, THE SMALL VECTOR.** `src/vs/analyzer.vs`: removed `tuple-force-skip`, `tuple-force?`, `tuple-num-head?`,
  `tuple-elt-kind`, `tuple-lit?`, `tuple-lit-form` and their two arms in `vs-analyze-vector` (6 top forms; no `declare`
  named them). `VS_TUPLE` removed from `vs.main/env-names` (`src/vs/main.vs`), from `guest-env-args` and
  `guest-switches` (`src/vs/main/build.vs`), from `scripts/mesh-fast` `GUEST_SWITCHES` and from the help text of
  `scripts/vs-wasm-leg`. No museum lane named it. The replacing fact: the type table's `[:tuple T…]` (`ty-gen`'s
  "vector" arm, `ty-id` 0x106). What is NOT in the tree: an emitter rule that builds a tuple block from that type, so
  after this edit no compile lowers a numeric vector literal to `prog-h-tuple-lit<n>` (before it, only `VS_TUPLE=lit`
  did). The doors stay in core.vs: `test/vs/small_vector_tuple_test.vs` calls them by name. Left for the landing: the
  comment at `src/vs/core.vs` "VS_TUPLE=force's runtime door", and the names in the built `valuescript.names` /
  `valuescript.manifest.json`.
- **Row 11, `purity-infer`.** `src/vs/macros.vs`: removed `purity-infer`, `purity-infer2`, `inferPurity`, `purity-fn`,
  `purity-defn`, `purity-let`, `purity-join-children`, `purity-sym-meta` and `-empty-locals` (11 top forms with the two
  `(declare inferPurity)`; `purity-infer` dropped from the `declare` near the top). Kept, because `vs.analyzer` reads
  them: `purity-sym` (`f1-core-verdict`), `purity-join` (`f1-join`), the two rosters (`-pure-builtin?`,
  `-impure-builtin?`). `toolchain/serving-names.txt`: the row `vs.macros/inferPurity` removed (a listed name with no
  records member stops the serving table). No caller in src/, toolchain/ or test/ (grep, 2026-12-18);
  `test/vs/u3_effect_rows_test.vs` pins `an/f1-purity`, not `inferPurity`. Left for the landing:
  `.unresolved-callees` line 95's comment names two removed callers of `vs.reader-host/symMeta` (the callee keeps other
  callers); `toolchain/fixtures/linktools/*` hold copies of the old names.
- **Step 1, the switch did not reach the compile.** `src/vs/main/front.vs` builds the front's context from
  `vs.main/env-names` alone and `guest-env-args` reads the context, so `VS_SHAPE_OFF`, `VS_ZH`, `VS_SBV`, `VS_KSR`,
  `VS_PAR` and `VS_F3i`, added to build.vs's two lists on 2026-12-17, were unset in every compile (the defect main.vs
  records for `VS_T1`). `src/vs/main.vs` `env-names` now lists the six. New deftest
  `ts-u8-10-a-forwarded-switch-is-in-the-fronts-context` in `test/xfail/type-system/u8/ab_switches_test.vs`.
  `scripts/mesh-fast` `GUEST_SWITCHES` (the wasmtime leg) does not list `VS_SHAPE_OFF`: not written, the list is bash
  and none is added.
- **Row 2, one comment.** `src/vs/jit_wasm.vs`, the note above `w5-t1-host-idxs`: "exactly one binding a slab offset"
  now reads "one to w5-t1-k-max bindings", which is what unit 2's K-CARRY (`w5-t1-host-idxs`, `w5-t1-k-max` = 2)
  already does. The premise is now "one or two carries", not none.

**Not written, each with the definition that is missing:**

- **Row 2, the per-rule switches and `w5-body-rung-frame?`.** `w5-rung-mt-static` is already out (unit 2 item 1). The
  rest waits on unit 2 §3 step 8's bar, "the rung reads the table": `w5-rung-mt` has no arm that reads a local's type
  from the table, `vs.analyzer/ty-long-slot-mask` answers for params only, `w5-body-rung-frame?` is still called by the
  frame setup, and the 0xF2 / 0xF3 class tests are still spread through jit_wasm.vs and backend.vs. The switches are
  also the levers of `test/perf/levers`.
- **Rows 3 and 4, ESC and THE UNSHARED ATOM.** No definition other than `esc-sra-let` / `ua-let-form1` lowers a
  frame-local cell to frame locals. Unit 3 as built keeps the passes as clients (U3 §0): `eo-walk-top` (THE CONSTRUCTOR
  SEEN, THE OWNED CELL) rewrites a let and hands it to ESC.
- **Rows 5 to 10, OWNED LOOP, KSR, SBV, the views, the `dvw` kernel, L21.** Unit 3's queries (`own-of`, `param-use`,
  `eo-binding-classes`, `eo-qverdict`) answer a class; no unit 3 definition does the rewrite itself (the in-place loop
  accumulator, keyed state as scalars, a binding or view that is never built, the last-use drop). `lu_noret_test.vs`
  pins `lu-let-form`, `lu-noret?` and `lu-note-def!` by name. `dvw` is a kernel port and follows L21 (§1.3).
- **Row 12, `f1-step-pure?` re-pointed.** Three blockers. (a) `row-of` builds a set, which the builder cannot run
  (unit 5's note on `pl-row-bits`: `host.construct-0`); the bit form is `(pl-silent? (pl-call-row g arity locals ns))`,
  and `f1-step-pure?` carries no arity while its callers pass fns of one and of two arguments (C9's reducer). (b) Unit
  3 §2.1 records answers that differ on purpose (a higher-order callee's fn argument reads "pure" where the gate says
  "unknown"): on the default path that is the widening `f1-call-purity`'s own note measured at 34 ms → 1,541 ms on the
  vanilla fold, and it would pass by PAR's `par-wide` judging. (c) `f1-purity` cannot go: `f1-note-def!`, F6 DIRECT's
  rhs test and `f1-tl-purity` call it and `test/vs/u3_effect_rows_test.vs` pins it. With `VS_PIPE` on, F1's own sites
  already ask `pl-legal`.
- **Rows 13 to 16, LINE SOURCE, COUNTED RANGE, SEQ CURSOR / FOLD, TEXT CURSOR.** `pl-cursor` answers "range", "gen"
  and "dispatch" only: no line, seq, list or string cursor, no `doseq` arm, and unit 5 reads no hand-written loop.
- **Row 17, rm-site.** `pl-laws` holds no reduce-over-map law, and rm-site takes steps that `pl-legal` refuses (a step
  that is a local).
- **Row 18, zh-sp.** Unit 5's planner has no site for reduce / count / last over partition, interleave, concat,
  distinct or a lazy-seq producer.
- **Rows 19 and 20, `zh-site` and F6 LIN.** Unit 5's owned sink exists for `(into [] / #{} / {} XF X)` only
  (`pl-empty-target?`, `f1-into-form`); nothing over `own-of` turns a reduce or reduce-kv with an empty-literal init
  into a transient.
- **Row 21, the `->>` hook.** Unit 5 typed the grouping's gate (`pl-chain-silent?` through `xf-chain-gate!`);
  `(vs.macros/auto-walk-form f1 true)` is still the only thing that groups a non-fold `->>`.
- **Step 2** (the A/B runs and their receipts), **step 4** (the landing) and **step 5** (moving a file out of
  `test/xfail/`): not run here; no file moved.

**Found wrong in this spec while writing the above:**

- §2.1 and step 1 name build.vs's two lists and not `vs.main/env-names`; `ab_switches_test.vs` did not check it.
- §1.2 row 11 and §7 Q5 say `u3_effect_rows_test.vs:123-137` calls `inferPurity`. It does not (it pins `an/f1-purity`).
  Row 11's first range (the rosters) holds `purity-sym`, which stays, and the row omits `toolchain/serving-names.txt`.
- §0 reads units 2, 3 and 5 as restating the passes as typed rules. As built, unit 3 keeps them as clients and unit 5
  grows F1 and retires nothing, so most of the map has no replacing rule to switch to.
- Row 12's "`eo-purity` of `row-of`" cannot run in the builder (the set) and carries no arity.
- `retire_by_u5_test.vs` asks for `f1-walk-top` gone or a key "f1"; §1.3 says F1's walk never retires, and no "f1" key
  exists.
- Every line number in §1 is stale: analyzer.vs is 34,709 lines at this tree against the 23,850 the map was read at.

### 3.3 Status, 2026-12-18, second wave (all 21 rows read again against units 2, 3 and 5; NOT BUILT, NOT TESTED)

No build and no test ran for this entry. It was written by reading the tree that holds every first-wave patch (base
97c8a4f76d7; analyzer.vs 35,090 lines, jit_wasm.vs 20,959, macros.vs 10,078 — every line number below is of that
tree). It holds three things: a read of the first wave's two removals and its switch fix for a compile stopper, a
second read of the 19 rows of §3.2's "Not written" list, one by one, and the table written from both. No pass is
retired by this entry: for each of the 19 rows the replacing rule is absent, or present and shown below not to cover a
named source shape. No `.vs` file is changed by this entry.

**Review of the first wave (rows 1 and 11, the switch fix), by grep and by reading:**

- Row 1's six removed names (`tuple-force-skip`, `tuple-force?`, `tuple-num-head?`, `tuple-elt-kind`, `tuple-lit?`,
  `tuple-lit-form`) and `VS_TUPLE`: no caller and no list entry in `src/`, `toolchain/`, `test/`, `release/`,
  `scripts/`, `.core-roster-unserved`, `.unresolved-callees`, `.dropdel-declared`, `.block-read-callers`,
  `toolchain/core-set.tsv`, `toolchain/serving-names.txt`. What still spells them: comments (`src/vs/core.vs` above the
  `prog-h-tuple-lit<n>` doors, analyzer.vs :508), the built `valuescript.names` / `valuescript.manifest.json` /
  `src/vs/main/front.names` (a landing's outputs), and the parked tests that assert the names are gone.
  `vs-analyze-vector` (analyzer.vs :512) reads as the base's with the two arms out; the file balances (2,649 top
  forms). `test/vs/small_vector_tuple_test.vs` calls the core doors by name, which stay; it never set `VS_TUPLE`, so it
  exercises nothing that was removed.
- Row 11's nine removed names: no caller in `src/`, `toolchain/*.vs` or `test/` (`purity-fn-form?` in analyzer.vs is
  another name). `toolchain/fixtures/linktools/*` are frozen copies of an older macros.vs and read no live name.
  macros.vs balances (670 top forms); `purity-sym`, `purity-join` and the two rosters are intact.
  **One stale list comment, changed 2026-12-18 in this entry:** `.unresolved-callees` line 95
  (`vs.reader-host/symMeta`) named `purity-sym-meta` and `purity-infer` as its callers; the comment now names the one
  site left, `vs.macros/readFusionFlags` (macros.vs :5622). The NAME stays on its line: the file is read against the
  committed builder, which still binds the site, so the line goes with the landing that carries row 11 if that landing's
  builder no longer binds it. Seen with it: `readFusionFlags` has no caller in `src/` since row 11
  (`test/hosts/session/rest_flavor.vs` calls it by name as its linked-defn case); it is not a row of this map and is
  left as it is.
- The switch fix: `vs.main/env-names` (`src/vs/main.vs`) holds the six names and both build.vs lists hold the five the
  parked test reads; the test's text slice (`(def env-names` to the first `])`) ends after `"VS_F3i"`, so the slice
  holds every name it asks for. `compile-session` builds its argv without `guest-env-args`; the embedder it starts
  inherits the launcher's environment (`src/engine/aot/vs-embed-native.c` `img_environ_get`), so the switch reaches
  THE SESSION by inheritance, not by the list. Not measured: that reading is step 0's receipt to take.
- Still open from the first wave, unchanged here: `scripts/mesh-fast` `GUEST_SWITCHES` (bash, the wasmtime leg) lists
  neither `VS_SHAPE_OFF` nor `VS_F3i`, so step 2's A/B has to run on the native front.

**Found wrong in §3.2 while reading:**

- Row 17's reason ("`pl-laws` holds no reduce-over-map law, and rm-site takes steps that `pl-legal` refuses (a step
  that is a local)") does not match the tree, at the base either. `pl-laws` (analyzer.vs :13831) writes one
  `:law/reduce-<kind>` per stage (`(pl-law1 (str "reduce-" kind) "stage" i)`, :13862), so `:law/reduce-map` exists.
  `rm-site` (:19574) asks `rm-legal?` (:19569), which is `pl-legal` over the one stage, so with the planner on a local
  M is refused by rm-site too (`reduce_map_fused_test.vs` says so in its own header). The row's real gap is the
  run-time var guard: see row 17 below.
- Row 2: `w5-rung-mt-static` and T1's "exactly one accumulator" premise are already out of the tree by unit 2's own
  items (item 1; THE K-CARRY, `w5-t1-host-idxs` jit_wasm.vs :13926, `w5-t1-k-max` :3727 = 2). What is left of row 2 is
  the per-rule switches and `w5-body-rung-frame?`.
- Seen, another unit's, not changed: in `auto-walk-analyze` (analyzer.vs :22708) the "zh" trace compares ZH's output
  with `f5`, while `eo-walk-top`'s output sits between them, so a unit-3 rewrite of the form fires the "zh" trace.

**The 21 rows.** "rule" is the replacing rule §1.2 names; "in the tree" is the definition that would carry it, by name
and file, or what is there instead; "uncovered" is a source shape the pass takes today that nothing else in the tree
lowers the same way. Each pass keeps its `VS_SHAPE_OFF` key (§3.1), so step 2's A/B can still be taken for it.

| # | pass (definition, key) | rule | in the tree, 2026-12-18 | status | uncovered shape |
|---|---|---|---|---|---|
| 1 | THE SMALL VECTOR | u2: the table's `[:tuple T…]` | the type exists (`ty-gen`'s "vector" arm); no emitter rule builds a tuple block from it | **RETIRED, first wave** (written 2026-12-18, NOT BUILT, NOT TESTED). Removal changes no default compile: the lowering ran only under `VS_TUPLE` | — (opt-in lowering only; `prog-h-tuple-lit<n>` stay in core.vs) |
| 2 | the rung's per-rule switches (`w5-f3-read-mask` jit_wasm.vs :2210, `w5-f3-on-bit` :2207, `VS_F3a`…`VS_F3r`, `VS_T1`); `w5-body-rung-frame?` (:4185) | u2 §2.2 (a): the rung reads the table | THE SLOT FACTS, params only: `w5-ty-long-mask` (jit_wasm.vs :4707) → `vs.analyzer/ty-long-slot-mask` (analyzer.vs :32062). `-wuni-param-env-build` (:16856) uses the mask only when `w5-body-rung-frame?` already answered true (:16872; sole caller :16890). U2's ledger: the table read is "not written for a let or loop slot" | **STILL BLOCKED** | `(defn p1 [] (loop [i 0 acc 0] (if (< i 200000) (recur (inc i) (+ acc i)) acc)))`: no long param, the numeric locals are loop slots, so the frame is a rung frame only through the body scan. The switches gate rung rules that are still shape code, and are the levers of `test/perf/levers` |
| 3 | ESC (`esc-sra-let` analyzer.vs :6827, key `esc`) | u3 §2.3: binding classes | the query `eo-binding-classes` (:11581) answers a class; `eo-walk-top` (:22577) rewrites a let and hands it to ESC as its client. No unit-3 definition replaces a cell map by its values or inlines THE SEEN CALLEE | **STILL BLOCKED** | `(let [F {:n (volatile! 0)}] (dotimes [i k] (vswap! (:n F) + i)) @(:n F))`; the same with `(bump! F i)`, `bump!` a unit defn |
| 4 | THE UNSHARED ATOM (`ua-let-form1` :6986, key `ua`) | u3: a cell whose effect row stays in its frame | `row-of` (:11652) and the purity queries mask a frame-local cell's effects; nothing lowers the cell to a frame local | **STILL BLOCKED** | `(let [a (atom 0)] (dotimes [i n] (swap! a + i)) @a)` |
| 5 | ZH's OWNED LOOP (`zh-loop-site` :18491, key `zh-loop`) | u3: an owned value consumed once | `own-of` (:11658, "reads no liveness"), `eo-reuse-at?` (:10523): answers only. ZH is the client that writes the transient loop | **STILL BLOCKED** | `(loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc i)) acc))` |
| 6 | KSR (`ksr-walk-top` :21966, keys `ksr`, `VS_KSR`) | u3: owned state, scalars from the table | none: no unit-3 definition turns keyed state into slot locals | **STILL BLOCKED** | `(reduce step {:n 0 :sum 0} xs)`, `step` a same-namespace defn that `assoc`s / `update`s known keys |
| 7 | SBV (`sbv-let-form` :971, `sbv-loop-form` :1049, `sbv-fn-form` :1124; keys `sbv`, `VS_SBV`) | u3: a binding only its frame reads is never built | none | **STILL BLOCKED** | `(loop [[a b] [0 1] i 0] (if (< i n) (recur [b (+ a b)] (inc i)) a))` |
| 8 | THE VIEW IN FLIGHT (`rv-form` :4021, `rv`) · ITS METHODS (`rvm-hit` :4215, `rvm`) · CARRIED (`cvw-loop-form` :4577, `cvw`) | u3: the views are ownership | none | **STILL BLOCKED** | `(let [r (R. i 2)] (+ (:a r) (:b r)))`; `(m t a)` on a view type built in the frame; `(loop [v [0 0] i 0] (if (< i n) (recur [(+ (nth v 0) i) (nth v 1)] (inc i)) v))` |
| 9 | THE IN-FRAME VIEW (`dvw`, program_runtime.vs; no key) | u3, through a kernel port landing, after row 10 (§1.3) | row 10 is not retired, and `dvw` serves L21's `rt-kvmap-own` lowering | **STILL BLOCKED** | every shape of row 10 that reaches `dvw`; the measurement is step 3e's landing against step 1's pair (§7 Q1) |
| 10 | L21 LAST-USE FREES (`lu-let-form` :30229, `lu-loop-form` :30303, `lu-stmt-form` :30334, `lu-literal-form` :30343, `lu-note-def!` :29965; key `lu`) | u3: last use from the ownership summary | L21 is unit 3's client: it asks `eo-borrowed-at?` (:10502) and `eo-fresh-result?` (:10513). U3's ledger: `own-of`'s last use as `:owned` is not written. `test/vs/lu_noret_test.vs` pins `lu-let-form`, `lu-noret?`, `lu-note-def!` by name | **STILL BLOCKED** | `(let [v (vec (range n)) s (reduce + 0 v)] (g s))`: the drop of `v` at its last use is written by `lu-let-form` and by nothing else |
| 11 | `purity-infer` (macros.vs) | u3: `row-of` | n/a: the walk had no caller | **RETIRED, first wave** (written 2026-12-18, NOT BUILT, NOT TESTED) | — (`.unresolved-callees` :95's comment corrected by this entry) |
| 12 | F1's head-name purity: re-point `f1-step-pure?` (:12008) | u3 + u5: `(pl-silent? (pl-call-row g arity locals ns))` (`pl-call-row` :12050), or `pl-legal` (:12065) | exists, and F1's own sites ask `pl-legal` when the planner is on (the default). `f1-step-pure?` is still read on the default path by `f1-tl-coll-purity` (:7586), `f1-into2` (:13109, :13122, the `VS_PIPE=0` arm and explain), `par-site?-judge` (:13530), `f6-apar-stage?` (:15365), `f6-c9-chain` (:16820), `f6-c9-site*` (:17191), `rm-site` (:19581) | **STILL BLOCKED** | the two answers differ on purpose (U3 §2.1; `u3_effect_rows_test.vs` `the-deliberate-differences`): a stage `(fn [x] (reduce + x (range 3)))` is "unknown" at the gate and silent by the row; `(fn [x] (let [v (volatile! 0)] (vswap! v + x) @v))` is "impure" at the gate and silent by the row. Re-pointing changes which C9 / F6 / PAR sites fuse on the default path, the widening `f1-call-purity`'s note (:7645) measured at 34 ms → 1,541 ms on the vanilla fold. `f1-step-pure?` carries no arity and its callers pass 1- and 2-argument fns. `f1-purity` (:7651) stays in any case (`f1-note-def!`, F6 DIRECT, `f1-tl-purity`, the test pin) |
| 13 | THE LINE SOURCE (`line-src-form` :6012, key `ls`) | u5 §2.4: the `:lines` cursor | `pl-cursor` (:11945) answers "range", "gen", "dispatch"; no line cursor, and `f1-has?` (:11754) names no `doseq` / `run!` | **STILL BLOCKED** | `(reduce f 0 (line-seq rdr))`; `(doseq [l (line-seq rdr)] (g l))` |
| 14 | THE COUNTED RANGE (`rng-doseq-form` :6060, key `rng`) | u5: the `:range` cursor | the "range" cursor serves F1's fold sites only; no `doseq` site | **STILL BLOCKED** | `(doseq [i (range n)] (aset a 0 (+ (aget a 0) i)))` |
| 15 | SEQ CURSOR and its FOLD (`sc-loop-site` :19302, `sc-fold-site` :19259, key `sc`) | u5: the `:seq` / `:list` cursors | none; unit 5 reads no hand-written loop | **STILL BLOCKED** | `(loop [s (seq x) a 0] (if s (recur (next s) (+ a (first s))) a))` |
| 16 | TEXT CURSOR (`tc-loop-site` :19517, key `tc`) | u5: the `:str` cursor | none | **STILL BLOCKED** | `(loop [i 0 k 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (inc k) k)) k))` |
| 17 | rm-site (`rm-site` :19574, key `rm`) | u5: `:law/reduce-map` | exists: `pl-laws` (:13831, :13862), and `f1-site0` (:12307) takes `(reduce F I (map M V))` under the `pl-legal` gate that `rm-legal?` asks. One difference shown by reading: rm-site's walk sits behind `zh-guard` (:17994) on the vars of `reduce` and `map`, its other arm calling both through their vars (:19594); `f1-emit` (:12942) and the planner section write no such guard | **STILL BLOCKED** | `(defn sum-thr [v] (reduce (fn [a x] (+ a x)) 0 (map (fn [x] (if (neg? x) (throw (ex-info "neg" {})) x)) v)))` (M not `f1-step-pure?`, legal by `pl-legal`'s rule 3), then, in a later root form, `(with-redefs [map (fn [f c] (orig (comp f f) c))] (sum-thr [1 2 3]))`: rm-site's guard reaches the redefined `map` (`reduce_map_fused_test.vs` `a-redefined-map-is-honoured` is the pure-M twin, which that file's header gives to C9, whose site is guarded: `f6-c9-site` :17167). Also `VS_PIPE=0`: rm-site takes every non-pure M there, F1 none. Whether F1's fold is as fast as the walk on these M is step 2's A/B, not read here |
| 18 | zh-sp, THE LAZY SPINE (`zh-sp-site` :19041, key `zh-sp`) | u5 (PLAN.md:253) | `zh-sp-f1-takes?` (:18990) hands F1 the "gen" cursor's sites only. The planner has no `partition` / `interleave` / `concat` / `distinct` stage, no `last` sink, no reduce without an init over a fresh producer defn | **STILL BLOCKED** | `(reduce + 0 (take 5 (partition 2 (iterate inc 0))))`; `(last (distinct (concat a b)))`; `(count (filter even? (map inc v)))`, `v` a symbol |
| 19 | ZH's reduce site (`zh-site` :18568, key `zh-reduce`) | u5 sink rules over u3's `own-of` | the owned sink is `into` only: `pl-empty-target?` (:12192), `f1-into-form` (:12201), `pl-sink-kind` (:12888), `pl-into-target` (:13783, F must be `conj!`) | **STILL BLOCKED** | `(reduce (fn [m i] (assoc m (mod i 97) i)) {} (range n))`; a named unit-defn step, `(reduce add-kv {} pairs)` (`zh_with_redefs_test.vs`) |
| 20 | F6 LIN (`f6-lin-site` :17352, key `f6-lin`) | u5: an owned sink | as row 19; LIN also takes a non-empty init (a lazy transient: `prog-h-lin-asis?`, `prog-h-lin-seal`) and `reduce-kv` | **STILL BLOCKED** | `(reduce-kv (fn [m k v] (assoc m (mod k 13) (+ (get m (mod k 13) 0) v))) m0 src)` |
| 21 | the `->>` hook (`(vs.macros/auto-walk-form f1 true)` in `auto-walk-analyze` :22750, key `arrow`) | u5 (PLAN.md:253) | unit 5 typed the grouping's gate: `pl-chain-silent?` (:12094) through `vs.macros/xf-chain-gate!` (:22749). The grouping is still the hook's | **STILL BLOCKED** | a `->>` chain with no fold at its end, `(->> xs (map f) (filter p) (take 5))`: `f1-has?` never fires on it, so only the hook groups it |

Counts: 2 retired by the first wave (rows 1, 11), 0 retired by this entry, 19 still blocked (rows 2-10, 12-21).

**What would unblock each group** (the definition that has to exist first, by the unit that owns it):

- Row 2: unit 2's table read for let and loop slots (`w5-rung-mt`'s local arm over `ty-slot-types`), so a frame is a
  rung frame from its slot types and `w5-body-rung-frame?` has no caller.
- Rows 3-10: a unit-3 rewrite (not a query) for each lowering — the cell to frame locals, the owned loop accumulator,
  keyed state as scalars, the binding or view never built, the last-use drop. Row 9 follows row 10 in a kernel landing.
- Row 12: an arity on `f1-step-pure?`'s callers, and step 2's A/B of C9 / F6 / PAR with the row's wider answer.
- Rows 13-16: the `:lines`, `:seq` / `:list` and `:str` cursors in `pl-cursor`, and a planner site for `doseq` and for
  the hand-written loops these passes read.
- Row 17: F1's fold guarded at run time on the core vars it stands for (or the rule that makes the guard unneeded),
  then step 2's A/B.
- Rows 18-20: the planner's missing stages and sinks (row 18's list; a reduce / reduce-kv sink over `own-of`).
- Row 21: the planner grouping a chain that has no fold terminal.

**Not run in this entry:** step 0 (the switch-reach receipt), step 2 (every A/B and its receipt), step 4 (the
landing) and step 5 (no file moved out of `test/xfail/type-system/u8/`).

## 4. Tests (`test/xfail/type-system/u8/`)

| file | gaps | what it pins |
|---|---|---|
| `retire_by_u2_test.vs` | TS-U8.1 | Rows 1-2 gone (switches, body scan, `w5-rung-mt-static`, T1 premise, `tuple-lit?`, `VS_TUPLE`). The rung pins' key loops keep their answers under 1,000 allocations. A pair is no larger than `prog-h-tuple-lit2`'s. A tuple is still a vector |
| `retire_by_u3_test.vs` | TS-U8.2 … TS-U8.6 | Each row 3-12 pass is gone or switched off. Its pins' key cases keep Clojure's answers within the pin's bound or the hand twin's allocations. Negatives: captured, future and unseen-callee cells stay cells, a seed is never written, a value that leaves a loop is built, a dropped literal's element survives, a carried supersede frees nothing |
| `retire_by_u5_test.vs` | TS-U8.7, TS-U8.8 | Rows 13-21 gone or off. Sources and fusions keep their answers at no more allocations than the twin. Negatives: a later `with-redefs` is reached, `reduced` stops, an infinite source with `take` ends, a lazy seq escapes, the init is never written and its metadata rides, the user `auto>>` macros stay |
| `stays_test.vs` | TS-U8.9 | Once every subsumed pass is retired, the STAYS rows are still in the tree with their switches, T8 still serves the fold (<1 allocation an element) and the GET door answers |
| `ab_switches_test.vs` | TS-U8.10 | `VS_SHAPE_OFF` is read by the analyzer and forwarded by both build.vs lists while a subsumed pass exists. Every `VS_ZH/SBV/KSR/PAR` the analyzer reads is in both lists, and a retired one is named nowhere. Added 2026-12-18: a forwarded switch is also in `vs.main/env-names` |

Each file is run as `bin/vs test test/xfail/type-system/u8/<file>` (README.md's form). The A/B form is
`VS_SHAPE_OFF=<key> bin/vs test <pin files>`. Running the tests against a probe pair's output rather than the
installed engine is NOT VERIFIED: procedure.md §1 step 7 does not say how.

## 5. Measurements

| what | baseline | command |
|---|---|---|
| the board | "BASELINE-2026-12-07: native ×9.0, wasmtime ×12.9 (31/31)" (`docs/perf-research/BASELINE-2026-12-07.md:64`); noise under 4 % (:68) | `bin/vs bench --runs 3 --out <w>/rows.tsv --engine both --cache <fresh>` (`src/vs/main/run.vs:913-925`: the board compiled, then run with `--root <tree>` and the words after it; the flags after `bench` are the board's, as in `docs/receipts/scoreboard-2026-12-07.txt:16`) |
| the board at the phase-0 pair | unmeasured: phase 0 receipt (`docs/receipts/2026-12-11-type-system-phase0/README.md` §3 is still the placeholder `SCOREBOARD_SECTION`) | the same |
| shape-pass firings | phase 0 §2: 9 `__zhcap` records, 4 `__zhsp-*` over 2 definitions, 11 `__line-fold`. Firings on the suite: unmeasured (phase 0 §2 "Not measured") | the u1 firing trace (phase 0 §2) |
| the museum lanes | unmeasured: phase 0 receipt | `vs-aot --host --inherit-env --dir /::/ museum.wasm run <tree> --sets lanes` (museum_run.vs:5-7). How `museum.wasm` is built is NOT VERIFIED |
| pin allocations | each pin's own bound (cited per case in the test files) | `bin/vs test <pin>` with and without `VS_SHAPE_OFF=<key>` |
| analyzer size | 23,850 lines (`wc -l src/vs/analyzer.vs`, this session) | the same, after step 4 |
| prices | probe pair 360 s, link 351 s, suite 17,082 s (`toolchain/prices.tsv`) | — |

The plan's expected delta is "none: the board must not move". A run outside 4 % blocks that pass's commit.

## 6. Dependencies

- **Unit 0.** The board baseline. The firing census by pass name (phase 0 §2) tells which passes fire at all. A pass
  that never fires on the corpus or the suite has an A/B that is trivially equal, and its receipt says so.
- **Unit 2 → 8.** The rung reads the table (`tt/slot-type`, U2 §2.2), so rows 1-2's switches and the body scan have no
  remaining reader. U2 names its handoff: "T1's shape premise and the `w5-body-rung-frame?` body scan"
  (`U2-unboxing.md` §6).
- **Unit 3 → 8.** `row-of`, `own-of`, `param-use`, `eo-purity` / `eo-purity-of-form` and the binding classes
  (`U3-effects-ownership.md` §2.3-2.4). U3 names its handoff: "ESC's refusal walk, THE SEEN CALLEE's depth-4 inlining,
  ZH's `zh-read-ok?` / `zh-init-ok?` shapes, L21's `lu-noret` / `lu-fresh` tables and `purity-infer`'s roster walk"
  (U3 §6).
- **Unit 5 → 8.**
  - `pl-plan`, `pl-legal` and `pl-sink`.
  - The `:lines` / `:range` / `:seq` / `:str` cursors.
  - `pl-spec` keeps F1's ten SPEC elements, so PAR, C9, AGG and F6 DIRECT keep reading them (U5 §2.3).
  - U5 names its handoff: "F1's purity gate, `auto>>`'s head-name grouping, zh-sp's consumed-once chains and THE
    COUNTED RANGE's doseq arm" (U5 §6).
  - C9 keeps calling `f1-step-pure?` until unit 8 (U5 §2.3); this spec re-points that function's body (row 12).
- **Units 4, 6 and 7 → 8:** none. Unit 7's certificates read the typed rules' records, not the shape passes.

## 7. Open questions

1. **A/B by switch or by deletion probe?** `dvw` sits in the kernel, and NOT VERIFIED is whether the kernel's env
   reader (program_runtime.vs ~24699, WASI `environ_get`) is reachable when `clobox` runs. **Recommend:** use
   `VS_SHAPE_OFF` for the analyzer passes (one pair serves all 20 keys). For `dvw` alone, A/B by deleting it in step
   3e's landing and comparing against step 1's pair.
2. **ZH's linear accumulator: unit 3 or unit 5?** The plan's §5 (line 253) gives "the linear-accumulator half of ZH"
   to unit 5, and §8 row 3 gives "ZH's linearity" to unit 3. **Recommend:** split the work this way.
   - Unit 3 owns the fact: an owned value consumed once.
   - Unit 5 owns the reduce-site sink, rows 19-20, which use that fact.
   - The loop-carried accumulator, row 5, retires with unit 3.

   The plan's §5 sentence should name the reduce site.
3. **`auto>>`'s head-name grouping** (`transducify-thread`, macros.vs:2792; `is-transducible?` :8901). U5 lists it for
   unit 8, but macros.vs is compiled before the analyzer and does not call into it (U3 §2.4 :235). **Recommend:** keep
   it. The `->>` hook (row 21) already hands reduce-shaped `->>` to the typed planner. The user macro has no type facts
   to read and stays a library macro.
4. **The F6 roster in macros.vs** (`-f6-pure-fn?`) has the same layering limit. **Recommend:** keep it (row 24) until
   the analyzer passes a verdict into F6's site.
5. **`inferPurity` is a public var** (it appears in the `.names` tables). **Recommend:** delete it with row 11. Restate
   `u3_effect_rows_test.vs:123-137` against `eo-purity-of-form`, which keeps `inferPurity`'s convention (U3 §2.1), in
   the same commit.
6. **`VS_ZH` after the retirements** switches only T8 and the driver. **Recommend:** keep the name. Renaming it is a
   museum and manifest edit with no gain.
