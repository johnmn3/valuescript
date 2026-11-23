# K2: pstore's release narrowed to a unit (c-speed U2.0, product 5): the design

_Written 2026-11-06, 7:49 PM ET, at df703b60a on `claude/vs-1brc-o4c`, for the brief
`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md` §3 K2 (lines 730-757) and `u2/U2.0-CHANGES.md:30`
(product 5). Every source line cited below was read this session. The pair is 3261508d85821993
(`vs/src/vs/kernel/wasm/valuescript.wasm`). Measured rows give their receipt (`u2/k2/runs/receipts.txt`, 7:38-7:42 PM ET);
a claim that was neither measured nor read is labelled **inference**. No source was edited. The edits in §2 are the
proposal that two skeptics review (`U2.0-CHANGES.md:32`) before K2 can join U2.1's freeze (brief :740-753)._

## 0. The answer in brief

1. **Today, pstore releases every overwritten slot value into the RUN's scope, which never lets go.** Measured on this
   pair (`runs/probe_today.out`): 100,000 strings stored over 100 slots inside a future keep **+99,989** live blocks more
   than their control. 100,000 two-string vectors keep **+399,998**. §1.
2. **The brief's narrowing is unsound as worded.** It releases into "the innermost unit's root scope" on every store.
   A unit's end then frees values that frames OUTSIDE that unit still hold uncounted. §3.1 names four such readers: T3
   across a future, T3 across a nested future, a worker reading a shared array, and a frame below the unit holding a
   run-level value.
3. **The sound narrowing (§2).** Release into the open **outermost** unit's root scope, under three conditions:
   - the container was **made inside that unit**, which a tag written into the container at its creation records;
   - **no worker exists**;
   - a run-level value stored into such a container is kept by the run.

   Every other store keeps today's release.
4. **(f): YES, `tl_keep_rel` (`tally.vs:2829-2830`) needs a new bottom.** That is a kernel-source edit. So are the
   unit's record (tally.vs), a gate cell (alloc.vs, header-map.vs) and one store in eve_core.vs. The rest are port
   edits in program_runtime.vs. §6.
5. **The failing command compiles.** `pstore_unit_release_test.vs` gave rc 0, all 50 forms validated
   (`runs/pstore_unit_release_test.compile.log`). Its two store bounds are red today by ~98,000 and ~398,000 blocks (§4).
   The six fixtures (§5) all answer correctly on today's pair: 5.0 three times, `true` on all seven checks, and the
   mesh reader 3 runs out of 3. Under K2 they must answer the same.
6. **1BRC effect 0.** K2 is off on the mesh, and PLANS.md:504 already put its 1BRC effect at about 0. The gain is
   memory in store-heavy single-thread programs.

## 1. What pstore releases today, and why the old value lives to the run's end (a)

**The release path.** `pstore` (`program_runtime.vs:25273-25277`) runs for `old ≠ new`. It calls
`(kernel/tally_store c 0 new)` (old passed as 0: hold new, drop nothing, `tally.vs:1583-1585`).

- When that answers 1 (c counted, or logged and published under its log: `tally.vs:1553-1586`, K6's publish
  1580-1582), pstore calls `(kernel/tally_release old 1)`.
- Otherwise it takes arm (C), `tally_drop_ruled old`. This is the uncounted, unlogged container, U4's arm (1558-1579).
  K2 does not touch arm (C).

**What `tally_release v 1` does** (`tally.vs:2810-2826`), case by case:

- not a block: nothing (2811);
- a block an open log still notes (THE LOG'S HOLD, 2812-2820): the holder's count goes (2819), or nothing when no holder
  counted it (2820). The noting log keeps it until its close;
- a block no holder ever counted: kept only (2821-2824);
- a counted block: kept, then the holder's count dropped (2825-2826).

**Where "kept" goes.** It is `tl_keep_rel v 1` → `tl_keep_run` (2829-2830). `tl_keep_run` holds v once and sets its
KEPT bit (2655-2665). The run's scope "never tosses: it keeps a block by holding it once (its RUN-KEPT bit) and never
lets go" (`tally.vs:47-48`, 2650-2652). `memory-model.md:211-215` says the same: only units toss.

**So the common overwrite lives to the run's end.** The common case is a value made in an earlier loop iteration: its
noting log closed at that iteration's end, and the slot's store counted it. It leaves the slot holding one count that
nothing ever drops. The only overwrite that is not run-kept today is one made while the value's own noting log is still
open (2818-2819), for example two stores into one slot inside one scope.

**Why bottom 1 and not the storing form's scope.** The pstore comment gives the reason (`program_runtime.vs:25263-25269`),
and T3 is the counterexample (`b1/PLANS.md:261-266`; the full program and trace at `b1/plans-raw.json:328`):

- a callee's store lets go of a value its caller holds uncounted across the call;
- no argument hold is taken for a numeric callee (`jit_wasm.vs:16556-16558`, 16612-16614 for scoped frames), and a let
  takes none in a scoped frame (`jit_wasm.vs:9604-9609`);
- bottom 0 would keep the value in the callee's innermost scope, which the callee's close tosses (`PLANS.md:497`).

**Measured cost.**

- `b1/ANALYSIS.md:64-71`: 1M asets on the o4c pair take "the counted tail every time"; `tl_keep_run` is 4.8% of the run;
  about 52 B are kept per store.
- Here (`runs/probe_today.out`, the §4 shapes as a program): 100,000 strings over 100 slots inside a future:
  - the control +33 blocks, the stores +100,022;
  - vectors: the control +25, the stores +400,023;
  - every superseded value is still live.

## 2. The design (b)

### 2.1 P1: the unit's record (kernel, tally.vs)

Today the kernel cannot tell a unit's scope from any other. `pm_unit_begin` opens a plain scope
(`program_runtime.vs:27389`). A frame is `[keep][parent][depth][marker][inline]` with no unit mark
(`tally.vs:2454-2471`).

New per-thread globals, beside `ThreadUnsafe_TALLY_SCOPE` / `_DEPTH` / `_SDEPTH` (`tally.vs:242-244`):

| global                        | holds                                                                              |
| ----------------------------- | ---------------------------------------------------------------------------------- |
| `ThreadUnsafe_TALLY_UNIT_D`   | the depth of this thread's open **outermost** unit (0: none)                       |
| `ThreadUnsafe_TALLY_UNIT_F`   | that unit's materialized frame (a raw frame address, never an edge)                |
| `ThreadUnsafe_TALLY_UNIT_CUR` | that unit's serial (0: none, or K2 off for it)                                     |
| `ThreadUnsafe_TALLY_UNIT_SER` | the last serial issued on this thread, saturating at −1 (no serial is ever reused) |

New and changed code:

- **`tally_unit_open [] -> d`** (export, after `tally_scope_open` 2440-2442):
  - `d = tally_scope_open`;
  - when `UNIT_D = 0`: `UNIT_D = d`, then `tl_scope_mat_cur` (2445-2447), then `UNIT_F = ThreadUnsafe_TALLY_SCOPE`;
  - when the gate (P4) reads "no worker" and `UNIT_SER ≠ −1`: `UNIT_CUR = ++UNIT_SER`;
  - answers d.

  The materialization costs nothing today's units do not already pay (**inference** from two readings: the unit's mark
  box always allocates, `runtime.vs:3355-3361` `alloc_block 3`, and the first logged allocation materializes the
  innermost scope, `tally.vs:2011-2012`).
- **`tally_unit_tag [] -> UNIT_CUR`** (export).
- **`tally_scope_toss`** (2841-2896): after 2895, when `UNIT_D ≥ d`, set all three of `UNIT_D`, `UNIT_F`, `UNIT_CUR` to 0.
  This covers the unit's own end (`pm_unit_end`, `program_runtime.vs:27401-27409`). It also covers a throw's unwinding:
  the catcher's close pops the unit's scope (`tally.vs:2833-2836`).
- **`tally_thread_release`** (2582-2585): the three reset with the frames.

### 2.2 P2: the container's tag (port, program_runtime.vs; one store in eve_core.vs)

The tag is written into the container itself, in the word at +12 that no FORM layout uses.

- FORM layout: count @+16, slots @+24 (`program_runtime.vs:5720`).
- `mkblk` writes +0, +4, +8 and +16 (`program_runtime.vs:5732-5739`).
- `acc_data_new` writes +0, +4, +8, +16 and +20 (17115-17123).

| code point                                        | edit                                                                                     | why                                                                                                                                                                                                                                                                                                                                          |
| ------------------------------------------------- | ---------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `acc_data_new` (`program_runtime.vs:17115-17123`) | `(wasm/i32-store d 0 :offset 12)`                                                        | every builder data block's +12 is written, so it is never stale. Rule 12: "the builder initialises every field it reads" (`memory-model.md:242-248`). A copy (`acc_data_copy` 17138-17149, through `acc_data_new`) is therefore never tagged: its values may predate the unit                                                                |
| `rt-acc-sized` (`program_runtime.vs:25593-25594`) | after `acc_data_new`: `(wasm/i32-store (acc_data h) (kernel/tally_unit_tag) :offset 12)` | the sized builders, Java arrays among them: `object-array` (`core.vs:19388`) → `prog-h-arr-sized` (19355) → `prog-h-coll-mkarr` (9799) → `(rt-acc-sized n)` (9803). mkarr's n pushes stay under `acc_cap_for n`'s capacity (17110-17112), so no copy replaces the block. Its other users are `core.vs:586`, 5339, 19684, 19812, 19841, 19901 |
| `ec_arr_new` (`eve_core.vs:2826-2844`)            | `(wasm/i32-store (wasm/+ d 12) 0)`                                                       | the one other creator of a builder's `'vec '` data block. A grep of 1986356000 over `kernel/wasm` finds it at `eve_core.vs:2834` and `program_runtime.vs:17118`. The rest are FORMs that never become a handle's data: `mkblk` at 6218, `form_from_vec` at 1835, the tally's keep blocks at `tally.vs:2415`                                  |
| `strm_mk` (`program_runtime.vs:86066-86073`)      | `(wasm/i32-store b (kernel/tally_unit_tag) :offset 12)`                                  | the second caller's container. `'strm'` (1836217459) is minted only at `program_runtime.vs:86068`, in `strm_mk` (grep over `kernel/wasm`), whose callers are `rt-stream-new` 86078 and `rt-stream-std` 86101-86120                                                                                                                           |

**Why +12 is safe to use** (three readings):

- The tally never reads +12 of a `'vec '` block as an edge. Its edges are the fill slots: `tally.vs:970-973` →
  `retire.vs:758-769` `rt_form_n`, count @+16, slots @+24.
- The tally's own `'vec '` keep blocks already keep a raw marker at +12 (`tally.vs:2421-2422`).
- A `'strm'` is a VALUE FORM. The tally reads its typekey @0, its mark @+4 and @+8, its count @+16 and its slots @+24
  (`tally.vs:748-751`, `'strm'` at 758), and never +12.

`arr_kind` reads +12 of the HANDLE, not the data block (`program_runtime.vs:17094-17100`). A sampled grep of the FORM
and builder regions of program_runtime.vs found no other +12 read (§8 item 1 is the full census).

**Why provenance lives in the container, not in the block's descriptor.**

- A bitmap-class descriptor is five columns and has no birth column (`alloc.vs:144-148`, :293).
- The flags word has only bits 10 and 11 free (`tally.vs:190-200`, `TALLY_F_ALL` 5118).
- A flag "names no log" (`tally.vs:1565-1566`).

A "born inside a unit" bit set at the log note would go stale after the unit ended. Cleared at its noting log's close,
it would be gone before any store into a constructed array: `prog-h-coll-mkarr`'s own scope closes before the caller's
first `aset`. Two bits cannot name a unit instance. The container's word can.

### 2.3 P3: the OUTERMOST open unit, not the innermost

The tag names the outermost open unit, and the release goes to that unit's root. Nested units on the thread (a future
inside a future, a `task-run!` inside a request) share the outermost unit's tag and root.

- **Why not the innermost.** The innermost would need a per-thread stack of open units, restored on every unit's end
  and on every throw past one. And a container made in an outer unit and overwritten in a nested one must not be freed
  at the nested unit's end: the outer frames still hold its values (fixture `t3_nested_unit.vs`).
- **The cost of the choice.** A nested unit's releases live until the outermost unit's end rather than its own. That is
  still a unit, never the run.
- **This deviates from the brief's wording "the innermost unit's root scope" (brief :736),** for the reason above. The
  first reviewer of the bottom-2 idea named the outermost: "Release old into the thread's outermost materialized unit
  scope" (`b1/plans-raw.json:338`, missed option 2).

### 2.4 P4: the single-thread gate

K2 releases into a unit's root only while no worker exists.

- **The cell.** A set-once header cell is proposed: `K2_MT_OFF` at 924, the free word after `EEK_CNT_SKIPPED_OFF` 920
  in the counters' line 896..959 (`header-map.vs:158-171`). The mode line 960..975 stays read-only after boot.
- **Who writes it.** boot.vs's boot-init writes 0 on every boot with the switches' cells. The map says those are
  written "on every boot ... so no run reads a value an image or an earlier run left" and "before any worker exists"
  (`header-map.vs:161-164`). `alloc_set_current_thread_id` (`alloc.vs:3571-3582`) writes 1 (atomic store) when
  `tid ≥ 2`, a worker's id: "main = 1, workers >= 2" (`alloc.vs:3462-3464`).
- **The mesh calls that setter on every worker.** "The threading host calls it once per worker instance"
  (`alloc.vs:3473-3474`). Measured: `runs/mesh_reader.transform.log` lists `alloc_set_current_thread_id` among the
  real setter exports the transform wires.
- **Who reads it.** `tally_unit_open` (no serial is issued while workers exist) and `tally_store_rel` (P6), per store.
  A worker that appears mid-unit therefore turns K2 off from that store on. Values released before it existed were
  superseded before any worker could read them.

### 2.5 P5: a run-level value stored into a tagged container is kept by the run

A value that is uncounted and noted by no open log is run-level data. Such values come from depth 0, a quiet window, or
manual-lifetime blocks: `tl_log_note` returns early for those (`tally.vs:2007-2010`). Inside a unit every allocation is
noted (2011-2024), so such a value predates the unit, and any frame below the unit may hold it uncounted.

When `tally_store_rel` takes bottom 2, it samples `new` before the store: a block, `tl_counted` 0 and not logged. After
an applied store it keeps such a value for the run (`tl_keep_run new`).

- Today such a value is run-kept at its first overwrite (§1). Under P5 it is run-kept at its store.
- So the one change is for a value stored once into a tagged container and never overwritten: the run keeps it where
  today the container's free would drop it. That is a leak, never a use after free ("leak over use-after-free": `memory-model.md:197-198`, `tally.vs:2730-2731`).

### 2.6 P6: the new bottom, and pstore's new body

```clojure
;; tally.vs 2829-2830: bottom 2, the open outermost unit's root (P1), else the run's
(wasm/defn- tl_keep_rel [v bottom]
  (wasm/if (wasm/= bottom 2)
    (wasm/if (wasm/global-get ThreadUnsafe_TALLY_UNIT_F)
      (tl_keep_in (wasm/global-get ThreadUnsafe_TALLY_UNIT_F) v)
      (tl_keep_run v))
    (wasm/if (wasm/not= bottom 0) (tl_keep_run v) (tally_scope_keep v))))

;; tally.vs, new export: pstore's applied path in one call. tag is c's +12 (P2), 0 when c has none.
(wasm/defn tally_store_rel {:export true} [c tag old new]
  (wasm/let [bt :- :i32 1  run :- :i32 0]
    (wasm/when (wasm/bit-and (wasm/not= tag 0)
                 (wasm/bit-and (wasm/= tag (wasm/global-get ThreadUnsafe_TALLY_UNIT_CUR))
                               (wasm/zero? (wasm/atomic-load :i32 K2_MT_OFF))))         ;; P2 + P4
      (wasm/set! bt 2)
      (wasm/when (wasm/bit-and (tl_is_block new)
                   (wasm/bit-and (wasm/zero? (tl_counted new)) (wasm/zero? (tl_is_logged new))))
        (wasm/set! run 1)))                                                             ;; P5, sampled before the hold
    (wasm/when (wasm/zero? (tally_store c 0 new)) (wasm/return 0))                      ;; arm (C): the caller's
    (wasm/when run (wasm/drop (tl_keep_run new)))
    (wasm/drop (tally_release old bt))
    1))
```

```clojure
;; program_runtime.vs 25273-25277: pstore gains the tag; its comment 25263-25272 is rewritten to say the above
(wasm/defn- pstore {:return :none} [c tag old new]
  (wasm/when (wasm/not= old new)
    (wasm/when (wasm/zero? (kernel/tally_store_rel c tag old new))
      (wasm/drop (kernel/tally_drop_ruled old)))))
```

### 2.7 Every code point

| #  | file:line                                                         | edit                                                                                                                                                                                                                 | kind              |
| -- | ----------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------- |
| 1  | `tally.vs:242-244`                                                | the four `ThreadUnsafe_TALLY_UNIT_*` globals (P1)                                                                                                                                                                    | kernel            |
| 2  | `tally.vs:2440-2442`                                              | `tally_unit_open`, `tally_unit_tag` after `tally_scope_open`                                                                                                                                                         | kernel            |
| 3  | `tally.vs:2895`                                                   | `tally_scope_toss`: reset the record when `UNIT_D ≥ d`                                                                                                                                                               | kernel            |
| 4  | `tally.vs:2582-2585`                                              | `tally_thread_release`: reset the record                                                                                                                                                                             | kernel            |
| 5  | `tally.vs:2829-2830`                                              | `tl_keep_rel`: bottom 2 (§2.6)                                                                                                                                                                                       | kernel            |
| 6  | `tally.vs` (after 2830)                                           | `tally_store_rel` (§2.6)                                                                                                                                                                                             | kernel            |
| 7  | `tally.vs:82-108`, 2805-2809                                      | the EXPORTS list gains the three; the RELEASE header names bottom 2                                                                                                                                                  | kernel (comments) |
| 8  | `header-map.vs:171` (after)                                       | the row `K2_MT_OFF` 924 (P4)                                                                                                                                                                                         | kernel            |
| 9  | `alloc.vs:3571-3582`                                              | `alloc_set_current_thread_id`: atomic store 1 at 924 when `tid ≥ 2`                                                                                                                                                  | kernel            |
| 10 | `eve_core.vs:2826-2844`                                           | `ec_arr_new`: +12 of the data block written 0                                                                                                                                                                        | kernel            |
| 11 | boot.vs boot-init (the switches' writer, `header-map.vs:161-164`) | 924 written 0 on every boot                                                                                                                                                                                          | port              |
| 12 | `program_runtime.vs:508-532`                                      | import `kernel/tally_unit_open []`, `tally_unit_tag []`, `tally_store_rel [:i32 :i32 :i32 :i32]`                                                                                                                     | port              |
| 13 | `program_runtime.vs:27389`                                        | `pm_unit_begin`: `kernel/tally_scope_open` → `kernel/tally_unit_open`                                                                                                                                                | port              |
| 14 | `program_runtime.vs:17115-17123`                                  | `acc_data_new`: +12 written 0                                                                                                                                                                                        | port              |
| 15 | `program_runtime.vs:25593-25594`                                  | `rt-acc-sized`: +12 written with `tally_unit_tag`                                                                                                                                                                    | port              |
| 16 | `program_runtime.vs:86066-86073`                                  | `strm_mk`: +12 written with `tally_unit_tag`                                                                                                                                                                         | port              |
| 17 | `program_runtime.vs:25260`                                        | `rt-acc-set`: `(pstore (acc_data b) (wasm/if (seqp b) 0 (wasm/i32-load (acc_data b) :offset 12)) <old> x)`; a SEQ view's "data" is an interior address (`seq_view` 23038-23044), so it passes 0 (`seqp` 23030-23034) | port              |
| 18 | `program_runtime.vs:86126`                                        | `rt-stream-set!`: `(pstore s (wasm/i32-load s :offset 12) <old> v)`                                                                                                                                                  | port              |
| 19 | `program_runtime.vs:25263-25277`                                  | `pstore`'s comment and body (§2.6)                                                                                                                                                                                   | port              |

The port gate for 12-19 is `scripts/dsl-port-gate program-runtime`. It checks the emitted WAT, assembled, exporting
every declared name (`dsl-port-gate:2-6`). The hand-WAT mirrors that `vs/CLAUDE.md:36-40` still tells an editor to
re-mirror were deleted (D10-39, `dsl-port-gate:4-6`).

## 3. The risk, and how the design excludes or bounds it (c)

### 3.1 What a naive unit-root release breaks

A release into the innermost unit's root on every store frees old at the unit's end. Four readers hold old with no
count across that end:

| reader                                               | shape                                                                                                                                                                                                                                                                                                                                                                                                | naive result                    | design                                                                                                                              |
| ---------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| **main**, outside the unit                           | `(+ (aget a 0) @(future (bump! a)) (* 2.0 (aget a 0)))`, `a` main's. B1 is read before the unit, uncounted on the stack (§1), and freed at the future's end; the third argument can take its address (the reviewer's step 4, `plans-raw.json:328`)                                                                                                                                                   | 7.0 instead of 5.0              | `a`'s tag is 0 (made outside every unit), so bottom 1, today's release. `main_reader.vs` (1) is this shape with strings and a churn |
| **an outer unit's frame**                            | `t3_nested_unit.vs`: `a` made in an outer future, overwritten in a nested one, read by the outer `+`                                                                                                                                                                                                                                                                                                 | 7.0 once B1's address is reused | P3: the tag and the root are the outermost unit's, whose root outlives the nested unit and the outer frame                          |
| **another worker**                                   | `mesh_reader.vs`: the writer's unit frees "main-slot-0" while a reader on another worker still holds it. That reader has no count (a let takes no hold in a scoped frame, `jit_wasm.vs:9604-9609`) and no pin ("Compiled frames never pin", `plans-raw.json:328` step 3). The same reviewer: "a pmap worker that reads a slot while another thread overwrites it gets a stale but valid value today" | memory corruption               | P4: K2 is off while any worker exists                                                                                               |
| **a frame below the unit holding a run-level value** | a value with no count and no log is stored into a unit-made container and overwritten; the unit's toss frees it                                                                                                                                                                                                                                                                                      | use after free                  | P5: such a value is kept by the run at its store                                                                                    |

The "naive result" column is the reviewer's trace (`plans-raw.json:328`) and this design's reading: **inference**. No
naive build exists to run. T3 itself was "read from the source, not run" (`program_runtime.vs:25268`). Today's pair
answers every fixture correctly (§5).

### 3.2 Why the design's release is safe (single thread, by P4)

Take a frame F holding a value V uncounted when V is released with bottom 2. That means V left a slot of a container c
whose tag is the open outermost unit U's.

- **F runs inside U.** U's root keeps V until U's toss. F finishes before that.
- **F runs below U.** F was suspended for all of U, so it got V before U began. c was made inside U, so F never read V
  out of c; V was put into c during U. Before U, V was alive in one of four ways:
  - **V had a count from a holder H.** H's count outlives U unless H lets V go during U.
    - If H is a container with another tag (made before U, or untagged), its overwrite uses bottom 1 and the run keeps V.
    - If H is an atom or a volatile, a commit drops V plainly (`tally.vs:1537-1542`, 1583-1585). But F could only hold
      V by a deref, and a deref keeps V in F's scope (`kderef`, `program_runtime.vs:17603-17613`). **Inference:** no core
      read hands an atom's value out without that keep. §8 item 3.
  - **V was noted by an open log of a scope below U.** The release takes THE LOG'S HOLD branch (`tally.vs:2818-2819`):
    only the holder's count goes, and the log keeps V until its scope's toss, which is below U.
  - **V was kept by a scope below U,** by a deref (above) or by a callee's close (`tally.vs:2940-2947`). That scope
    outlives U.
  - **V had no count and no log.** P5 makes the run keep it at its store into c.
- **c's tag is not U's.** The release is bottom 1, today's.
- **Nested units inside U** share U's tag and root (P3). Sequential units get fresh serials, and the record resets at
  each toss (P1), so a container that outlives its unit never matches a later one.
- **A throw out of U** is caught below U. The catcher's close tosses U's scope and its root's keep block at the same
  moment today's unit scope dies on that path (`tally.vs:2833-2836`).

### 3.3 What is bounded, not excluded (residuals, for the reviewers)

- **Invisible frame stores** (`memory-model.md:219-222`). A frame written by an inline store with no store rule holds
  its value uncounted. If V is in such a frame and also in a tagged container, today the run keeps V at the container's
  overwrite; under K2 it dies at U's end. **Inference:**
  - the compiler, the one writer of such frames, "runs in no unit" (`memory-model.md:220-221`), so its containers are
    untagged;
  - program frames in UNI frames store through `leg:r.ss`, which counts (`program_runtime.vs:27475-27479`, 27482-27488).

  A program path that writes frames inside a unit without `r.ss` (wext / wmulti frames) is the open item. §8 item 2.
- **The +12 census.** The design trusts +12 of every builder data block and every `'strm'` block once items 10 and
  14-16 land. A reader of +12 on those blocks that §2.2's grep missed would read a tag. §8 item 1.
- **Saturation.** After 2^32 − 1 outermost units on one thread, no serial is issued and K2 is off for the rest of the
  run. No serial is ever reused, so a stale tag can never match.
- **Memory during U.** Each release costs U's keep chain one 4-B slot (`tally.vs:2710-2721`) and keeps the value until
  U's end. Today the value is kept for the run.

## 4. The failing command (d)

**The file:** `u2/k2/pstore_unit_release_test.vs`, 72 lines. It is two deftests of 100,000 `aset`s each:

- strings (`(str "pstore-unit-release-string-" i)`, :26);
- two-string vectors (:27);
- into ONE `object-array` of 100 slots, made by the store loop's own fn inside a future (:34-39, :47, :51), so its data
  block carries the unit's tag (P2).

There are no numbers, so K7's box table cannot keep anything here (brief :737-738).

**The measurements** are taken between top-level forms (:44-52), as `vs/test/vs/pmap_release_test.vs:21-22` reads them.

- Each store row is bounded against its control (:58-59, :68-69). The control makes the same values in the same kind of
  future and holds them only in a loop local (:30-31, :45, :49).
- So a retention the store rule does not cause, such as K1's first-push count (`u2/k1-coverage.md` §0), cannot move the
  test either way.
- After the unit, every slot must read its last value (:60-62, :70-72).

**Compiled once:** rc 0 in 6,709 ms, forms 0-49 V-validated and linked (`runs/pstore_unit_release_test.compile.log`). It
was not run under `vs test` (lane constraint).

**Red today, measured.** The same rows run as a program (`probe_today.vs`, `runs/probe_today.out`), which is not
`vs test`:

| row                   | live blocks after, minus before | store minus control | the test's bound | today   |
| --------------------- | ------------------------------- | ------------------- | ---------------- | ------- |
| strings, control      | +33                             |                     | < 1,000          | pass    |
| strings, store        | +100,022                        | **+99,989**         | < 2,000          | **red** |
| vectors, control      | +25                             |                     | < 1,000          | pass    |
| vectors, store        | +400,023                        | **+399,998**        | < 2,000          | **red** |
| last slots read right | `true true`                     |                     |                  | pass    |

**It can move.** Under K2 every superseded string or vector goes to U's root and is freed at U's toss: `tl_free_private`
drops each kept slot (`tally.vs:2902-2927`), and the toss's flush frees what reaches zero (`tally.vs:31-34`, 2891-2894).
The store rows then fall to the control's level plus the array and its 100 live values. **Inference** from §2; its
measurement is this test on U2.1's probe pair.

**The run at U2.1:** place the file as `vs/test/vs/pstore_unit_release_test.vs`, then `vs test pstore_unit_release`.
The brief's earlier draft used `b1/arm/sp.vs`, a top-level loop with no unit (brief :735-736). K2 cannot move that
loop, nor `aset_retention_test.vs`, whose store loop runs in no unit (`vs/test/vs/aset_retention_test.vs:16-31`; red at
`u1/relink/tests/aset_retention.log`). Both keep today's rule by design: no unit is open, so they fall back to the
run's scope.

## 5. The fixtures (e)

Each is a short program under `u2/k2/`, run once on today's pair. Receipts: `runs/receipts.txt`.

| fixture                   | what it pins                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | today (measured)                                                                    | under K2                                                                              |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| `t3_top.vs`               | **T3's program verbatim** (`plans-raw.json:328`; `PLANS.md:262-265`), `a` made at the top level: tag 0, bottom 1                                                                                                                                                                                                                                                                                                                                                                                                                                                                     | `5.0` (`runs/t3_top.out`)                                                           | `5.0`, unchanged path                                                                 |
| `t3_in_unit.vs`           | T3 inside a future, `a` made there: the K2 path, B1 released into U's root while `+` (inside U) holds it                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | `5.0`                                                                               | `5.0`: B1 lives until U's end                                                         |
| `t3_nested_unit.vs`       | `a` made in an outer future, `bump!` in a nested one, `+` in the outer: why P3 says outermost                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | `5.0`                                                                               | `5.0`; an innermost-unit release could read 7.0                                       |
| `main_reader.vs`          | **a reader on main.** (1) main holds its array across a future's unit that overwrites every slot, holds slot 0's old string uncounted across it (`str`'s first argument), churns 2,000 strings, reads it. (2) every slot after. (3) and (4): an array (strings, then vectors) made, overwritten and returned by the future, every slot read after                                                                                                                                                                                                                                    | `true true true true`                                                               | the same: (1) and (2) take bottom 1; (3) and (4) release only superseded values       |
| `mesh_reader.vs`          | **a reader on another worker under vs-mesh** (3 workers): it reads slot 0 while the writer's future is not yet done, holds it across the writer's unit end, churns, then reads every slot                                                                                                                                                                                                                                                                                                                                                                                            | `[true true true] :w true`, 3 runs out of 3 (overlap confirmed by the first `true`) | the same: P4 turns K2 off on the mesh                                                 |
| `second_caller_stream.vs` | **the second pstore caller**, `rt-stream-set!` at `program_runtime.vs:86123-86129`, its `pstore` at :86126 (`PLANS.md:265` named :86076-86077 on the older pair). `prog-h-read-line` reads the position p, stores the next one, then reads p again (`core.vs:11550`, 11557-11558): the T3 shape inside the core. Checks: (1) a StringReader made inside a future, 20,000 `read-line`s, every line checked; (2) a reader made by main, a line held uncounted across a future reading 100 lines from it; (3) the same with the reader made in an outer future and read in a nested one | `true true true`                                                                    | the same: (1) and (3) keep positions in the outermost unit's root; (2) takes bottom 1 |

The mesh fixture's commands are in its header, the ones `scripts/check-scaling:31-32, 39` uses: `vs compile` →
`wasm-threads/transform.py` → `term/hosts/wasmtime/vs-mesh --workers 3`.

The second caller's retention is not measured, by choice:

- a StringReader overwrites only positions, which are numbers; their boxes are K7's (brief :737-738), so a count of them
  cannot tell K2 apart;
- `*in*`'s chunk refills (`core.vs:11532-11541`) are a string release per 64 KB read, but they need piped standard
  input. **Inference:** a stdin probe would show them.

## 6. (f) Does `tl_keep_rel` need a new bottom? **Yes**: a kernel-source edit (tally.vs)

The reading behind it:

1. `tl_keep_rel` (`tally.vs:2829-2830`) has two arms. Bottom 0 is `tally_scope_keep`: the innermost scope only,
   materialized on demand (2628-2633). Every other bottom is `tl_keep_run`: the run.
2. No kernel export keeps a value by APPEND into a scope below the innermost. The candidates and why each fails:
   - `tally_scope_keep` and `tally_deref` keep into the innermost (2628-2633, 3051-3057).
   - `tally_keep_set` reaches a scope below the innermost (`tl_scope_at`, 2593-2608, 2785-2786), but REPLACES a fixed
     carry slot. The replaced value is dropped at once, which is T3's hazard in another form (2797-2802). It also traps
     past the keep block's capacity (2787; "j < 24", 2779-2780).
   - A side row holds one value per block (49-51).
3. The kernel has no unit to keep into. `pm_unit_begin` opens a plain scope (`program_runtime.vs:27389`). Scopes are
   depths (2440-2442) and frames carry no unit mark (2454-2471). `tl_scope_at` traps on a depth below the innermost
   that is not materialized (2606-2607).

So the release into a unit's root needs three things, all in tally.vs: the unit's record at its open (P1), the reset
in the toss (P1), and bottom 2 in `tl_keep_rel` (P6). With them come P4's alloc.vs and header-map.vs rows and P2's
eve_core.vs store. They ride U2.1's one kernel rebuild (brief §4 U2.1, "landing α, kernel"). The program_runtime.vs
edits are port edits (`vs/CLAUDE.md:36-38`).

## 7. Cost, and where it is measured

- **Per store** into a sized builder or stream:
  - one load of +12 and `seqp`'s few loads in `rt-acc-set` (`program_runtime.vs:23030-23034`);
  - when the tag matches, one atomic load of 924 and P5's sample of `new`;
  - pstore makes ONE kernel call (`tally_store_rel`) where it made two (`tally_store`, `tally_release`);
  - the bottom-2 keep is `tl_keep_in` (a hold and a slot write, 2669-2721) where it was `tl_keep_run` (a hold and a
    flag CAS, 2655-2665).

  The net per store is **unknown until measured**. The measurement: `probe_today.vs`'s store rows timed on U2.1's probe
  pair against this pair's.
- **Per outermost unit:** one serial. The materialization is already paid (**inference**, §2.1).
- **Per sized builder or stream made:** one kernel call (`tally_unit_tag`). Every other builder gets one plain store.
- **At U's end:** one drop per released value, as the keep chain is freed.
- **1BRC: 0.** K2 is off on the mesh (P4), and its 1BRC effect was about 0 before (`PLANS.md:504`). No scoreboard cell
  waits on it (brief :756-757).

## 8. For the two skeptics: the claims to attack

1. **No reader of +12 on a builder data block or a `'strm'` block, other than the tag's two readers (§2.7 rows 17, 18).**
   Run the full census: every `:offset 12` load and `(wasm/+ x 12)` in program_runtime.vs and eve_core.vs, and every
   module that reads a `'vec '` FORM, each one classified.
2. **No program path writes, inside a unit, a frame with an inline store and no `r.ss`** (§3.3). If one exists, that
   frame must count what it stores, or its containers must stay untagged.
3. **Every core read that hands out a counted value from a place a commit can drop (atom, volatile, transient) keeps it
   in the reader's scope** (§3.2, H as atom), as `kderef` does (`program_runtime.vs:17603-17613`).
4. **`tl_keep_in` into a frame below the top is sound.**
   - A frame's 20 bytes are its own: the stack top moves to f + 20 at the push, `tally.vs:2468`, `tl_frame_slot`
     2475-2490.
   - The 2468 comment reads "at +16 the next frame's push overwrites this frame's inline keep slot"; this design reads
     it as the 16-B layout that D7-34 replaced.
   - The precedent is `tally_keep_set`'s keep into a frame below the top (2785-2786).
5. **The gate's ordering.** Boot writes 924 as 0 before any worker exists (`header-map.vs:161-164`). If a worker's
   setter could run before main's boot-init, the cell would be cleared under it.
6. **The deviation from the brief** (outermost, the tag, the gate, P5): sound and necessary, or is one of them avoidable?
7. **K1 (`u2/k1-coverage.md` §4) is independent.** K1's port edit moves `acc_append`'s `tally_store` ahead of the slot
   write. K2 touches `acc_data_new`'s +12 and pstore. `tally_store_rel` calls `tally_store` unchanged, so K1's guard
   rigs (`kernel_direct_tally.py` T1-T9, `lazy_carrier_custody_long_test`) cover it.

## 9. Readings (this session)

- **The brief:** §3 K2 730-757 (the red 732-733; the first draft 734-739; "bottom 2" 740-741; the risk 742-743; the four
  products 744-755; the exit rule 756-757).
- **The U2.0 list and result:** `u2/U2.0-CHANGES.md:30`, :32. `u2/U2.0-RESULT.md` (no K2 row yet).
- **K1:** `u2/k1-coverage.md` §0 (lines 10-35), §4 (103-135).
- **b1:**
  - `vs/bench/runs-2026-11-05/b1/ANALYSIS.md:64-72` (O4 located);
  - `b1/PLANS.md:261-266` (T3 rejected, the second caller at :265), 485-497 (one reviewer only; bottom 2 at :497),
    501-504 (operator question 4);
  - `b1/plans-raw.json:328` (T3's program and trace), :338 (missed option 2: the outermost unit).
- **tally.vs:**
  - the header: 26-54 (the run's scope 47-48; side rows 49-51), exports 82-108;
  - flags 190-200; per-thread globals 240-244;
  - `tally_commit` 1537-1542; `tally_store` 1544-1586 (U4 1558-1579; "the flag names no log" 1565-1566; K6 1580-1582;
    counted 1583-1586);
  - the value forms `tl_value_form` 748-766; `tl_edges`' `'vec '` arm 970-973;
  - `tl_log_note` 2003-2024 (quiet and manual 2007-2010; materialization 2011-2012);
  - `tl_keep_block` 2408-2428 (the +12 marker 2421-2422);
  - THE LAZY SCOPE 2430-2442; `tl_scope_mat_cur` 2444-2447; the frame 2449-2471 (stack top 2468);
    `tl_frame_slot` 2473-2490;
  - `tally_thread_release` 2533-2586; `tl_scope_at` 2593-2608; `tally_scope_keep` 2628-2633;
    `tl_keep_skip` 2635-2648;
  - `tl_keep_run` 2650-2665; `tl_keep_in` 2667-2721; `tl_keep_in_owned` 2723-2772;
  - `tally_keep_set` 2774-2803; RELEASE 2805-2826; `tl_keep_rel` 2828-2830;
  - the toss 2832-2896; `tl_free_private` 2898-2927; the close 2940-3049; `tally_deref` 3051-3057.
- **program_runtime.vs:**
  - imports 508-532; `mkblk` 5732-5739;
  - the acc section 17080-17100 (`arr_kind` 17094-17100), `acc_data_new` 17113-17123, `acc_handle` 17124-17135,
    `acc_data_copy` 17136-17149, `acc_append` 17150-17161, `accnew` 17176-17177;
  - `kderef` 17603-17613; `seqp` 23030-23034; `seq_view` 23038-23044;
  - `rt-acc-set` 25246-25262; `pstore` 25263-25277; `rt-acc-sized` 25593-25594;
  - the units 27380-27429; the binding and scope legs 27457-27488;
  - the streams 86042-86129 (`strm_mk` 86066-86073; `rt-stream-std` 86101-86120; `rt-stream-set!` 86125-86129).
  - Acc constructor sites: 1004-1006, 17140, 17157, 17167, 17177, 17191, 17194, 17217, 23042, 25594, 85644.
- **core.vs:**
  - `prog--aset--3` 9843-9848; `prog-h-arr-sized` 19355, `prog-h-coll-mkarr` 9799, `prog--object-array--1`
    19388;
  - the units: `task-run!` 10440-10448, form end 10382-10391, `prog-h-future-spawn` 20088-20103;
  - `realized?` 11447-11455; streams 11495-11580.
- **Other kernel sources:**
  - `eve_core.vs:2822-2844` (`ec_arr_new`);
  - `retire.vs:758-769` (`rt_form_n`);
  - `runtime.vs:3349-3361` (`runtime_box_i32`);
  - `alloc.vs:134`, 144-148, 293, 3455-3474, 3571-3593;
  - `header-map.vs:141-175`.
- **jit_wasm.vs:** 9573-9609 (binding holds; none in a scoped frame 9604-9609); 9663-9682 (the scope per form); 16512-16558
  (argument holds; numeric callee 16556-16558); 16605-16628 (none in a scoped frame 16612-16614).
- **Docs:**
  - `vs/docs/memory-model.md:146-248` (release at a raw holder 203-205; the run's scope 211-215; invisible frame stores
    219-222; the builder initialises every field 242-248);
  - `vs/docs/contention-domains.md:162-209`;
  - `vs/CLAUDE.md:9-23`, 36-43;
  - `vs/scripts/dsl-port-gate:1-30`; `vs/scripts/check-scaling:1-45`.
- **Tests:** `vs/test/vs/aset_retention_test.vs:1-43`; `vs/test/vs/pmap_release_test.vs:1-53`; `vs/src/vs/macros.vs:3296-3304`
  (a deftest is top-level `do`, in no unit).
