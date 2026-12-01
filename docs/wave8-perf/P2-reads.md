# P2 — reads without a guard a read: step 1 (no build)

> **P2b — THE VECTOR DOOR, the build's change list (frozen before the harvest; 2026-11-30 ~6:30 PM ET).** One harvest, one
> link. Expected rows, one worker, v a parameter of 1,000 longs: `(reduce + 0 v)` ~2,200 → **≤ 30 ns** and 0 allocations an
> element; `(reduce + 0 (map inc v))` ~1,500 → **≤ 30 ns** and 0 (P2's checked hand shape: 23.1–23.7). No fuse_rows or
> dispatch_rows row slower.
>
> **CORRECTION (leads, measured in the session):** at ONE worker C9's slice plan is ONE slice (`(count
> (prog-h-fold-slices-of nil (vec (range 100000))))` = 1 on dev image 4b9f043e, available processors 1), and
> `prog-h-c9-site-s` answers `(rerun)` for fewer than two slices — so a one-worker C9 site runs its REDO, the written
> `(reduce + 0 b--vs-c9)`, never its slice form. My step-1 table said the slice form runs at one worker; that was wrong, and
> so was the reading that P2's REDO-through-F1 edit aimed at code that does not run. It aimed at the right code and moved
> nothing for a reason now read from source: it walked REDO with top "c9", so F1 minted an arm-1 helper for the symbol source
> and `f6-c9-redo-f1` then kept REDO as written. At W workers each slice is `(split coll k)`'s subvec (`rt-vslice`).
>
> 1. macros.vs `-f1-arm2`: the door (P2, kept) + THE DOOR'S DEOPT MODE under a new compile-time flag `f1-c9-deopt` — a
>    step-less, flag-less `clojure.core/+` site whose element is not a door INT32 or whose sum leaves ±2^62 answers
>    `(vs.core/prog-h-fold-deopt!)`, C9's own deopt. `-f1-arm2-loop` unchanged. Mapcat exclusion (7ca872c41d0) kept.
> 2. analyzer.vs `f1-view-site`: F through `f1-nored-f` (+ a `(declare f1-nored-f)`).
> 3. analyzer.vs C9: REDO of a stage-less reduce code (0-5) walked through F1 by `f6-c9-walk-f1` (top nil — no helper; sites
>    from 50000; `c9-inner` and `par-inner` held), with `c9-inner`, `f1-c9-stepless-f?` and `f1-site0`'s step-less arm
>    (P2's, re-applied); `f1-emit`'s `fused`: no F6 offer under `c9-inner` only (P2's `par-inner` gate dropped).
>    `f6-c9-slice-form` (now taking cx) code 1 (+) with no stages: `(if <s is a kernel vector> <F1's door in deopt mode>
>    <today's step>)` (`f6-c9-vec-test`). Codes 0 and 2-8 untouched. C9's go test, slice plan, engine call: untouched.
> 4. The trace switch: `VS_DOOR_TRACE=1` (macros.vs `f1-door-trace!`): one line per C9 site (code, rerun F1 / as written),
>    per C9 slice (code, door / step), per F1 indexed arm (door+deopt / door / long / plain).
> 5. test/vs/vector_door_test.vs: the let-bound bar sites (allocations < 50) and the rerun contract at one worker
>    (overflow throws, a 2^62-passing partial answers serially, Doubles round serially). long_loop_test unchanged.
>
> Dropped from P2's list: the `par-inner` half of the F6-offer gate (F6 is not inside PAR's closure).
>
> **RESULT (probe pair 243b587546a53af5, records of 128871375796 = branch on integration 4b7953317bd8; base = the tree's
> shipped pair 4ce95931 — integration added records but no relink; core 6f92f3d91cf88bc6; one worker; probes through
> `/home/user/bin/probe`; receipts `p2b-side-*.txt`, `p2b-bars-243b.txt`, `p2b-mfs-ab.txt`):**
>
> | bar, ns / allocations an element | base 4ce95931 (3 runs) | probe 243b5875 (6 runs, 2 sittings) | bar |
> | --- | --- | --- | --- |
> | `(reduce + 0 (map inc v))` | 1,518 / 1,487 / 1,517 · 1.64 | 31.4 / 33.4 / 30.7 · 30.7 / 30.8 / 30.6 · 0.006 | ≤ 30: **at it (+0.6–3)** |
> | `(reduce + 0 v)` | 1,918 / 1,612 / 2,146 · 1.65 | 40.7 / 48.0 / 41.0 · 45.2 / 41.1 / 40.0 · 0.015 | ≤ 30: **NOT MET, +10–18** |
>
> The step-less site's gap is the C9 site itself: every call runs `prog-h-c9-site-e` → `prog-h-c9-site-s` →
> `prog-h-fold-slices-of` (a `split`, a subvec of the whole vector, the slices vector) and only then the rerun — ~10 µs a
> call, 15 allocations a call, before the door loop runs. The mapped site (PAR, whose emitted go test is `available
> processors < 2` → its sequential arm) pays none of it and sits at the door's own cost. Closing it is C9's go test, outside
> this unit's fence: at one available processor the site should run REDO without building a slice plan — PAR's spelling.
> dispatch_rows (n 1000 / 4096): core-chain 1,447–1,666 → 27–33 · heavy-chain 1,450–1,937 → 27–35 · plain 1,591–2,311 →
> 30–46 · bit-and-chain 215–229 → 27–32. fuse_rows: no row slower (map-filter-sum read 16–17 against 14–15 in the loaded
> sitting; interleaved A/B at load 1.5–2.8: base 14.6 / 18.0 / 14.2, probe 13.6 / 14.5 / 13.7); faster: sum-map 13 → 2.2,
> closure-local 14 → 2.3, param-read 13 → 2.4, sequence-reduce 14.5 → 2.9, reduce-max 12.9 → 1.8, take-while 176 → 167.
>
> Let-bound twins (each call also builds `(vec (range 1000))`): 3,405–4,433 → 1,636–2,004 and 2,733–3,057 → 1,171–1,390.
> `let-plain` still allocates 1.34 an element against `let-map-inc`'s 0.265 (the same build): NOT explained here.
> vector_door_test under `vs test` (default worker count): 21/5 — the five reds are its allocation pins, answers all right.
> Printed (`vd_print`): `(sum v)` 1,772 allocations for 1,000 elements, `(sum-inc v)` 6 — with more than one available
> processor C9 splits the plain site into subvec slices, whose `f6-c9-vec-test` refuses (not a T_VEC root) and runs C9's
> checked step. The pins are ONE worker's; the W-slice door ([lo, hi) of the parent) is the follow-up the coordinator named.

Wave 8, unit P2 (`docs/wave8-perf/PLAN.md` on `perfc/wave8-scope`, mechanism M3). Branch `perfc/p2-raw-reads`, cut from
`3bfc095ecd414e0f658367a8ec2f037c592c676c`. Every line cite below is at that commit.

## The question

May a frame that HOLDS a value read that value's blocks by raw load with no guard? What exactly does the guard protect a
read from, and does a held, immutable value need it?

## What the guard is (read from source)

A guarded row is `pm_enter` → `try-table [[:catch f1gap …]]` over the kernel call → `pm_leave`, and on a catch
`pm_serve_g` and a retry (`src/vs/kernel/wasm/program_runtime.vs` `kk_vnth` 30314-30324; every `pg_*` row has the same
body, e.g. 30270-30280).

- `pm_enter` (30251-30255): takes an epoch pin (`retire_begin_read`) **only when the slab has a CID-to-region table**
  (`atomic-load 148`, PAGE_TABLE_ROOT_OFF), then ticks the working-set policy. `pm_tick` (30787-30801) is one load when no
  policy is installed (`policy_now` zero → return); with one, an atomic add and, one entry in 4,096, the policy itself.
- `pm_leave` (30260-30262): releases that pin, answers the row's value. It holds nothing.
- `f1gap` is thrown by the kernel's page fault (`eve.vs` `_page_fault` 3845-3863, from `eve_slot_child` 3879-3884 when
  `eve_slot_resolve` answers -1 — "the page the slot names is not resident", 3750-3752). `pm_serve` (30167-30204) then
  asks the installed tier for the page, adopts it (`eve_page_adopt_b64`) or registers a mapped region, and the row retries.

So the guard protects a read from exactly two things (the contract is spelled out at 30219-30249, "THE ROW'S PIN"):

1. **A page fault**: a slot inside the value names a block in a page this slab does not hold (a value adopted from a
   tier / a network atom / a page file, or a page the policy evicted). Without the guard the kernel's throw reaches the
   program as an unnamed trap, or — for a raw load that skipped `eve_slot_resolve` — the load reads whatever bytes the
   slot's INNER_OFFSET names in THIS slab, which are another slab's offsets (`eve_slot_resolve` 3760-3766, "reading it
   as this slab's would read the wrong memory"). That is the silent wrong read `docs/contention-domains.md` §2
   forbids ("It can never silently read wrong data", 61-63).
2. **Eviction + reuse during the row**: the policy (run at the guard's entry) or another thread may evict an ADOPTED
   region and a later fault may adopt into it; the pin keeps such a region from being reused until the row is over
   (30220-30231).

Neither is about mutation. A value's blocks are immutable (memory-model.md, model point 1, 44-47) and are freed only by
the tally when their count reaches zero (points 3-4, 51-62); a block a frame's value reaches is never freed under it,
because the frame holds the value (the binding-site hold, 30232-30245: `r.h` at a let / loop binding — `eve_region_bind`
when the value lies in an adopted page — released at the scope's end).

## The answer

**Yes, under three conditions — and for most of what P2 targets the guard is not what costs.**

A frame that holds a value may read that value's bytes by raw load with no guard when:

- (a) **The block read is in this slab's own allocator**, not in an adopted page. Such a block is never evicted (only an
  adopted or registered page is: 30227-30229), never faults, is immutable, and is kept alive by the frame's hold on the
  value (the tally). Nothing in the guard applies to it.
- (b) **The address came from a guarded door, and the door's answer is held** when it lies in an adopted page: the door
  resolves (and if need be serves) the page once, and the frame's binding hold (`r.h` → `eve_region_bind`) refuses that
  region's reuse for the binding's life — the mechanism every let binding already uses. The one known gap is the
  documented window between `pm_leave` and the binding's `r.h` on another thread (30246-30249, "one thread: none"); a
  door adds no new window, it is that window.
- (c) **The raw load never follows a slot unresolved.** A slot is resolved by `eve_slot_resolve` (page CID, foreign
  run, adopted page, by-content SHA: 3753-3790); a raw read may take a slot's INNER_OFFSET only where that resolution's
  local case holds — the region at INNER_OFFSET carries the slot's page-CID — and must fall back to the guarded door on
  anything else. CORRECTION (measured, `bench/perfc/p2_vec_layout.vs`, 2026-11-30): a LOCAL vector's slots carry their
  page-CID too (the words at slot +0..15 are nonzero), so the "CID zero" branch is not the local case; the per-slot
  check a leaf door must keep is the page-CID compare against the region, not a zero test.

**A raw primitive array (program_runtime.vs THE RAW ARRAY, 19715-19737) needs no guard at all**: its data block holds
i64 / f64 elements and no reference ("a data block that is no FORM and holds no reference"), it is made by this slab's
allocator and never adopted, and its handle is held by the frame. The emitter already reads it with no guard: THE RAW
READ, THE STORE STATEMENT and THE DOUBLE DOOR (`src/vs/jit_wasm.vs` 6043-6066) and `aget`'s inline arm (5879-5995) are
raw loads under a type / bounds test. **No `pm_enter` stands on any array path**; the array row `aget1`
(program_runtime.vs 12153-12172, export `rt-aget1` 29004) is not a guarded row.

## Re-derivation of M3 at this pin (phantom-defect rules 1-2)

The plan states M3 as "every kernel read runs inside the reader's guard … `aget` on a long-array 137 ns". Read at this
pin, the array half of that claim does not hold: there is no guard on the array path. What the array rows pay instead,
read from the emitter:

- `aget` on a **long** array in a typed loop: `w5-emit-raw-boxed-read` (jit_wasm.vs 6203-6230) takes kinds 2/3 (short,
  int) and 5/6 (float, double) only — `(w5-emit-raw-kind2 mb lw 2) (w5-emit-raw-kind2 mb lw 5)`, 6209 — because its
  long arm boxes through `box-i32` after `i32.wrap` (6219-6220), which would truncate a long. Kind 4 (long) falls to the
  row by name (6227-6229): `prog--aget--2` → `rt-aget1` → `aget1` → `acc_get`, which answers a fresh box (19732-19734),
  and the typed loop's `+` then reads a host value.
- `aset` on a long array with the index `(rem i 1000)`: THE STORE STATEMENT takes an index only of `w5-raw-ix-kind` > 0 —
  a literal or a local (6068-6085); `w5-aset?` only a rung local / literal / bit op (5907-5914). A `rem` (op 62, a
  division op that uses scratch s0, 6650-6652) is neither, so the statement is the whole `prog--aset--3` call
  (core.vs 10076-10081: `rt-acc?`, `rt-store!`, `rt-idx`, `prog-h-aset-coerce` → `rt-arr-kind`, `rt-acc-set`).

For the vector (`nth`), the guard does stand on the path (`k7nthv` 10494-10515 → `kk_vnth`), but it is cheap when no
tier and no page table exist (one atomic load at 30253, one load in `pm_tick` 30789-30790, a zero-cost `try_table`
entry). The read's work is `vec_nth_off` (`vec.vs` 316-327): the trie walk, then `eve_slot_child` → `eve_slot_resolve`
on the element's slot (region base, foreign-run record, page magic, page-CID compare: eve.vs 3753-3790), and a NIL block
allocated for a nil element (vec.vs 309-314). The measurements below separate these.

## Measured (hand gate, shipped pair f7a16406 at this pin)

Receipt `bench/perfc/runs-2026-11-30/p2-gate-shipped-1.txt` (probes `bench/perfc/p2_rows.clj`, `bench/perfc/p2_hand.vs`;
1 worker, n = 100,000, median of 5, load 2.3-3.7 with other agents' gates beside, serialized by `heavy`):

| row (typed loop over a 1,000-long long-array / vector)                  | ns / op |
| ----------------------------------------------------------------------- | ------: |
| the loop and `(rem i 1000)` alone (`rem-only`)                          |    12.3 |
| `aget`, index `(rem i 1000)` / let-bound / `(bit-and i 511)`            | 960 / 928 / 927 |
| `aset`, index `(rem i 1000)` inline (prim_rows' shape)                  |   2,301 |
| `aset`, index let-bound (`(let [j (rem i 1000)] (aset a j i))`)         |  **29.1** |
| `aset`, index `(bit-and i 511)`                                         |   1,979 |
| **hand shape** `aget`: base + length read once, bounds check, `mmap/i64` |  **17.9** |
| **hand shape** `aset`: the same, `mmap/i64!`                            |  **14.4** |
| `nth` on a vector, index `(rem i 1000)` / `(bit-and i 511)`            | 1,796 / 988 |

So, for arrays: **the cost is not a guard; it is two gaps in the emitter's existing raw-array arms**, and the shape that
closes them is 14-18 ns against a 12 ns loop floor (answers checked equal to the row arms). The index shape alone moves
`aset` from 2,301 to 29 ns today: a let-bound index already takes THE STORE STATEMENT. The prim_rows bar of ≤ 5 ns for
`aget-long` / `aset-long` sits under the floor of those rows as written: their own `(rem i 1000)` costs ~10 ns on this
pair (`rem-only` 12.3 against `long-add` 1.5) — a division-op cost that is not a read's.

## What the array change is (the emitter, no kernel change)

1. **THE LONG READ IN THE RUNG.** `aget` on a raw long array (kind 4) answers its i64 with no row: in a rung frame as a
   rung producer of class long (raw test, kind 4, bounds, one `i64.load` at data + 24 + 8i — the hand shape), its slow
   arm the row's answer held to a Long (`rt-long-of`, as THE FIELD READ IN THE RUNG's slow arm, jit_wasm.vs 6480-6505).
   The class must be static, so it needs the array local known long: a `^longs` parameter hint (today `num-param-conv`,
   analyzer.vs 2140-2144, converts `long` / `double` only) carried as a frame mask the way the guard mask is
   (jit_wasm.vs 3464-3472). In a boxed position the long arm boxes from the i64 (`w5-emit-box-local … 0xF2`), never
   through `i32.wrap` + `box-i32` (the reason kind 4 is excluded at 6209).
2. **ANY RUNG INDEX IN THE STORE STATEMENT.** An index that is a rung long expression (prim_rows' `(rem i 1000)`) is
   bound once before the value, as the let-bound row above already is. It cannot share the rung scratches s0-s2: the
   value's own checked ops use all three (`w5-emit-long-checked`, 5236-5241). So the binding is made where locals are
   made — the analyzer, rewriting `(aset L e v)` (L a local) to `(let [g e] (aset L g v))` — not in the emitter.
3. `vs.wasm.backend`'s DSL twins (`d-emit-aget`, `d-raw-*`, d-rung-field-slow's pattern) form for form, as every arm
   above has one.

None of this touches `tally.vs`, hamt sealing, the number representation or the kernel; it needs records for
`analyzer.vs`, `jit_wasm.vs`, `wasm/backend.vs` and one probe pair.

## The vector half (step 3) — the door is the work, and it needs frame locals

`nth`'s cost is not the guard either when no tier is installed (see above); it is the crossing into `k7nthv`, the trie
walk and `eve_slot_resolve` per element. A leaf door answers it: one guarded call `[leaf lo hi]` (vec.vs `vec_nth_slot`
207 ff. already computes the slot address), then per element the slot at leaf + VEC_NODE_CHILDREN_OFF + (i − lo) ·
EXTCID_CORE read raw **only on the resolver's proven-local case** — both CID words zero and INNER_OFFSET set, in a leaf the
door found outside any adopted page (eve.vs 3760-3766) — and the door again on anything else (condition (c) above). The
element is a block (vec.vs 298, invariant J), so the reader still unboxes it. Keeping `[leaf lo hi]` across iterations
needs three frame locals per cached read, and the frame's locals are a fixed layout (numbox, +1, s0-s2, guards, holds,
scopes: jit_wasm.vs 4676-4693, mirrored in jit/runtime_abi.vs and the DSL twin). That is a layout change, not an arm.

## Re-derivation of the plb2 premise

PLAN §3 P2: "all four plb2 programs are `aget`/`aset` loops … so this is most of the ×346 against node". At this pin the
four programs use `make-array` (an object array of boxed values — the builder arm, already inline) and `double-array`
(THE DOUBLE DOOR covers matmul's inner statement), take their size by `js/parseInt` (PLAN M6), and none uses a
long-array or a hint. Measured (receipt `bench/perfc/runs-2026-11-30/p2-matmul-shipped-1.txt`, one process a row, the
clock inside the box lock): matmul 300 − matmul 50 = 1.86 s over 26.9 M inner iterations, **≈ 69 ns an iteration** for
two `aget`s, one `aset` and a multiply-add on double arrays; node runs the whole n = 300 program in 0.07-0.10 s. So
matmul's inner statement pays no 135-150 ns guarded read, and its gap to node at that size is mostly the VS run's fixed
3.2-3.4 s compile and start (n = 50). Whatever P2 does to reads moves matmul by at most the 69 ns an iteration, and
the ×346 headline needs its own re-derivation at the plan's sizes (start cost versus loop cost) before any unit is
graded on it.

## The decision this needs

The plan's P2 rests on M3 ("every kernel read runs inside the reader's guard"); at this pin the guard is on no array
path, and on the vector path it costs two loads when no tier is installed. P2 as scoped is therefore two other pieces
of work: (1) the emitter's long-array arms (above: analyzer hint + rung arm + index binding + DSL twins, one probe pair,
expected `aget-long` ~930 → ~18 ns and `aset-long` ~2,300 → ~15 ns on this box against a 12 ns row floor), and (2) a
vector leaf door that needs a change to the frame's fixed local layout. Which of these wave 8 wants, and whether the
prim_rows bar should be restated against the rows' own 12 ns `rem` floor, is the perf seat's call.

## Built: THE ARRAY EDGE (2026-11-30, after the perf seat's go-ahead)

The emitter change (`jit_wasm.vs` THE ARRAY EDGE, `vs.wasm.backend` twins `d-guard-test-arr`, `d-rung-arr-aget`,
`d-arr-aset-stmt`); no kernel change. A parameter the body uses as an array of numbers — `(aget P i)` as an operand of a
numeric op, `(aset P i v)` of a numeric v — is tested ONCE at entry beside the long and string edges: a raw i64 array
(amask, env key -7046) or, when the frame holds a Double literal, a raw f64 array (dmask, -7047). In the rung body
`(aget P i)` with a long index is a rung long / Double: the index once into s0, one `i64.load` / `f64.load` under the
class word and the bounds; its slow arm the row through `rt-long-of` / `num-double`. `(aset P i v)` is one
`i64.store` / `f64.store` under class, kind and bounds; a computed index goes into s0 before the value, a held value
into its scratch. Any other argument kind fails the entry test and runs the boxed body (answers unchanged).

Probe pair `02ff96748fb8c8ef` (records of `1c8faa43d74`; harvest stale 0 · doubled 0, 18,772 definitions). Three
processes a side, through `/home/user/bin/probe`, one worker, n = 100,000 (`p2-sitting-shipped.txt`,
`p2-sitting-probe-02ff9674.txt`):

| row (prim_rows' shape)              | shipped f7a16406 (3 runs, median) | probe 02ff9674 (3 runs, median) | bar    |
| ----------------------------------- | --------------------------------: | ------------------------------: | ------ |
| `aget-rem` (= prim_rows `aget-long`) | 958 / 1,021 / 1,150 ns            | 14.8 / 14.9 / 15.4 ns           | ≤ 27 ✓ |
| `aset-rem` (= prim_rows `aset-long`) | 1,400 / 1,403 / 1,437 ns          | 13.9 / 14.1 / 14.2 ns           | ≤ 22 ✓ |
| loop floor `rem-only`                | 12.2 / 12.7 / 24.3 ns             | 12.4 / 12.5 / 12.9 ns           |        |

Allocations: the pin (`test/vs/p2_raw_array_test.vs`) holds each long / double row under 50 for 1,000-10,000 elements
(measured 1-5); every answer equals JVM Clojure 1.12's. `VS-TEST: files=1 pass=1 fail=0 walled=0`.

plb2 matmul (n = 300 − n = 50, compile and start subtracted): shipped 64-71 ns an inner iteration, probe ~63 (runs
674 / 1,700 / 2,005 ms over 26.9 M iterations; the first is noise) — UNCHANGED, as stated before the build: matmul's
arrays are let-bound rows of an object array, not parameters read as numbers. node: ~1.6 ns an iteration (35-63 ms).

NOT covered: an array bound by `let` (matmul's `ci`, `bk`) — the edge is a parameter test; a long value AND a computed
index in one store (one must be a local or literal); int / short arrays' stores (kind 4 only; reads cover kinds 2-4).
Unexplained, not pinned: an ad-hoc program (`pin_diag`) measured 5,906 allocations for `set-rem` after other rows ran;
in the pin and in isolation it is 1-5. Recorded, not chased.

## U5 (PLAN §0.1 @ 24ed98513008) — hand gates, no build

(a) A persistent vector read where the consumer wants a long (`p2-u5a-*`): a single-loop hand shape (the leaf found by
raw loads once per 32 elements, the INT32 element's payload read in place) runs `vec-reduce` at **5.7 ns** an element
against the row's 2,624 (same answer). A first hand shape with helper defns ran 452-527 ns: the cost was its own calls.
Omitted from the shape and owed by any door: the per-slot residency check (the slot's page-CID against the region at
INNER_OFFSET — measured: a LOCAL vector's slots carry their page-CID) and every element type but INT32.

(b) A non-escaping intermediate built flat (`p2-u5b-*`, n = 100,000; JVM n = 1,000,000): see the receipts. eve.flat-io's
VS `buf` (specs/eve-patches/flat_io.vs:149-199) is an atom-held byte buffer written one `buf-u8` call a byte, and
`tuple` / `col` are views over a chunk — not measured here (the namespace is not on a program's load path at this pin);
read from source, a fill pays a call per byte.

| U5(b) row, ns an element                | shipped f7a16406 | probe 02ff9674 | JVM 1.12 |
| --------------------------------------- | ---------------: | -------------: | -------: |
| `vec-conj` (persistent build)           | 11,933           | 1,506 (unattributed: the edge does not touch it) | 101 |
| flat fill of a long-array               | 15.1             | 12.0           | 0.89     |
| `(reduce + (mapv f xs))`                | 3,593            | 3,677          | 22.8     |
| the same into a flat long-array, summed | 1,863            | **26.9**       | 5.4      |
| flat sum                                | 728              | 16.1           | 0.94     |

So a non-escaping `mapv` built flat into its destination and read through the edge is ×137 faster than the persistent
build on this pair; the persistent build stays ×161 off the JVM. Building the flat form for a non-escaping `mapv` is the
next change (a rewrite whose destination is a raw array), not written here.

## THE VECTOR DOOR, step 1 (agent P2b, 2026-11-30 ~5:45 PM ET): the route as facts — no pair, no harvest

The route instrument (P2's `p2r-route`, the analyzer's own pass order — `auto-walk-analyze`, analyzer.vs 13345-13370) rerun
in THE SESSION on dev image `4b9f043e5a488b08` with each defn read by the reader (`vs.reader/read-string src nil`). Core's
`read-string` had answered a persistent list, which no pass reads (`form-list?` false) — the reason the first run showed
every pass answering its form unchanged. Receipts: `bench/perfc/runs-2026-11-30/p2b-route-facts.txt` (every pass's form in
full, default switches and `VS_F6=0`), `p2b-route-session-cmd.txt` (the command). The dev image's records are P2's tree with
the door in `-f1-arm2`, before e0eb26b1d74 (C9's rerun through F1) — so the REDO below is the form as written.

| defn (v a parameter / let-bound) | passes that change it | form that executes at one worker | door? |
| --- | --- | --- | --- |
| `a` `(reduce + 0 v)` | `agg-walk-top` (F5's walk → `f6-direct-top` → C9, code 1); F1, ZH, auto-walk leave it | C9's SLICE FORM: `(fn [s env] (clojure.core/reduce (fn [a x] (if (int? x) …±2^62 checks… (+ a x) … deopt)) 0 s))` called by `prog-h-c9-site-e`; REDO `(reduce + 0 b--vs-c9)` only on `:vs.fold/rerun` | no: a core `reduce` with a closure step, a call and a boxed number an element |
| `c` the same, v let-bound | identical | identical | no |
| `b` `(reduce + 0 (map inc v))` | `agg-walk-top` RE-SPELLS it via `f6-c9-eduction-form` to `(reduce + 0 (clojure.core/eduction (clojure.core/map inc) v))`; then `f1-walk-top` (site through `f1-view-site`) → `par-emit` | PAR's sequential arm `(par__q1)` (go test fails: one core, or count ≤ 4095), whose body is F1's arm 2: `(loop [i 0 acc 0] … (clojure.core/nth s i) … (+ acc y) (if (reduced? a) …))` | NO — F is the unqualified `+` |
| `d` the same, v let-bound | identical | identical | NO |
| `b` with `VS_F6=0` | no C9 (no re-spell); `f1-walk-top` (site through `f1-site0`, F qualified by `f1-nored-f`) → `par-emit` | PAR's `(par__q1)`: F1's arm 2 WITH the door (`vr__f1 … vlf/vls/vle`, `clojure.core/+`, no `reduced?` test) | yes |

**Why the mapped site never got the door:** `f1-view-site` (analyzer.vs, the `(reduce F INIT (eduction XF… X))` reader)
builds its site with `(form-nth f 1)` — F as written — where `f1-site0`'s two reduce arms pass F through `f1-nored-f`. So
`-f1-arm2`'s `long?` (`-f1-nored?`, which needs `clojure.core/+`) is false on every eduction-spelled site, and under F6 C9
re-spells every mapped reduce into exactly that shape. Verified in the session: `f1-view-site` redefined with
`(f1-nored-f (form-nth f 1) locals ns)` and `b` rerouted — F1's arm 2 then carries the door (9 `vr__f1`), `clojure.core/+`
and no `reduced?` test (receipt, last block). This is P2's "unchecked lead", confirmed, and it explains the F6-on / F6-off
gap (1,450–1,700 against 773 ns) without the F6 offer: there is no F6 product inside PAR's arm in either walk.

**Why the step-less site never got the door:** the code that runs is C9's slice form for code 1 (`+`, the `:else` step of
`f6-c9-slice-form`) — a `clojure.core/reduce` over the slice with a checked closure step. F1 does not lower that reduce
(its step is a fn literal, not a core reducer symbol), and the REDO F1 was taught to walk (e0eb26b1d74) runs only after a
deopt. So P2's three routing edits could not move the bar: none of them touches the form that executes.

**Step 2 — stopped, per the brief.** Both executing forms sit outside the fence as written:
1. Mapped site: the fix is ONE argument in `f1-view-site` (F through `f1-nored-f`, as `f1-site0` does) — not in the fence.
   (`-f1-arm2`, which is, cannot qualify F itself: it cannot see whether `+` is shadowed.)
2. Step-less site: the form is `f6-c9-slice-form`'s code-1 step (the fence names code 0). Making it the door needs the
   slice body to be F1's loop over the slice: e.g. under `c9-inner`, the slice body spelled `(reduce clojure.core/+ 0 s)` and
   walked through F1 (the step-less F1 site already exists under `c9-inner`), keeping C9's deopt contract — a non-long
   element or an accumulator past ±2^62 must still answer `:vs.fold/rerun`'s path, which F1's long loop does not do today
   (its `+` throws on i64 overflow and hands a non-int to the boxed loop). How a slice reaches the fn (`prog-h-c9-site-s`'s
   slice plan: a subvector, or an index range of the seed) decides whether the door reads `[lo, hi)` of the parent vector.
