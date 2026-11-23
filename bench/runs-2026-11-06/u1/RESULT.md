# Unit 1 result: the fused loop and the unboxed-code rules, landed and measured

Plan: `vs/bench/runs-2026-11-05/cspeed/PLAN.md` §3 "Unit 1" (its done-bar at PLAN.md:666-676); the frozen change list
`u1/CHANGES.md`; the baseline `u0/RESULT.md` (pair 6dfaae213161917f, the previous box). Measured 2026-11-06, 1:52–2:07 PM ET,
on **pair 3261508d85821993 / core fbf4220942e867ca** (relink 2, commit 1bffceb9a), wasmtime 45.0.1, 4 CPUs, 15 GB, load
0.8–1.6, the box alone. The recipe is `u1/measure.sh` (u0's `run.sh` with in-repo paths: `measure.sh <data-dir> <bin-dir>
build why v1k v500k m5 mmap static scaling summ`), its checker `u2/tools/check2.py` against `cfast`'s output, every run under
`u2/tools/rss.py`. Logs: `u1/runs/` (`rows.log` one line per run, `summary.txt` the medians, `marginal.txt`, `static.txt`,
`scaling.log`, `why-*.log`, `data.sha256`). The data was generated here (`node vs/bench/1brc/generate.js --rows N`; the
generator is unseeded, so the rows differ from u0's; the sha256s are in `runs/data.sha256`); `cfast` built from
`vs/bench/1brc/cfast.c` is the reference and the IDENTICAL check is against its own output on the same file.

## In one paragraph

Unit 1 landed twice on this box. Relink 1 carried the reviewed fix of the first probe pair's reds (7847bbc73) and exposed two
more the compile wall had hidden: a let-bound boolean read as the INT 0 through THE INLINER's copy, and a range proof whose
64-bit bounds were computed with VS's 32-bit bit ops — unsound, two overflow checks gone. Both were fixed at the producer
(cf2750ee7), pinned, and relink 2 landed them. On that pair every program of CHANGES.md §2 is IDENTICAL to C's output at every
size and worker count; **5M rows complete for the whole vanilla family** (Unit 0: out of slab every time); vanilla's fold at
500k on one worker is **9.2 s against Unit 0's 26.2 s** (−65%), below the hand-fused `fuseonly`'s 9.7 s on the same box; and the
hand bench's full key compare is back on native code: **56.7 ns a row at one worker** (Unit 0: 34,222 — a boxed fallback),
against the no-compare control's 46.4. One done-bar item misses: `bench_mmap_plain` runs 1.21× `bench_mmap`'s worker time
(bar 1.10), which the Unit 2 brief routes to a named U2.2 row (F3r's loop-carried cursor rule). The `VS_RUNG=why` trace tripped
the compiler on the installed pair (a `binding` in the compiler's own namespace); the fix (45c02d24c) is proven on a probe link
whose traces close items 2 and 6 below.

## The landing, with its receipts (prices.tsv rows in brackets)

| leg                                       | relink 1 (`u1/relink/driver.log`)                                                                                                                                                      | relink 2 (`u1/relink2/driver.log`)                                                                                                                                                               | row                       |
| ----------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------- |
| mint (one call)                           | jit_wasm.vs 161 s (records: 26 new, 113 changed, 15 deleted)                                                                                                                           | jit_wasm.vs + wasm/backend.vs 181 s (records changed 0: relink 1's universe re-mint had already minted the fixed sources)                                                                        | mint-file 234.5 (core.vs) |
| records.py check                          | 4.8 s, stale 0 · doubled 0                                                                                                                                                             | 4.7 s, stale 0 · doubled 0                                                                                                                                                                       | —                         |
| linkstream                                | 3.1 s                                                                                                                                                                                  | 3.6 s                                                                                                                                                                                            | 4                         |
| byform-link (template built from records) | 497.6 s (template 212 s)                                                                                                                                                               | 487.7 s                                                                                                                                                                                          | 347                       |
| byform-land                               | 268 s, SPEED-GATE 1.01 PASS                                                                                                                                                            | 216 s STOP at SPEED-GATE 1.037 (tolerance 1.034) → diagnosed as the box's spread (`relink2/speed-gate-diagnosis.md`: probes byte-equivalent, 7-round re-measure 0.993) → re-run 189 s, PASS 1.03 | 435                       |
| check-unresolved-callees                  | CLEAN, 31 s                                                                                                                                                                            | CLEAN, 31 s                                                                                                                                                                                      | —                         |
| universe re-mint (RULINGS §5 Q2)          | 667 s; stopped on `vs.core/prog--rand-nth--1` `layout value other=8,12` → records.py now prices F3f's door words 8 and 12 into the value family (3cc8636a9), tree adopted, check clean | 673 s, records changed 0, check clean                                                                                                                                                            | mint-universe 469         |

Both links read 40% above the ledger's link row on this box (under the two-times stop); the rows move with these receipts
(prices.tsv, this change).

### The §2 tests on the landed pair, before install (relink 2; `u1/relink2/tests/`)

34 files: 29 green, 5 red, none new.

- Green: fold_fusion, rung_minmax, **rung_range (33 + the new `shifted-bounds-stay-sound`)**, rung_store_spill, rung_door_long,
  rung_scope_elide, rung_undemote, **gap_value_def (9 + the new `an-inlined-let-bound-boolean-is-a-boolean`)**,
  partition_all_slice, pmap_release, fin_u6_semantics, pkt_a4_lazy, transient_owner, lazy_map_filter, core-census/par_xf_apply,
  auto-parallel/{l06_c10_engine_values, auto-par-thread-last-parallel, auto-par-fuse-tree-reduce, l06_c8_thread_first_arm,
  l06_c6_auto_explain} (the last two compile in 122 s each: under relink 1's 60 s runner timeout they walled; 180 s here),
  rung_bit_ops, rung_charcode, rung_checked_multiply, rung_loop, lazy_atom, lazy_seq, lazy_carriers_outermost_scope,
  retire_escape, gap_coll_parity_transients.
- The two accepted reds: line_range_seq 238/15 (`=` and `hash` on a LineRange need Unit 2's kernel arm, K4 of the brief);
  aset_retention 4/1 (not in Unit 1).
- Three pre-existing reds, the same verdict on the pre-Unit-1 pair 6dfaae213161917f (`/tmp/…/scratchpad/u1/oldpair-tests/`,
  run 12:50 PM ET): rung_param_arm 8/3; rung_bit_count and rung_divmod walled at `java.lang.Double/def-nan is not loaded`
  (a user macro the test expects in the running compiler).
- Programs compiled on the landed pair with 0 gap rows: vanilla_1brc, bench_mmap, bench_mmap_plain, line_fold_probe,
  vanilla_fuseonly_1brc.
- Not run: `rungsem.vs` / `b2sem.vs` byte-identical (no such files exist in the tree — `find` at 7847bbc73 finds none; the
  CHANGES.md line names a fixture that was never committed) and backend parity (`toolchain/dsl-backend-parity`, not a landing
  step by procedure.md §3; the gap rows above are 0 on every program).

### The two reds relink 1 exposed, fixed at the producer (cf2750ee7)

1. **gap_value_def `(false? (g9))` read the INT 0.** THE INLINER puts the callee's `(let [b (neg? 5)] b)` where the call stood;
   the caller's own let then binds THAT let, and the binding's bool provenance looked only at a direct nilbool node or a marked
   local, so `v` boxed with `box_i32` → 0 (`u1/reds/gap_value_def/hi.vs`: relink 1 `hi 0`, expected `hi false`). Every
   binding-mark site now asks `w5-nilbool-kind`, which sees through a let / do / if init (jit_wasm.vs w5-let-boolmark-env and
   the two emit walkers; backend.vs's two twins); `w5-bool-init-kind` deleted.
2. **rung_range lost two overflow throws.** F3r computed 64-bit bounds with VS's bit operations, which are 32-bit words
   (docs/semantics.md): `(unsigned-bit-shift-right -1 32)` in the compiler read -1, so `(ushr x 32)` of an unknown x was [0 -1],
   "within" 2^31, and `(* (ushr x 32) (ushr x 32))` lost its check (x = -1 answered -8589934591); the Long literal
   9223372036854775800 was rebuilt from its two words with `bit-or` / `bit-shift-left` and read as a small number, so
   `(+ (rem x 10) <it>)` was "proven" safe. Every bound is now + - * and compares: `w5-rng-pow2` by doublings, the sound widening
   `w5-rng-shr-widen` for a shifted proven interval, the literal as hi·2^32 + lo (`u1/reds/rng-bounds/`).

Both were foreseeable (the fix-report named the hidden-red risk before relink 1 started): a rule-22 charge of one records
landing and one universe re-mint, named here.

## The done-bar (PLAN.md:666-676), measured

Medians of 3 unless marked; the F3 leave-one-out rows are single runs (the plan's "with each switch at 0 once").

**1. Vanilla 500k / 1 worker, fold ms with VS_F1 on and off.**

|                                                         | wall          | fold      | maxrss     | runs                                                 |
| ------------------------------------------------------- | ------------- | --------- | ---------- | ---------------------------------------------------- |
| VS_F1 on (the default)                                  | **10,597 ms** | **9,244** | 193 MiB    | 10,377 / 10,597 / 10,623; fold 9,106 / 9,244 / 9,383 |
| VS_F1=0                                                 | 23,481        | 22,175    | 607 MiB    | 23,158 / 23,481 / 24,019                             |
| `vanilla_fuseonly` (hand fusion, u0's basis for F1)     | 10,934        | 9,705     | 192 MiB    | 10,729 / 10,934 / 11,044                             |
| `line_fold_probe` (arm 1 over a LineRange, `ARM1 true`) | 8,887         | 8,688     | **53 MiB** | split-ms 34 (no lines made)                          |

F1 takes 58% off the fold (22,175 → 9,244) and 68% off the residency; its generated step runs 4.7% faster than the hand-written
shape on the same box. The §0.3 restate rule of the Unit 2 brief ("differs from fuseonly's 10,299 ms by more than 10%") does not
fire. Against Unit 0's previous-box figures (wall 27,275, fold 26,174): −61% / −65%, of which the box itself accounts for some
(VS_F1=0 here reads 23.5 s against that box's 27.3 s).

Leave-one-out at 500k / 1 worker (one run each; the default's three runs span 9,106–9,383 fold):

| switch at 0                 | wall   | fold  | maxrss  |
| --------------------------- | ------ | ----- | ------- |
| VS_F3a (scope elision)      | 11,146 | 9,242 | 271 MiB |
| VS_F3b (hold a scalar node) | 10,850 | 9,107 | 275 MiB |
| VS_F3c (store spill)        | 10,315 | 9,072 | 193 MiB |
| VS_F3d (min / max)          | 10,432 | 9,163 | 193 MiB |
| VS_F3f (the long door)      | 11,195 | 9,346 | 280 MiB |
| VS_F3h (the length read)    | 10,465 | 9,157 | 193 MiB |
| VS_F3r (the range proof)    | 10,669 | 9,344 | 192 MiB |

No single F3 rule moves vanilla's fold outside the default's own spread at this size: the fold is the parse, the tuple and the
map, not the arithmetic. What F3a, F3b and F3f buy here is memory — each about 80 MiB of residency at 500k.

**2. `VS_RUNG=why` on vanilla, printed and banked.** On the installed pair every `VS_RUNG=why` compile trips the compiler
(`u1/runs/why-*.log` at 1:55 PM: `X 4 0 1457 vs.core/__vs-eveHashMapRawArr`): `w5-why-line` printed through `binding`, whose
expansion builds a `hash-map`, which in the compiler's namespace is core.vs's host-era constructor the builder image does not
serve — the class of defect 7847bbc73 fixed for `min` and `string?`. Fixed in 45c02d24c (a plain `println`, the `UNI-GAP`
precedent) and proven on a probe link; the traces are in §"The traces" below.

**3. `scan-rows`: the scope opener `leg:r.so`, and its worker ms at 5M / 1 worker.** Static (`runs/static.txt`, the `--debug`
build's wat): `brc-mmap/scan-rows` is 4,776 instructions and 502 calls, among them **4 calls of `leg:r.so`**, 172 `box-i32`, 59
`num-uadd/2`, 25 `num-shl/2`, 12 `num-band/2` and the rest of the arithmetic rows (the count is over the whole function, both
arms of the guard, not the loop alone; the loop's own path is read dynamically below). Dynamic: `bench_mmap` with the compare at
5M / 1 worker — **workers-ms 277 (255 / 277 / 280), wall 427 ms**, against Unit 0's 170,961 ms (its loop off native code); the
marginal **56.7 ns a row** (Unit 0: 34,222). Row 8's `w5-rung-undemote-key` is the producer fix that put the compare back on the
rung.

**4. `bench_mmap_plain` worker ms ≤ 1.10× `bench_mmap`'s.** 5M / 1 worker: plain 334 (327 / 334 / 343) against 277 → **1.21,
MISS**; marginal 68.7 against 56.7 ns (1.21); at 4 workers 19.6 against 15.1 (1.30). Both IDENTICAL at every size, both keep
the 25 collision stations. Per the Unit 2 brief (U2.0 item 1): F3r's loop-carried cursor / accumulator rule (CHANGES row 7,
"no loop-carried cursor / accumulator rule") becomes a named U2.2 row.

**5. Static `num-*` calls (wasm2wat of the `--debug` build; per function, not per row).**

| function                                             | instrs | calls | `num-*`                                                          | `box-i32` | `leg:r.so` |
| ---------------------------------------------------- | ------ | ----- | ---------------------------------------------------------------- | --------- | ---------- |
| `fold-chunk` (the site: arms 2 / 3 and the dispatch) | 884    | 158   | 22 (inc×7 add×4 equals×2 mul×2 sub×2 min×2 max×2 lt×1)           | 23        | 5          |
| `fold-chunk__line-fold1` (arm 1's generated defn)    | 2,925  | 309   | 36 (add×10 inc×10 dec×4 long×2 equals×2 mul×2 sub×2 min×2 max×2) | 108       | 5          |
| `add-row`                                            | 119    | 35    | 4 (min add max inc)                                              | 7         | 1          |
| `parse-tenths`                                       | 127    | 18    | 5                                                                | 3         | 1          |
| `parse-line`                                         | 150    | 28    | 6                                                                | 4         | 1          |

The arm-1 frame still calls the numeric rows and boxes: `[name t]` is a tuple (F2 is Unit 2's) and the stats vector's `nth`
reads are boxed (the typed door is Unit 2's). `line_fold_probe`'s `fold-text__line-fold1` is the same 2,925 / 309 / 36 / 108.

**6. `VS_RUNG=why` on `line_fold_probe.vs` for `<site>__line-fold`.** Same trip as item 2 on the installed pair; §"The traces".

## The scoreboard rows the Unit 2 brief grades against (§0, "After Unit 1")

| row                                                                  | Unit 0 [M, previous box]         | brief's [E] after Unit 1                     | **measured here**                                                                                 | `cfast` here |
| -------------------------------------------------------------------- | -------------------------------- | -------------------------------------------- | ------------------------------------------------------------------------------------------------- | ------------ |
| vanilla 500k, 1 worker, wall (fold)                                  | 27,275 (26,174)                  | ≈ 11.3 s                                     | **10,597 (9,244)**                                                                                | 12           |
| vanilla 500k, 4 workers, wall (fold)                                 | 22,173 (21,053)                  | unknown                                      | **7,303 (5,992)** — two chunks fold at 250k chunk-lines                                           | 17           |
| vanilla 5M, 1 worker                                                 | rc 134, out of slab              | completes                                    | **104,108 ms, fold 92,435, maxrss 1,516 MiB, IDENTICAL** (n=1)                                    | 92           |
| vanilla 5M, 4 workers                                                | rc 134                           | unknown                                      | **56,635, fold 45,377, 1,530 MiB** (n=1)                                                          | 34           |
| marginal ns/row, 1 worker (5M − 500k) ÷ 4.5M                         | not measurable (stand-in 54,234) | fuseonly's 22,395                            | **20,780** (fuseonly here 21,186; line_fold_probe 17,813)                                         | 17.8         |
| marginal ns/row, 4 workers                                           | not measurable                   | —                                            | **10,963**                                                                                        | 3.8          |
| `bench_mmap` with the compare, marginal 1w / 4w                      | 34,222 / 13,228 (boxed)          | the grading target once ≤ 2 × `bench_mmap_p` | **56.7 / 15.1** — 1.22× and 1.15× the control: a grading target now                               |              |
| `bench_mmap_p` (no compare; not a correct program), marginal 1w / 4w | 40.0 / 22.7                      | the [E] basis                                | **46.4 / 13.1**                                                                                   |              |
| the compare term (`bench_mmap` − `bench_mmap_p`)                     | unknown                          | [E] 5.9 / 3.3 ns                             | **10.3 ns (1w) / 2.0 ns (4w)** — §0.3's restate fires: the 1-worker term is 1.7× the estimate     |              |
| `bench_mmap_plain`, marginal 1w / 4w                                 | —                                | ≤ 1.10 × `bench_mmap`                        | 68.7 / 19.6 (1.21 / 1.30)                                                                         |              |
| `scripts/check-scaling` (100k rows, best of 3)                       | —                                | ≥ 1.6                                        | **serial 3,680 ms, mesh 4w 1,938 ms, ratio 1.9 PASS**                                             |              |
| output                                                               | IDENTICAL                        | IDENTICAL                                    | IDENTICAL on every row (the control's known DIFFERS at 1k/4w and on `collide.txt` reproduce u0's) |              |

Start-up (the 1k rows, 1 worker): wall 153 ms, of which the four phases are 43 (fold) + 45 (format) + 1 + 0 → about 64 ms
before the first phase (Unit 0: 91). At 4 workers 201 ms (phases 41 + 45 + 1 + 1). The first run after a build (cold
wasmtime cache) 790 / 750 ms.

Per phase at 500k / 1 worker (medians): slurp 47, split 875, fold 9,244, format 273; at 5M: 482 / 8,953 / 92,435 / 2,123. The
split is linear (1.75 µs a line) and is what U2.2's line view removes; the fold's 18.5 µs a row at 500k and 20.5 at 5M is the
remaining distance to `bench_mmap`'s 56.7 ns: ×330.

## What this changes in the Unit 2 brief, by its own §0.3 rule

- **5M completes**, so the units are graded on the 5M marginal from here, not the 500k stand-in.
- **The compare term is measured**: 10.3 ns at 1 worker, 2.0 at 4, replacing the [E] 5.9 / 3.3; the §0 "after this lane"
  sums move with it (1 worker: 40.0 + 10.3 → but the control here reads 46.4, so 2 × (46.4 + 10.3) = 113 ns is U2.2's 1-worker
  bar on this box; 4 workers 2 × (13.1 + 2.0) = 30 ns).
- **`bench_mmap` with the compare is a grading target** (1.22 × the control at 1 worker, under the brief's 2 × rule).
- **Item 4's miss** is the named U2.2 row the brief already reserves for it.
- The leave-one-out says the F3 rules are not where vanilla's remaining time is; F2 (the tuple), the typed door and F5 (the
  table) are, which is U2.2's list.

## What failed or was not done

- **`VS_RUNG=why` on the installed pair** trips the compiler (item 2 and 6's producer defect, fixed in 45c02d24c; read on a probe
  link, below; the record of that one form rides the next landing).
- **Item 4 misses** at 1.21 (named above).
- **5M rows are single runs** (the brief's recipe says medians of 3; each 5M vanilla run is 100 s and the family's four were
  run once, as u0's were).
- **`rungsem.vs` / `b2sem.vs`** do not exist in the tree; backend parity not run (not a landing step).
- **The speed gate's tolerance** stopped one land on this box's spread; diagnosed, not changed (a toolchain row for the operator).
- **The data differs from u0's** (unseeded generator), so the per-row figures compare across boxes and files; the IDENTICAL
  checks are against `cfast` on this box's files.
- **The fast loop was not used for Unit 1**: both relinks went through the landing path, and the hidden-reds fix was built
  before it was proven. The dev image and THE SESSION are set up after this measurement for U2.0 onward (the receipt is
  appended below when it lands).

## The traces (items 2 and 6), read on the probe link

The probe builder (`u1/whyprobe/`: one mint of `jit_wasm.vs` into a copy of the tree, 4 records changed —
`w5-why-line` and the three that inline it — then `records.py linkstream` + `byform-link`, 465 s; the installed core serves
the programs) compiles all four programs under `VS_RUNG=why` with **no X row**: vanilla 38 lines, `line_fold_probe` 42,
`bench_mmap` and `bench_mmap_plain` 111 each (`u1/runs/why-*.log`). The record is harvested into the tree (3f60107a2) and
rides the next landing.

**RUNG-OFF: 0 lines in every program.** No frame of vanilla, the probe, or either hand bench falls off unboxed code — item 2's
"no RUNG-OFF" holds for `scan-rows`, which the dynamic figures confirm (277 ms of workers at 5M).

**SCOPE-OPEN (a rung loop that still opens an iteration scope), by first impurity:**

| program                                             | lines | the first impurity named (count)                                                                                                                                                                                                                                                                           |
| --------------------------------------------------- | ----- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| vanilla                                             | 5     | `call:seq` ×2, `call:vs.core/num-lt` ×2, `call:vs.core/rt-field` ×1                                                                                                                                                                                                                                        |
| `line_fold_probe`                                   | 8     | `call:seq` ×3, `call:vs.core/num-lt` ×3, `call:vs.core/rt-field` ×2                                                                                                                                                                                                                                        |
| `bench_mmap` (= `bench_mmap_plain`, identical sets) | 28    | `call:mmap/cas-i32!` ×7, `boxed-arm:mmap/load-i32` ×7, `call:vs.core/num-ge` ×3, `node-key:1314276675` (an interop node) ×3, `boxed-arm:mmap/i32`, `call:vs.core/rt-lng-bits`, `call:vs.core/num-dec`, `call:throw-error`, `call:seq`, `call:vs.core/num-lt`, `call:lookup-value`, `call:identity` ×1 each |

So the "no SCOPE-OPEN for scan-rows" half of item 2 cannot be read by name: **every frame prints as `fn/<arity>`** — the
def name `w5-why-def-set!` reads from 'WBUF' slot 49 (CHANGES row 10) resolves to nil on this pair, a second defect of the
why path, named here for the next landing (the lines are attributable only by arity and reason). Read by reason: the
`num-lt` / `num-ge` / `num-dec` lines are compares and steps the rung did not fuse (a boxed operand in the test), the
`rt-field` lines are vanilla's `[name t]` tuple reads (F2 is Unit 2's), `seq` is the chunk walk, and the `mmap/cas-i32!` /
`boxed-arm:mmap/load-i32` lines are the bench's table probes whose addresses the rung does not class long — each a reason a
Unit 2 pass removes (F2, F4, the typed door, F5), none a new item. Item 6's expectation ("the inlined `(= (first s) \-)` is
expected to veto the frame") did not happen: the probe's `<site>__line-fold` prints no RUNG-OFF.

## The dev image and THE FAST LOOP's receipt (procedure.md §1, set up after the measurement)

The C embedder built against wasmtime 45.0.1's prebuilt C API (`vs/term/hosts/c/build`, 2026-11-06 1:22 PM ET); the dev image
is the `:redef` link of the tree's records at 3f60107a2 (`BYFORM_LINK_POLICY=redef byform-link`, 259 s, image
5402ddae60e45ed8, 14,861,229 B, its .symtab beside it, `vs/.work/dev/dev-image.wasm`). `toolchain/fast-loop` over it
(`u1/devimage/fast-loop.log`): **FAST-LOOP: 30/30 right · T-edit max 676 ms · 30 under 1000 ms · 0 traps/X rows -> GREEN**
(2:24:42 PM ET) — compiler forms, leg-needing compiler and core forms, a redefined core form reached through the image,
multi-arity, value defs, atoms, defmacro and a kernel-file edit all answer their new bodies in the running image. U2.0 onward
edits per form in THE SESSION and proves a change there before any mint; only the harvest (a mint of the edited files) and a
probe pair for emitter / macro rules go through the build.
