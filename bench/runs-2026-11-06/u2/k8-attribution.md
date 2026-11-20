# K8 attribution: the fn-value call, by allocation and by time (U2.0 product 4-K8)

Written 2026-11-07 (ET). Pair 3261508d85821993 (`vs/src/vs/kernel/wasm/valuescript.wasm`), wasmtime 45.0.1. Brief: §3 K8
(`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md:851-863`). Every number below is a row of the three
`.out` files in `u2/k8/`; "read" means read in `program_runtime.vs` / `closures.vs` this session; "unknown" names its probe.

Files: `k8/fnval_lap.vs` + `.out` (final: the loop shapes, small and big, 1,000 and 1,000,000 calls, twice at 1,000),
`k8/fnval_lap.run1.vs` + `.run1.out` (the first draft, kept: its `afn-multi-arity` row is a LOCAL multi-arity `fn`, see
finding 3), `k8/fnval_nested_lap.vs` + `.out` (the discriminator: nested loops with counters < 1,000). Three
compile-and-run cycles in all, each seconds; no build, no suite.

## 0. The red does not reproduce as stated: the call path allocates 0 B

Lap vectors are `[16 allocs, 16 frees]` per class; class 3 is the 32-B block (a box, or an `acc` handle), class 4 64 B,
class 5 128 B, class 7 576 B (`m/block-sizes`). Per-call numbers divide the lap by the call count.

| shape (1,000,000 calls through a parameter fn value `f`) | args / result | ns per call | B per call | classes per call |
|---|---|---|---|---|
| `nest-base` (no call) | small | 1 | 0.0 | none |
| `+` as a value, A | `(f (bit-and i 63) 1)`: all in the small-int table (< 4096) | **261** | **0.13** | none (1,007 c5 per 10^6: the outer loop's, 1 per 1,000 calls) |
| local `(fn [a x] (+ a x))`, A | same | **221** | 0.13 | none |
| capturing fn, A | same | 276 | 0.13 | none |
| defn passed as a value, A | same | 226 | 0.13 | none |
| multi-arity DEFN passed as a value (the `'afn '`), A | same | 223 | 0.13 | none |
| `+` as a value, C | `(f 3000000000 (bit-and i 63))`: result past i32 | 1,751 | 96.13 | 3.0 c3 |
| local fn, C | same | 1,994 | 96.13 | 3.0 c3 |
| capturing fn (3-arg `+`), C | same | 2,448 | 128.13 | 4.0 c3 |
| defn as a value, C | same | 1,887 | 96.13 | 3.0 c3 |
| multi-arity defn, C | same | 1,823 | 96.13 | 3.0 c3 |

(`fnval_nested_lap.out`, SIZE 1000000 block. The n = 10,000 block repeats these within 10%.) With every argument and the
result in the small-int table, the call through a fn value takes 221-276 ns and allocates nothing: no argument pack, no frame,
no closure environment, for `+` as a value, a local closure, a capturing closure, a defn as a value and a multi-arity
defn (the `'afn '`). Every allocation of the red is a 32-B block of class 3 and each is a box of a value, below.

The red's own shape, `xf_bench2` `loop-fnval` (`(f acc (inc i))`, `f` = `+`, even `i` only), re-run here: 856 ns and
47.87 B per iteration at 10^6 (`fnval_lap.out`, `loop-fnval(+,even-only,n/2 calls)`; U2.0-RESULT.md §2 (b) read 734 ns and
48 B on the same pair), which is 1,712 ns and 95.7 B per CALL, 3.0 class-3 blocks per call (1,495,847 allocs for 500,000
calls). The 224 B of the brief's Red [M] is not on this pair.

## 1. The table: each allocation on the call path (allocation, where, bytes, removed?)

"Removed?" asks the brief's rule (`:858-861`): remove every allocation that is not a box of a result past the small-int table.

| # | allocation | where (file:line, read) | size class, bytes | on the measured path? | removed by the brief's fix |
|---|---|---|---|---|---|
| 1 | the call itself: `leg_W2` → `clo-is` → `clo_invoke2` → `call-indirect d2t` | `program_runtime.vs:24080-24085`, `closures.vs:556-561` | none (reads the cid, one indirect call) | yes, 0 B (rows A) | nothing to remove |
| 2 | `pcall2` / `fobj_call` for a non-closure value | `program_runtime.vs:19107-19110`, `:22584-22627` | none for var, constantly, `'afn '` (`afn_pick` walks the arity list, `:22387-22407`, no pack) | not reached by `+`/closures (clo-is first); the `'afn '` row measures 223 ns, 0 B | nothing to remove |
| 3 | the arg pack of a rest-param fn: `accnew` (a 64-B data block of capacity 10, `acc_data_new` `:17115-17123`, plus a 32-B handle, `acc_handle` `:17125-17137`) per call, then `seq_from` for the rest (`:23051`) | `vfn_acc` `program_runtime.vs:22332-22385`, `fobj_call` `:22589-22596` (accnew at :22591, accpush per arg), `vfn_acc` `:22349` (accnew for the rest) | c4 64 B + c3 32 B + the seq | NOT on the measured rows (no row here is a `'vfn '`); `transduce-fn`'s +3 µs (U2.0-RESULT §2 (b)) is this one | the one pack the brief's step protocol must avoid (U2.0-RESULT §2 (b)); not a K8 row |
| 4 | the packed vector of a 4-8-param lifted closure: `pak_new` = `mkblk` (24 + 4n B) | `program_runtime.vs:1739`, `:5732-5739`, used `vfn_acc :22368-22376` | n/a at two args | no | n/a |
| 5 | **result box**: the callee's i32 sum above 4095 is boxed by `cbox_i32` (memo miss: `runtime_box_i32`), an i64 sum by the runtime's box | `program_runtime.vs:18147-18175` (table below 4096 at `:18177`) | c3, 32 B | yes: the `big` shape at n = 1,000 (acc < 2^31, args < 1000) shows exactly 916 class-3 allocs per 1,000 calls = 0.92 per call (`fnval_lap.out`, `plus-as-value/big n=1000`) | **kept** (a box of a result past the table: the one the bar allows) |
| 6 | **argument box**, `(inc i)` past 4095 | same | c3, 32 B | yes, by difference: 3.0 per call at 10^6 minus the result box minus the counter box (rows 5 and 7); not isolated by its own lap | removable only by a raw-arg calling convention (see §3); NOT a call-path edit |
| 7 | **loop counter box**: in the `small` shape (`(f (bit-and i 63) 1)`, one loop) from i >= ~4,090 on a class-3 block per iteration (995,910 allocs per 10^6, `fnval_lap.out` `plus-as-value/small n=1000000`) and none in the nested shape where i < 1,000 (0.13 B) | the loop's recur, not the call | c3, 32 B | yes; why a loop around a fn-value call boxes its counter while the inline loop does not (`base-small`: 0.0 B) is **unknown**: probe = emit the call-small defn's wat (`vs-wasm-leg --cli compile` + `wasm-tools print`/wasm2wat) and read the recur's local types | not a call-path allocation either; K8's done bar counts it |
| 8 | third box in shape C (`(f 3000000000 ..)`): C shows 3.0 per call, the literal i64 arg (1) and the result (1) leave one more | unknown | c3, 32 B | yes (C rows) | **unknown**: probe = `(f lit-small ..)` with a callee `(fn [a x] bigconst)` returning a def'd i64 box (no result alloc), same lap |

Not on K8's red but measured by the same laps, and large (all at 10^6 calls, `fnval_lap.out` unless noted):

| shape | ns per call | B per call | what the lap names |
|---|---|---|---|
| `(apply f [a b])`, local f | 2,114-2,444 | 1,152-1,184 | 2.0 class-7 (576 B) per call, nothing in c3/c4/c5. `papply` (`program_runtime.vs:20062-20100`) takes a 2-element coll straight to `pcall2` with `seqat`, so by reading it allocates nothing itself; the two 576-B blocks are the `[a b]` VECTOR LITERAL the shape builds each call. Read, not lapped alone (probe: `(loop … (vector a b))` lap) |
| local multi-arity `(fn ([a] a) ([a x] (+ a x)))` (run1 `afn-multi-arity`; final `local-multi-arity-fn/small`) | 7,141 (small), 8,422 (big) | 3,552 | 5.0 class-5 (128 B) plus 5.0 class-7 (576 B) per call, the multi-arity DEFN passed as a value costing 223 ns and 0 B. So a LOCAL multi-arity `fn` is NOT the `'afn '` of U2.0-RESULT §2 (b) and takes some other lowering; which one is **unknown** (probe: compile a defn holding `(fn ([a] a) ([a x] ..))` and read the wat; `analyzer.vs:8063` names make-arity-fn as the lowering of a multi-arity DEFN passed as a value only) |

## 2. The time bar, with its basis

The brief demands: the measured time minus the removed parts, each measured (`:862-863`).

- **Measured now**, `loop-fnval` at 10^6: 856 ns per iteration, 1,712 ns per call (this run); 734 ns per iteration in U2.0-RESULT.
- **The removed parts under the brief's fix (call-path allocations: pack, frame, env): 0 B and 0 ns**, measured: the call path
  of these fn values allocates nothing (§0, rows A). The measured time minus removed parts is the measured time.
- **The floor of the call itself**, no allocation, no box: 206-286 ns per call across five fn kinds (`fnval_lap.out`, `/small` at
  n = 1,000: 206-286; `fnval_nested_lap.out`, A at 10^6: 221-276; at 10^4: 219-285). What inside those ~220 ns is removable is **unknown**; probe: a
  guest profile of `call-small` at 10^6 (wasmtime `--profile=guest`), or the instruction count of one call.
- **The cost of the values, measured only as differences that mix the box with the number path**: the `big` shape at
  n = 1,000 (one result box, i32 range) 1,005-1,044 ns against 206-286 for the all-small shape; the C shape at 10^6 (three
  boxes, i64) 1,751 against 261. That is 780-800 ns for one result box and about 497 ns per box over three, so a box's price is
  NOT constant here and these deltas include the numeric path past the small table. The time of a box alone is **unknown**;
  probe: the callee returns a def'd large box (no result alloc) beside the callee that adds, same lap.
- **A time bar cannot be written from this attribution** without a lever the brief did not name: the removable allocations are
  value boxes (rows 5-7) and the measured time of them is entangled with the number path. What the data allows saying: with
  the arguments and result in the table the call is 221-276 ns and 0 B; with 3 boxes it is 1,712 ns; the bar for
  "one result box at most" lies between those and is **unknown** until the probe above separates the box from the number path.

## 3. What this means for U2.1-CHANGES.md (K8), stated as the measured gap

- K8's done bar, `loop-fnval` at <= 32 B per call, is **3.0 boxes (95.7 B) per call now at 10^6** (47.87 B per iteration, half the
  iterations calling). Of the three boxes, one (the result) is the allowance; one is the argument `(inc i)`, one the loop
  counter. **The brief's named fix (removing the pack, frame and env in `fobj_call` / `clo-invoke2` / `afn_pick`) removes
  none of them**: those functions allocate nothing on this path (rows 1, 2). Gap to the bar: 64 B per call, 0 closed by the named edit.
- The levers that WOULD close it are outside the call path: (a) the loop's counter staying raw across a fn-value call
  (row 7: its cause is unknown, first probe: the wat of the loop), (b) the argument passed without a box (a raw-i32 entry beside
  `clo-invoke2`; a calling-convention change, not a pack removal).
- The only allocations of this class that the brief's fix does hit are the `'vfn '` pack (row 3), which no K8 row exercises
  (`transduce-fn`'s +3 µs, U2.0-RESULT §2 (b), does), and two outside K8: the local multi-arity `fn` (3,552 B and 7.1 µs per call
  where the multi-arity defn costs 0 B) and `apply` with a literal vector (the vector, 1,152 B).
