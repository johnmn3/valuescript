# P2 — reads without a guard a read: step 1 (no build)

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
