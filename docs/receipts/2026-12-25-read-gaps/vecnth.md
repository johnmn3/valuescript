# vec-nth: `(nth v (rem i 1000))`, a 1,000-element vector

All instruction counts: `/dev/shm/gap/bin/proto.sh vecnth` (callgrind, exact). Breakdown: `bin/tree.py <cg file> F_ROW_2fclo_2d0_7e179 22000`.

## Result

| build | insns/op | how measured |
| --- | --- | --- |
| today | 381 | base |
| **delivered (kernel + site + emitter)** | **241** (-37 %) | `proto.sh vecnth`, ANSWERS AGREE |
| target | about 180 | missed by 61 |

| part | before | after | whose |
| --- | --- | --- | --- |
| the door (`rt-nth-door`) | 212 | 112 | mine |
| `box_i32` of the index | 37 | 0 | mine (the index was already a raw long) |
| `r_esc` (scope close) | 70 | 70 | shared, record-field agent |
| `r_eso` (scope open) | 5 | 5 | shared |
| the closure itself | 58 | 55 | compiler: `rem`, the loop, the result's unbox (about 22) |

Mine: 249 -> 112. Shared: 75, unchanged. Every other row is within 0.3 % in instructions; geomean of 18: 0.975.

Each piece alone (same command, on variants under `/dev/shm/gap/vecnth/var/`):

| variant | insns/op |
| --- | --- |
| kernel and constant-atomic pieces, sites as today | 304 |
| all but the constant-atomic emitter piece | 258 |
| all (delivered) | 241 |
| all, and the page-magic test dropped (NOT delivered, see below) | 232 |

Time, `bin/time.sh`, medians in ns, on a box shared with the other agents (load 4 to 5), so absolute values run high:

| run | base | delivered | with the lazy scope (last section) |
| --- | --- | --- | --- |
| 6 rounds | 18.1 | 11.1 (-38 %) | 8.4 (-53 %) |
| 8 rounds | 19.0 | 12.3 (-35 %) | 8.3 (-56 %) |

The JVM's 9 to 12 was measured elsewhere, not beside these runs.
**One row timed slower both times: map-assoc, 11.2 -> 14.7 and 11.3 -> 16.2.** It runs the same 179
instructions and calls no function I changed (checked by comparing each function in its call tree), and base itself jumps between 11
and 15.5 from run to run. I suspect code placement in the linked file but did not prove it. Time this row again on the real build.
Other rows moved both ways between the two runs.

## What was recomputed, and what changed

1. **The index was boxed by the site and unboxed by the door.** The rung holds it as a raw long. New row
   `rt-nth-ix(v, raw i32)`; the site passes the long, or -1 ("no door") when it does not fit an i32. The miss arm already
   boxes the long again itself, so it is unchanged. Same pattern as the existing `rt-str2-door-l`.
2. **One range test a slot instead of two or four.** `p - 65536 <=u top - 2304 - 65536` covers low and high. The old walk
   tested the pointer once with the slot and once more as a node.
3. **The slot's CID was loaded, tested for zero, then compared.** It is now compared first (every slot of a vector built in
   pages carries a page CID); the zero-CID case, a raw element, is asked only after that fails.
4. **`ix - tail start` is gone.** The tail starts at a multiple of 32, so `ix & 31` is the same index.
5. **SHA table (180) and list region (176) are one aligned i64 atomic load**, `<=u 1`. Those five entry loads are now four.
6. **Atomics at a constant address** (17 insns): `aea` checks bounds and alignment on each. Below the memory's initial size
   (263 pages here; a wasm memory never shrinks) both checks are constant.

There is no sliced or compact leaf: every node is a strict radix node (relaxed nodes are gone; `subvec` builds strict ones).

## Why it is correct

- Every slot still checks the page magic and all 16 CID bytes of its own region before the block is used, in the same order.
  Nothing is remembered between calls or between slots. No count, pin, epoch or atomic update is touched.
- Taken: keyed slab off (480 = 0), no page table (148), no SHA table (180), no list region (176 <= 1), no tier policy (164), a
  kernel VEC, 0 <= index < count, each slot either page-CID-checked or a nonzero raw element.
- Falls through to the code that is there today: everything else. Encryption flag on, a list region (then `$vnth_fast`, which
  asks `region_in_foreign_run` a slot as before), nil element, element by SHA, page gone or reused, index negative or past the
  end (same throw), index past i32, a boxed double or bigint index, any other receiver (nil, number, map, list, string).

**Edge-case test** (`/dev/shm/gap/vecnth/test/run.sh`, not in `changed/`): old and new door, site and `$vnth_fast` called side by
side inside the board's own process: 1,117,872 comparisons, 0 different; 25 sizes from 0 to 1,100,000 (tail and level
boundaries), 4 element kinds (boxed, raw, nil, mixed with doubles), 20 receivers, indices from INT64_MIN to INT64_MAX, a list region present, a
foreign region, a changed page magic and CID, each header word set. 6,306 pairs of thrown exceptions printed the same. Two
fresh NIL blocks count as equal (51,681 cases: the old door also makes a new one each call). Control: with one address in the new
walk deliberately wrong the test reports 2,781 differences.
Not tested: a true multi-thread writer race. The board ran with 4 workers; the argument there is the unchanged check order.

## Where it goes

| piece | file | needs |
| --- | --- | --- |
| `$pm_nth_ix`, `$nth_ix_g` (new, appended), `$pm_nth_door`, `$vnth_fast` | `src/vs/kernel/wasm/program_runtime.vs` | kernel rebuild, one new row in the roster |
| `w5-nth-ix?`, `w5-emit-nth-ix`, an arm in `w5-emit-uni-call` | `src/vs/jit_wasm.vs` | corpus change |
| the twin `d-emit-nth-ix` and its arm in `d-emit-uni-call` | `src/vs/wasm/backend.vs` | corpus change |
| constant-address atomics | `ModC.java`, `aea` in `PRELUDE` | emitter only; also speeds other fast entries that read the header words (not measured) |

U2 (`docs/type-system/U2-unboxing.md`) types calls to `defn`s, not kernel rows, so this does not duplicate it: it uses the
rung's own type answer (`w5-rung-mt` = long).
`kernel.vs` has the DSL and a sketch of the compiler arm. NOT COMPILED. In `changed/`, `module.n.program.61.c` and
`..._29.83.c` are the kernel; the other 16 files only change call sites (188 of 210; in the rest the index is no raw long local).

## Effect on other rows

None in instructions; for time see map-assoc above. Any `nth` or `v[i]` read through the door gains. After a list region exists the read goes through one more
call (`$nth_ix_g`); that path is tested for answers, not priced.

## What is left, and the way under 180

- **The iteration scope: 75.** Prototype, NOT in `changed/`: open the scope only in the two cold arms (the door's miss and the
  element that is no long), close it only if opened. `proto.sh vecnth/lazy`: **162 insns/op, ANSWERS AGREE**, geomean 0.954.
  The hot path allocates and holds nothing, so the scope has nothing to free. This is a hand edit of one closure, not a compiler
  rule. The rule has to prove that the read value is used only as a number in that iteration and that the vector is held outside
  it, and it sits beside THE READ FLOOR and THE LAZY MARK. It changes when a scope opens, so **John has to see it**, and it
  overlaps the record-field agent's work on `r_esc`. One-closure edit: `/dev/shm/gap/vecnth/lazy/c/module.n._28no_2dns_29.18.c`.
- **The page-magic test: 9.** Reading `eve.vs` and `alloc.vs` suggests the CID compare implies it once the entry words are clear.
  It is a guard, so I left it in. John's decision.
- **The result's unbox: about 22** in the closure: the element's tag is tested twice. The type lane's (guard test plus unbox).
- The rest of the door: 3 slots (tail or root, node, element) x about 17, 2 level steps x 9, entry about 34, 4 pushes and pops.
