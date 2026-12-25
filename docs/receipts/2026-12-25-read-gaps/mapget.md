# map-get-int: `(get m (rem i 1000))`

Times: 2026-12-25, about 12:18 PM ET, box shared (load 3 to 4). Instructions: `/dev/shm/gap/bin/proto.sh mapget/<v>`
(clang 18). Time: `/dev/shm/gap/bin/time.sh 6 base mapget/a mapget/c mapget/d`, run once.

## Result

| variant | what it adds | instr/op | ns/op | needs |
|---|---|---|---|---|
| base | | 942 | 94.6 | |
| a | the integer read as its own kernel function, key still boxed | 654 (-31 %) | 65.1 (noisy column, see below) | kernel rebuild |
| b | a + three emitter idioms | 542 (-42 %) | not timed | + ModC.java |
| c | b + the site passes the raw long, no key box | 453 (-52 %) | 41.1 (-57 %) | + analyzer and backend (corpus) |
| d | c + the not-found nil is made only on a miss | **399 (-58 %)** | **30.0 (-68 %)** | as c |

Target 400: met by d only. The JVM's 23 ns (jvm/2.txt, 3.txt: 23.3, 23.2) is not reached: 30.0 is 1.3 times it.
In the time.sh run column a was slow on every row (+20 to +60 % on rows a does not touch, record-field +20 %), so a's
65 ns is an upper reading, not a measure; c and d moved untouched rows by -16 to +7 %.

Idioms, one at a time (variants k0, k1, d0, d1 in /dev/shm/gap/mapget):
- high product word as one `mul`: 654 -> 616. The engine's own compiler already does this from the plain source
  (checked on the C with cc-wasm-boot, clang 22), so a kernel-only change should give about **616** in the shipped build.
- header words (atomic loads at constant addresses) without the bounds check: 616 -> 598.
- hardware popcount: 598 -> 542; under the raw key 455 -> 399. So **without popcnt, d is 455**.

d, split (`tree.py`, callgrind): mine 325 = read 270 + closure 55; shared 74 = r_esc 70, r_eso 5. In base: mine about
780 (door and walk 718, closure 63), shared 162. d's last 54 (453 -> 399) is box_nil, which is also the record-field
agent's item: do not count it twice. Without it my row is 453.

## Where the 942 went

- get_open itself 440; the key's hash and its writing to the scratch 233 (`U_5266`, a full XXH3-128 through memory).
- The key is boxed at the site, unboxed in the door, written to scratch as text (0 and the double, 9 bytes), hashed, and
  read back from the scratch to compare. The box is not needed: the site holds a raw long.
- Each level: the page test in up to seven separate compares, two bitmaps, a software popcount (about 17 instructions,
  4.65 of them a get). Average here: 1.66 child levels, 2.75 entries walked past in the leaf.
- The leaf compares the stored 16-byte hash and then the key's bytes; the first says nothing the second does not.

Cache and branches (valgrind `--cache-sim --branch-sim`; `perf` has no counters on this box), per op, base:
278 loads, **4.81 first-level data misses**, 0.00 last-level misses, 118 conditional branches, **3.19 mispredicts**.
- Misses: the entry walk's length words 1.3, the key's box 1.0 (a fresh box each time), the leaf's entry 0.8, the node
  header 0.6, slots 0.6, the stored hash 0.3.
- Mispredicts: "is this slot the value yet" 1.0, node or leaf 0.7, end of the entry walk 0.4 + 0.8 (shares of three gets).
- After (c): 3.35 misses and 1.90 mispredicts in the read. The key-box and stored-hash misses and the value-loop
  mispredict are gone. The entry walk also waited on each length to find the next; it now guesses the stride.

## What changed and why it is the same answer

`get_long(c, v, nf)`, v a raw i64 (`kernel.vs`, `changed/src/getint.h`):
1. Header words 480, 148, 164 or-ed into one test; 176 and 180 read as one aligned i64 (same atomic loads).
2. The hash computed in registers, only the eight digest bytes the walk uses. Same function, same bits.
3. One range compare a slot covers "in the slab, not near its end, no list region". Magic and CID are still compared.
4. Entry walk: an entry whose two lengths are 9 and 64 is 81 bytes, checked on every entry, never assumed.
5. Key compare: 13 bytes in two loads. No stored-hash compare.
6. Site (c, d): raw long, `nf` 0 for the two-argument get, whose nil is made on a miss.

No count, pin, epoch, atomic update, layout or allocation rule changes; nothing is remembered at the call site. The
key scratch is no longer written by an integer get, so a keyword memo in it survives. Reads stay lock-free and forced.

**Goes to the old body, unchanged (`get_door_g`):** encryption on; a page or SHA table; a tier policy past 65535; a long
past i32; doubles and every other key; nil, set, sorted map, typed map, vector, any other receiver; no key scratch yet;
a read Bloom; a collision bucket; more than 12 levels; a slot in a foreign region or whose page does not carry its CID;
a zero value slot (nil, by-SHA); a node in the memory's last 2,304 bytes. Records keep their arm.

## Checks

- Every proto.sh run of the kept variants: ANSWERS AGREE.
- `changed/src/selftest.c`, a throwaway build (never part of the change): the old door kept beside the new one, 161,582
  compares, 10,224 hits, **0 differ** (`changed/selftest.pass.txt`). Maps of ints and of mixed keys (strings, keywords,
  doubles, -0.0, NaN, booleans, nil, longs past i32, strings holding a number entry's own bytes) built by random assoc
  and dissoc; nil and false values; both not-found forms; typed maps, sorted map and set, vector, other
  receivers (text, keyword, number), nil, raw words; read Bloom on; a list region; a foreign region (all three throw on the same 319 of 319 keys).
- The test can fail: with the key's second word compare removed it reports 6,548 differences.
- **By reading only, not run:** encryption on, a page or SHA table, a tier policy, a collision bucket, other threads
  writing at the same time. The first four leave before any map byte or at the bucket's tag; the last rests on the walk
  reading the same immutable blocks under the caller's existing pin as get_open does.
- Records were not in the self-test; the board's record-field row (407 -> 404) is the only check of that arm.
- `kernel.vs` is a hand transcription, never compiled. Its parentheses balance; that is all that was checked.

## Where it belongs

- `src/vs/kernel/wasm/program_runtime.vs`: `get_long` appended, `pm_get_door` (95732) changed, a new row
  `rt-get-long-door`. **Kernel rebuild.** `get_open`'s integer arm (97310) is then dead and can go.
- `src/vs/analyzer.vs` `gd-get-form` (about 5105): emit the new row when the key is a known long; effect and class tables
  near 8885, 9027, 9666, 32309, 32428. `src/vs/jit_wasm.vs` and `src/vs/wasm/backend.vs`: a raw i64 argument, as aget's
  index has. **Corpus change.** Whether an exported vs.core row may take an i64 is not checked.
- `ModC.java`: `aea` / `atomic()` for constant addresses inside the initial memory (memory never shrinks), and I32_POPCNT
  behind a cpuid flag with the software count as fallback, so no CPU floor. **Emitter only**, helps other kernel code.
  The perf-rows README dropped popcnt for its CPU floor and an effect under 1 %; here it is 56 instructions.

## Other rows (proto.sh, d against base)

kw-lookup 539 -> 549 (+2 %): the door tests the key's kind and `get_open` tests it again. record-field 407 -> 404,
multimethod 1180 -> 1180, the rest within 0.2 %. Geometric mean of the 18 rows 0.954.
**Where the kw-lookup agent's work meets this:** `pm_get_door`. It picks by key kind, `get_long` for integers and
`get_open` for keywords. With `get_open` keyword-only its repeated tests go and the +10 should too (not measured).
The page test, the popcount and constant-address idioms, and the entry walk apply to theirs as well.

## What is left

d's 325: about 28 entry and spills, 35 to 40 the entry tests, 33 the hash, 30 a node level (2.66 levels), 30 the entry
walk, 12 the key compare, 20 the value slot, 55 the closure. The walk of variable-size entries and the 16-byte page name
in every slot are the stored layout, which stays. The shared 74 is the record-field agent's.
