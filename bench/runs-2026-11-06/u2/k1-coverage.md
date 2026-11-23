# K1 coverage — does fix (i) cover each measured red? (c-speed U2.0, product 4-K1)

_Written 2026-11-06, 3:15 PM ET, at `39cf8f9a2` on `claude/vs-1brc-o4c` (e202678a3 or later, as the lane brief
requires). Read from the sources at this commit; measured on the installed kernel `vs/src/vs/kernel/wasm/kernel.wasm`
(Nov 6 17:06) with the bake-cut program runtime `vs/.work/bake-cut/wat/program-runtime.wasm` (Nov 6 19:20) through the
kernel-direct rig `u2/rigs/k1_first_push_rig.py` (its log `u2/rigs/k1_first_push_rig.log`, 4/4 PASS, 03:11:08 PM ET).
The c1b rows are read from `vs/bench/runs-2026-11-06/retention/c1b/*.out` as they are (compiled on the pair of that run;
not re-run here). The brief: `docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md` §3 K1 (lines 678-728)._

## 0. The answer

**A scope log is OPEN at every one of the four measured reds' `accnew`, so by the brief's own test fix (i) "covers" all
four — and fix (i) changes nothing, because it is already what the shipped code does.** The fresh data block of a builder
is allocated through `kernel/alloc_block` (`program_runtime.vs:17115-17123` `acc_data_new` → `alloc_sized`
`:698-757`, the ≤ 64-B path at `:751-756`), and `alloc_block` notes every block it hands out in the open log
(`alloc.vs:2005` → `tally.vs:2004-2024` `tl_log_note`, which also materializes the innermost open scope and its log,
`:2012`, `:2445-2447`). So wherever a log is open the block already carries LOGGED, and `tally_store` already takes the
logged K6 arm at the first push (`tally.vs:1558`, `:1580-1582`).

**The red is the K6 arm itself, not the U4 arm the brief names.** `acc_append` writes slot _n_ and fill _n_+1
(`program_runtime.vs:17158-17159`) _before_ it calls `tally_store d 0 x` (`:17160`). The K6 arm then publishes `d`
(`tally.vs:1580` `tally_hold c`): a publish holds the block's edges (`:1242-1251`), and for a `'vec '` data block the edges
are its fill slots (`tl_edges` `:970-973` → `retire.vs:758-769` `rt_form_n`: "A 'vec ' data block's count is its FILL"),
so the just-written `x` is held once there — and then held _again_ by `:1584` `tally_hold new`. The data block's own
free (the log's close takes the log's count, the flush frees it and drops its fill slots once) gives one of the two back.
**Net: the first element pushed into every fresh data block keeps one count for ever** — at `accnew` and again at every
doubling copy (`acc_data_copy` `:17138-17150` + `acc_append` on the copy: elements 1, 11, 21, 41, …).

Measured on the real kernel (rig cases A-D, §3): with a log open the first push reads count 2 and survives the scope
close with count 1 while the second push reads 1 and is freed; with no log open _every_ push is held and RULEHELD (the
U4 arm). The c1b rows carry the K6 signature, not U4's: one partition retained where five were pushed (§2).

**So no out-of-band record is drafted** (§5): the per-(container, slot) record of rule holds is an alternative for
builders the U4 arm reaches (none of the four), and the fix the four need is a port edit in `acc_append`'s order of
operations (§4), not a new structure.

## 1. The table

| red (`p12_pmap.vs`)                                                       | where the `accnew` runs (frame / unit / top-level form)                                                                                                                                                                                                                                                                                                                                      | log open?                                                                    | arm at the first push | covered by (i)?                                                                                          |
| ------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------- | --------------------- | -------------------------------------------------------------------------------------------------------- |
| **p12-b1** (`:128`): `(let [o (rt-accnew)] (rt-accpush o (first P)) nil)` | the user's own `rt-accnew`, inside the top-level `(def result (case exp …))` (`:84`). Under `link` a def root whose init is a value is framed as `(fn [] init)` under the UNI frame (`boot.vs:558-575`); the UNI frame opens the fn body's scope when the body allocates (`backend.vs:354`, `jit_wasm.vs:9667-9676`) and this `let` opens its own (`backend.vs:1615`). Main thread, no unit. | **yes** (source + measured: b1 = b2, §2)                                     | K6                    | yes in the brief's sense — vacuous: the block is already logged and the red is the K6 arm's double count |
| **n-vec-count1** (`:116`): `(vec (pa-new 10000 lines))`                   | `core.vs:9320` `prog--vec--1` → `:7129` `prog-h-lzitems` → `rt-items` → `program_runtime.vs:19974` `pitems` → `:19979` `lzall` → `:23180-23192` `lzall`'s `accnew` (`:23182`). Corpus frames under the same top-level form's scope; main thread, no unit. First push = the first partition carrier X1.                                                                                       | **yes** (source + measured: count4 control keeps nothing, §2)                | K6                    | same                                                                                                     |
| **n-mapv-direct** (`:114`): `(mapv count (pa-new 10000 lines))`           | `core.vs:7261` `prog--mapv` → `:7040-7043` `prog-h-hof-each`: `(rt-items c)` → `pitems` → `lzall`'s `accnew` (first push X1); then its own `o (rt-accnew)` (`:7042`, first push a boxed count — one 64-B box). Same frames; main thread, no unit.                                                                                                                                            | **yes**                                                                      | K6                    | same                                                                                                     |
| **e-count** (`:118`): `(count P)` then `(reduce + 0 (map count P))`       | `core.vs:19969` `prog--count--1` → `count` → `program_runtime.vs:8845-8848` `cnt`: a lazy carrier counts "its items, realized whole" — `(acc_len (lzall x))` → `lzall`'s `accnew` (first push X1). Main thread, no unit.                                                                                                                                                                     | **yes** (source + measured: e-items = e-count, e-seqcount keeps nothing, §2) | K6                    | same                                                                                                     |

"Log open" here means: `ThreadUnsafe_TALLY_DEPTH` > 0 on the thread (a scope open, materialized by this very allocation
if it was not yet: `tally.vs:2430-2447`), no quiet window (`:2004-2008`; the quiet callers in `program_runtime.vs` are
the intern / HAMT / registry tables and `r.nq`'s one-block arithmetic, `:929-1221`, `:3444`, `:8071-8088`, `:18052`,
`:27517`, none on these paths) and no manual hold (`retire.vs:780-887`, the retire diff's own).

## 2. Why the c1b rows say K6, not U4 (the data, before the rig)

Under the U4 arm the container stays uncounted, so **every** push holds its element and sets RULEHELD on it
(`tally.vs:1573-1579`: the arm runs per store, `c` is never published). Under the K6 arm only the first push into each
fresh data block is over-counted (§0). The rows (class-4 live blocks, `split` → `after-<exp>`; one partition is 10,000
cells of 64 B):

| row                           | pushes into the builder             | class-4 delta                                       | reading                                                                   |
| ----------------------------- | ----------------------------------- | --------------------------------------------------- | ------------------------------------------------------------------------- |
| b1 (`:128`)                   | 1 (X1)                              | 52,562 → 63,553 = **+10,991**                       | one partition's realized cells kept                                       |
| b2 (`:129`)                   | 2 (X1, X2)                          | 52,562 → 63,553 = **+10,991**, identical to b1      | the second push keeps nothing: U4 would have kept X2's partition too      |
| n-vec-count1 (`:116`)         | 5 (X1..X5, `lzall`)                 | 52,471 → 63,442 = **+10,971**                       | X1's partition (the one `count` realizes) kept                            |
| n-vec-count4 (`:117`) control | 5                                   | 52,471 → 52,504 = **+33**                           | X5's partition realized and freed: under U4 X5 would be RULEHELD and kept |
| n-mapv-direct (`:114`)        | 5 + 5 counts                        | 52,471 → 63,443 = **+10,972**                       | X1's partition kept, X2..X5's freed after their counts                    |
| e-count (`:118`)              | 5 (`cnt` → `lzall`)                 | 52,516 → 63,496 = **+10,980**                       | X1's partition kept, X2..X5's freed                                       |
| e-items (`:119`)              | 5 (`rt-items` → `lzall`)            | 52,516 → 63,496 = **+10,980**, identical to e-count | the same builder                                                          |
| e-seqcount (`:120`) control   | 0 (a `seq`/`next` loop, no builder) | 52,517 → 52,555 = **+38**                           | no builder, nothing kept                                                  |

Every row that pushes five carriers and then realizes all five keeps exactly one partition. That is the K6 signature
(first push only); the U4 signature (every push) would keep five. The brief's "[V here]" mechanism was read from the
U4 arm's text, not run; the rows were already inconsistent with it.

## 3. The rig: the arms measured on the installed kernel

`python3 -I vs/bench/runs-2026-11-06/u2/rigs/k1_first_push_rig.py` (wat2wasm 1.0.39 on PATH for the loader's driver;
the Python `wasmtime` package; `World` / `Thread` from `vs/wasm-threads/tests/kernel_direct_pin_retire_threads.py`,
as `kernel_direct_tally.py` loads them). The elements are INT32 boxes minted before any scope opens (a block minted under
an open log carries the log's own count as well, `tally.vs:1251`; the first run's log `k1_first_push_rig.run1.log` shows
those +1s). Each line is the kernel's own answer: `tally_count` (−1 uncounted · 0 parked · k holders),
`tally_drop_ruled` (1 iff RULEHELD stood), `alloc_kstat_block_free` after a scope close and two flush rounds.

```
RESULT A-no-log-first-push-U4             PASS  count(x1)=1 count(x2)=1 count(d)=-1 ruleheld(x1)=1 ruleheld(x2)=1 freed-after-ruled-drop=True/True
RESULT B-log-open-first-push-K6           PASS  scope=1 count(x1)=2 count(x2)=1 count(d)=1 ruleheld(x1)=0 | after close+flush: d-freed=True x1 count=1 freed=False x2 count=-1 freed=True
RESULT C-held-before-first-push-CNT       PASS  count(d) before push=2 count(x1)=1 | after drop(h)+close+flush: x1 count=-1 freed=True
RESULT D-log-open-growth-K6-again         PASS  counts after push=[3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2] | after close+flush=[1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 1]
K1-RIG: 4/4 PASS
```

- **A, no scope open:** the U4 arm as the brief describes it — both pushes held once and RULEHELD, the data block never
  counted; `tally_drop_ruled` gives each back and the flush frees them. Every element, not only the first.
- **B, a scope open:** the K6 arm — x1 counted **twice** right after the first push (the publish's walk + `:1584`), x2
  once, the data block at 1 (the log's); after `tally_scope_close` + flush the data block and x2 are freed and **x1
  survives with one count** and no RULEHELD. This is the red, on the kernel, in one builder of two elements.
- **C, the handle held before the first push** (brief §2.4's rule for the view: "the container is counted by its holder
  before its first store"): the data block is published by the handle's hold with fill 0, the first push takes the
  counted arm, x1 is counted once and freed with the builder. Clean.
- **D, eleven pushes:** the 11th lands in the doubling copy; after the close x1 **and x11** each keep one count, x2..x10
  are freed. (Right after the pushes the copy's publish has walked the ten copied slots too, while the old block is
  still alive until the close: 3 / 2 / 2.) The brief's "any first push into a fresh builder" is exactly right once
  "fresh builder" reads "fresh data block", the copy included.

## 4. What fix (i) is, and what the producer fix is

- **(i) as written is the status quo.** "accnew's fresh data block is noted by the open log at allocation" — it is
  (`alloc.vs:2005`; `tally.vs:2004-2024`; `program_runtime.vs:751-756`). "tally_store then takes the logged (K6/L24) arm:
  the block is counted under the log and freed with it" — it does and it is (`tally.vs:1558`, `:1580-1582`; rig B:
  `d-freed=True`). What is not freed with it is the one extra count on the first element. A port edit that re-states
  (i) would land no change and leave every row of §2 red.
- **Where no log is open (i) reaches nothing either:** a frame that opens no scope (`program_runtime.vs:27462-27463`:
  "a frame WITHOUT the close (every wext / wmulti frame, every record of the previous compiler) keeps r.h / r.l,
  region-only"; the run's level; a quiet window) has no log to note the block into, and the U4 arm fires as in rig A —
  that is the carrier case the brief already names as not covered (the U4 arm `tally.vs:1558-1579`, its widening `:1567-1577`). None of the four reds runs
  there.
- **The producer fix for the four reds, a port edit in `program_runtime.vs` (no kernel source):** `acc_append` must
  take the store rule _before_ it writes the slot — `(kernel/tally_store d 0 x)` ahead of the `i32-store`s at
  `:17158-17159` — as the in-place put already does (`:25260-25261`: `pstore` first, then the `i32-store`; and
  `tally.vs:1545-1546`: "the store rule — c holds new, then lets old go"). With the slot unwritten, the K6 publish walks
  only the _n_ slots already present and the explicit hold counts `x` exactly once; the counted and U4 arms are
  unchanged by the order. The same ordering is what rig C shows from the other side (a container counted before the
  write stores cleanly). Under the brief's build rules this rides U2.1's probe pair as the brief already planned for (i)
  (§0.2, §3 "kernel ports … need only a probe pair"); it is one defn, no record beyond `acc_append`'s.
- **Its done bar (the brief's failing commands, unchanged):** `vs compile …/c1b/p12_pmap.vs` then the `b1`,
  `n-vec-count1`, `n-mapv-direct` and `e-count` rows reading their controls' deltas (b2 / count4 / e-seqcount: ≤ +40
  class-4 blocks), `pmap_release_test` with its `(vec (partition-all …))` bound tightened to the `map` control's
  (+≤ 100 blocks), and rig B/D reading `x1 count=0`/freed after the close (the rig's expectations flip with the fix).
- **The guard (brief §3 K1) stands as written:** the ordering change touches the same K6/U4 texts the 2026-10-28
  custody fix guards, so the 3-of-3 reproducers, `lazy_carrier_custody_long_test` and `kernel_direct_tally.py` T1-T9
  run on that probe pair before the freeze.
- **Scope of the defect beyond p12 (read, not measured beyond rig D):** every builder a logged frame makes whose first
  element is a slab block takes the same extra count — `prog-h-hof-each` (`core.vs:7040`), `lzall` and `lix`
  (`program_runtime.vs:23180`, `:20006`), the 32-item chunk builder of the chunked cell view (`core.vs:7148-7160`,
  `rt-accnew` at `:7153`), `acc_conj_form` (`:17164-17167`), and the emitter's own vector literals (`k.vj`, the
  `accpush` comment `:17178-17185`). Each is one leaked count per fresh data block, invisible until the element is large
  (a realized partition) — which is why the brief's `pmap_release_test` bound had to allow one whole partition.

## 5. The out-of-band alternative: not drafted, and why

The brief's clause (`:706-708`) draws the per-(container, slot) record of rule holds for a red that fix (i) does not
reach because no log is open at its `accnew`. None of the four is such a red (§1), and none of them takes the arm whose
holds such a record would give back (the U4 arm's RULEHELD; rig A is the only case where `tally_drop_ruled` answers 1).
A record keyed by (container, slot) would give back one hold per store; the K6 red has one hold too many on the
_publish_, which no per-store record names. Drafting it here would design for the wrong arm. It stays what the brief
made it: the alternative for the carrier case (the U4 arm `tally.vs:1558-1579`, its widening `:1567-1577`), which this product does not
measure and which U2.3's bars already depend on by the view's rule (rig C).

## 6. Readings, by file:line (this session)

- `tally.vs`: `tally_store` 1553-1586 (the uncounted test 1554; the logged test 1558; U4's hold + RULEHELD 1578, its
  return 1579; K6's publish 1580-1582; the hold of new / drop of old 1583-1585); the store-rule header 1544-1552;
  `tl_is_logged` 576-581; `tl_alloc` quiet 328-334; the publish and its count (+2 when LOGGED) 1242-1251; `tl_edges`
  909, the `'vec '` arm 970-973, the ACCB arm 974-980; `tl_value_form` 752-763; `tally_drop_ruled` 1531-1535;
  `tally_count` 1606; `tally_log_open` 1996-1999; `tl_log_note` 2004-2024; THE LAZY SCOPE 2430-2447; `tl_scope_mat_cur`
  2445-2447; `tl_scope_mat` 2460-2473; `tally_scope_close` 2976.
- `retire.vs`: `RT_TK_VEC_FORM` 172 (= 1986356000, the `'vec '` data block's typekey written at
  `program_runtime.vs:17118`), `RT_TK_ACCB` 173, `RT_FORM_SLOTS_OFF` 178; `rt_form_n` 758-769; `rt_manual_hold` 780-887.
- `alloc.vs`: `alloc_block` 1990-2006 (the hook 2005); the class-15 funnel's hook 3171-3175; `coalesc_alloc_owned` 4535
  (through the same funnel).
- `program_runtime.vs`: `alloc_sized` 698-757 (coalescing 729-750, ≤ 64 B class 4 at 751-756); `cnt` 8845-8848;
  `acc_data_new` 17115-17123; `acc_handle` 17125-17135; `acc_data_copy` 17138-17150; `acc_append` 17153-17161;
  `acc_conj_form` 17164-17167; `acc_put_data` 17170-17174; `accnew` 17176-17177; `accpush` 17187-17202 (its
  comment 17178-17186); `pitems` 19974-19980; `lix` 20006-20023; `lzall` 23180-23192; the in-place put's order 25258-25262 and `pstore` 25263-25277;
  `pm_tally_store` 27414; the counted binding hold `leg:r.hs` 27457-27467 and the "frame WITHOUT the close" note
  27462-27463; the scope legs `leg:r.so` / `r.sc` / `r.ss` 27468-27486; `r.nq`'s quiet window 27493-27522 (the defn 27512).
- `core.vs`: `prog-h-hof-each` 7040-7056; `prog-h-lzitems` 7129-7146; `prog-h-lzix` 7148-7160 (`rt-accnew` 7153); `prog--mapv` 7261;
  `prog-h-lzpvcells` 8426-8432 (the F-C1a carrier p12's `pv-cells` copies); `prog--vec--1` 9320-9330; `prog--count--1`
  19969; `prog-h-count-any` 14042-14049 (the seq-walk count `prog-h-rf-n` uses; not on `count`'s path).
- `jit_wasm.vs`: THE SCOPE PER FORM 9663-9679 (a let, a loop iteration, a fn body open a scope; elision only for a
  let of scalar inits whose body allocates nothing); `w5-sc-on?` 9703; `w5-sc-open?` 9832. `wasm/backend.vs`: the UNI
  frame's six scope legs 339, the fn body's scope 354, a let's scope 1615. `jit/runtime_abi.vs`: 316-327 (the UNI
  frame's `r.hs r.ls r.so r.sc r.ss r.cy`), 733-740 (the wext frame's scope block).
- `boot.vs`: `e4_emit` 535; the frame bundle 558-575 (a non-def root under `(fn [] root)` in the UNI frame first; a
  def root whose init is a value framed as its init under UNI, gated on `link`).
- The brief: §3 K1 678-728 (the red 680-690, the mechanism 691-696, fix (i) 697-705, the coverage check 704-705, the
  out-of-band clause 706-708, carriers 709-711); Appendix A S1-B5 1519-1523. `u2/U2.0-CHANGES.md` product 4 (the K1 line).
- `retention/c1b/p12_pmap.vs` 1-146 (the rows cited by line above) and the `.out` files named in §2.
