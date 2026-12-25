# record-field, `(:a r)`, and the cost every read row shares

Counts are `/dev/shm/gap/bin/proto.sh <dir>` (callgrind, exact), answers agreeing in every run. ns: `time.sh 6 base recfield/s recfield`,
one run, a box with load 3 to 4.

## Result

| row | base | shared part alone (`recfield/s`) | everything (`recfield`) | ns base / shared / all |
| --- | --- | --- | --- | --- |
| **record-field** | 407 | 305 (-25 %) | **116 (-71 %)** | 22.4 / 19.5 / **9.4** |
| kw-lookup | 539 | 437 (-19 %) | 405 (-25 %) | 32.4 / 24.5 / 23.9 |
| map-get-int | 942 | 820 (-13 %) | 773 (-18 %) | 95.2 / 92.9 / 91.3 |
| vec-nth | 381 | 290 (-24 %) | 290 (-24 %) | 19.0 / 14.3 / 14.1 |
| multimethod | 1,180 | 1,077 (-9 %) | 1,066 (-10 %) | 74.9 / 70.6 / 69.4 |
| geomean of 18 | 1 | 0.950 | 0.859 | |

Target 110 missed by 6; 200 is met. The JVM's 5.4 ns median is not reached (9.4 here), its 5 to 10 range is.
Rest of the board, instructions. Shared alone: vec-assoc -8 %, vec-conj +10 %, char-scan +5 %, aget-long +4 %, the others within 2 %.
Everything: stored-record -13 %, stored-map2 -13 %, stored-vec2 -15 %, vec-assoc -15 %, str-concat -7 %, char-scan +5 % and
aget-long +4 % (one instruction each).
**Some rows timed slower on (nearly) the same instructions**: map-assoc +24 %, vec-reduce +16 %, list-walk +12 %, vec-seq-walk +11 %.
The vec-nth agent saw the same on map-assoc. Cause not found (code placement is a guess): time them again on the real build.

| record-field part | before | after |
| --- | --- | --- |
| door (`rt-get-door`, `rt_rec_kw_get`, slot) | 234 | 68 |
| `r_esc` + `r_eso` + `box_nil` | 124 | 0 calls: in the 48 below, or not run |
| the closure | 49 | 48 |

## What changed

1. **Scope open and close, in line (emitter).** The turn's scope, on this path, never owns anything: the close only sets the
   depth back. The kernel already answers that case first (THE EMPTY CLOSE); the cost was reaching it. The site now asks: value
   below 65536, scope never materialized (SDEPTH < d <= DEPTH), no floor chain, no read mark at d or deeper. Then the depth write,
   which is all the kernel would do. Anything else calls the kernel.
2. **box_i32 (0..4095, the constant table) and box_nil, in line (emitter).** Same table, same tests, else the call.
3. **An INT32 box is asked first where a value is read as a long (compiler).** 56 sites; same answer, order of tests only.
4. **The field memo (kernel). FOR JOHN: something is remembered.** (shape, keyword) -> the field's offset, in the per-thread table the
   protocol and method caches use. Not by call site, not by text. It holds no block and needs no count: shapes live for the
   run and only a keyword already permanent is noted, so neither address is ever reused. Both words are compared on every read. The
   value's slot is still checked in full (page magic, 16 CID bytes, foreign run asked first).
5. **`rt-get-door2`, no not-found argument (kernel + compiler).** nil's block is made only on a miss. With 6, it is the 32 and 47 that kw-lookup and map-get-int gain over the shared part; not split further.
6. **Constant globals as literals (emitter).** 582 of the 13,701 wasm globals are immutable constants, loaded at run time today.
   Alone (`proto.sh recfield/g`): geomean 0.961; stored rows -11 to -14 %, str-concat -7 %, vec-assoc -7 %. No behaviour in it.

**Falls through to today's code:** encryption on, page table, tier policy, a foreign region, a field that is nil by a zero slot, int32 /
int64 / double / boolean fields, a keyword not permanent, a first read or an evicted entry, a non-keyword key, a deftype, a missing key.
A field holding nil's block is now answered at once; core's long path (`prog-h-struct-get`) answers the same nil.

**Test** (`changed/test/run.sh`): old and new door side by side in the board's process, 80 random shapes, 160 records revisited in random
order, odd keys and receivers, every type; the close compared with the kernel's over random states; boxes -50..8999.
**452,303 calls, 0 wrong.** Four broken variants are each caught (1,320 to 29,113 wrong). A first version of this test missed two of them
and was fixed. NOT run: the header words nonzero (480, 148, 164, 176 were all 0), so those branches are argued only; other threads
writing; `vs test`.

## The late scope (the vec-nth agent's finding)

**The rule.** An open only adds 1 to this thread's depth. That depth is read by: a logged allocation, a keep, a read mark, a release into the
read floor, a carry slot, a nested scope, a close that passes a block up. Call anything that may do one of these "not silent". Opening
immediately before the first operation that is not silent leaves every one of them seeing the same state as an early open, so what is
held, freed and counted is the same, at the same moments. If a turn runs none, the skipped pair would have held nothing, freed nothing,
counted nothing. No other thread reads this state. A throw needs care: a handler must not close a scope that was not opened.

**Does it change a memory guarantee?** Placed by that rule, no, by this argument. **The hand edit does not follow the rule.** It opens after
the door returns, and the door's own slow path (`nth_ix_g`) boxes the index: past 4,095 that allocates, and the block is logged to the
OUTER scope, so it lives until the loop ends, not the turn. A loop over nil elements past index 4,095 would grow. Read from the
code, not run. So its 162 is not a safe figure as it stands.

**Can it be general?** In the compiler, yes: beside `w5-sc-open?` / `w5-emit-sc-open-for` (jit_wasm.vs) and `d-sc-open` (backend.vs), with an
"opened yet" handle and a list of silent rows. It also needs each door split into a hit that cannot allocate and a slow
part. ModC.java could only do it with a whole-module proof that a callee is silent; every door fails that, since its slow part is
inside it. Not proposed there.

**Worth.** vec-nth, the agent's own code: 241 as delivered, **184 with my in-line close** (`proto.sh recfield/v1`), 162 with its late open.
record-field: 116, and 105 with a late open placed by the rule (`proto.sh recfield/z`, hit split out). So 11 to 22 instructions beyond the
in-line close. I keep mine, and leave the late open **out of every headline number**: it changes when a scope opens, John's to decide.

## Where it goes

| part | source | needs |
| --- | --- | --- |
| 1, 2 | ModC.java `copiesInto` / `copies`: let program files copy a few small kernel functions; tally.vs `tally_scope_close` split so its first arm is small (`kernel.vs`) | emitter + kernel |
| 3 | jit_wasm.vs `w5-emit-lng-of` / long test, backend.vs `d-lng-of`, `d-long-test` | corpus |
| 4 | program_runtime.vs `rt_rec_kw_get` (one line), `pm_get_door`, `rec_note` | kernel |
| 5 | program_runtime.vs new row; analyzer.vs `gd-get-form`; core.vs `prog--get--2` | kernel + corpus |
| 6 | ModC.java, GLOBAL_GET of an immutable constant | emitter only |

The prototype writes 1 and 2 by name in C; the emitter version was not built. **Cost:** a user file's C compile goes from about 0.10 to
0.16 to 0.20 s of cpu (two files tried), and the shared object from 21.4 to 22.7 MB. Weigh that against the first-run rule.

## What is left in record-field (116)

Door 68, read off the disassembly by eye, so approximate: header words 10, bounds and record tests 15, memo 13, slot and page check 20. Closure 48: loop,
two scope halves (about 16), unbox, add. A header word that says "plain slab" would save roughly 8 a read (an estimate); it changes the
kernel's setters, so John's.

`changed/`: the three files that matter, the generators (`tools/`), the test, the late-open variant. All 591 generated files: `/dev/shm/gap/recfield/c`.
