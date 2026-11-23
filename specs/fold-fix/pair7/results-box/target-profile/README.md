# vanilla_target at m5/1w: what it takes to get under 113 ns/row (box, 2026-11-15 6:20–6:45 PM ET, pair 6K)

Box load1 was 2.6–7.5 throughout (a mint and link were running alongside). Treat every number as indicative; each one repeated within about 10%. All answers hash to cfast (m5 3499125e, v500k 0dbaefdd).

Budget: 113 ns/row × 5,000,000 rows = **565 ms wall** at 1 worker.

## Where vanilla_target's 1.50 s goes (vt6k, chunk 250000, 20 chunks)

| phase           | ms      | ns/row  | what it is                                                                  |
| --------------- | ------- | ------- | --------------------------------------------------------------------------- |
| host startup    | ~95     | 19      | vs-mesh + wasmtime-py instantiate, empty program (e0) 89–106 ms             |
| slurp           | 410–507 | 82–101  | fd_read of 68.5 MB into the shared-memory leaf (program_runtime $slurp0_in) |
| split           | 152–158 | 31      | skip-lines__t: one byte loop over every byte, about 2.0–2.3 ns/B            |
| fold, 20 chunks | 678–756 | 136–151 | fold-rows__t plus per-chunk table-map, merge-stats and pmap                 |
| fold, 1 chunk   | 427–447 | 85–89   | same code with chunk-lines 5,000,000                                        |
| format          | 40–45   | 8       | sort and str of 407 entries                                                 |

## Decomposition (probes in this directory)

- **slurp (mb1, rd.py).** Two slurps in a row each take about 420–466 ms, so this is not first touch of the program. A bare module that only fd_reads the 68.5 MB file into SHARED wasm memory takes 241 ms cold and 70 ms warm. Private memory takes 100 ms cold and 76 ms warm. A plain host read into a bytearray takes 66 ms. m5 is pure ASCII, so six_class takes its 8-byte fast path and builds no index table. alloc is memory.grow with no fill. The cost is WASI fd_read into shared memory (the host copy, plus page faults on the shared mapping) and the rest of the slurp path.
- **byte-loop floor (mb1).** Per iteration: newline-count loop 2.0 ns/B; u8 xor loop 1.27 ns/B; i64 xor loop 0.22 ns/B (1.8 ns per 8 bytes). Every `inc` / `+` in these long frames is overflow-checked (xor/and/lt_s branch plus a trap block per add, visible in the wasm-objdump of skip-lines__t). The loop cost is per iteration, not per byte, so SWAR over i64 words is roughly 8× cheaper per byte.
- **fold-rows__t itself (mb1).** The whole 5M rows in one window take 388 ms = 77.7 ns/row = 5.7 ns/B.
- **per-chunk overhead (mb2).** Per chunk: table-map__t 9 ms (407 names, 22 µs per entry), merge-stats of two 407-maps 15 ms (37 µs per entry), merge-stats({}, m) 7.8 ms. Chunk sweep at 1w: 1 chunk 427–447, 2 chunks 461, 5 chunks 472, 10 chunks 520, 20 chunks 687–756, 50 chunks 1,133 ms.
- **runtime op costs (mb3, 200k iterations each, ns/op including a ~456 ns generic loop iteration):** empty loop 456; [i i i 1] 2,124; get from a 407-entry string-keyed map 3,061; get with int key 4,548; get with keyword key 4,283; nth 1,210; hash of a string 2,540; assoc on a persistent 407-map 30,665 (string key) / 23,168 (int key); assoc! on a transient 5,682; subs 840; str/index-of 673; parse-long 606. **A generic core call costs hundreds of ns to µs.** This is also vanilla_main's own 1w gap: about 15 such calls per row ≈ van6k's 5.4 µs/row fold.

## What it takes (target under 565 ms at 1w)

| item               | today              | needed                                                  | how                                                                                                                                                                                                                                                                                                           |
| ------------------ | ------------------ | ------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| startup            | ~95                | ~95 (fixed by the host)                                 | none on the compiler side                                                                                                                                                                                                                                                                                     |
| format             | ~40                | ~40                                                     | none                                                                                                                                                                                                                                                                                                          |
| slurp              | 410–507            | **≤ ~40**                                               | zero-copy: the host maps the file's pages into the leaf's payload range (page-aligned payload; a host import, MAP_FIXED/MAP_POPULATE over the shared linear memory). Failing that, fd_read into pre-touched pages gets about 70 ms at best.                                                                   |
| split              | 152–158            | **0**                                                   | cut chunks at byte offsets nb·i/k and step to the next `\n`: O(chunks), not O(bytes). The answer is identical because merge-stats is order-insensitive over disjoint row sets.                                                                                                                                |
| per-chunk overhead | 14–24 ms per chunk | **< 1 ms**                                              | merge in the window domain: add the slot fields of chunk tables into one table, and build the {name [min sum max count]} map ONCE at the end (407 entries, ~25 ms at today's op costs). No per-chunk table-map/merge-stats.                                                                                   |
| fold bytes         | 388 (77.7 ns/row)  | **≤ ~200 (≤ 40 ns/row)**                                | (a) unchecked arithmetic where the loop bound proves the range (q < hi ≤ 2^31), which drops the checked-add trap branch in every inc; (b) SWAR scanning of `;` and `\n` 8 bytes at a time (the i64 loop is 0.22 ns/B), or the rt-scan16 rung, for the name scan; (c) the hash folded into the same word pass. |
| **total**          | **1,503**          | **≈ 95 + 40 + 40 + 0 + ~25 + 200 ≈ 400 ms ≈ 80 ns/row** |                                                                                                                                                                                                                                                                                                               |

Without the zero-copy slurp (best case 70 ms warm, 240 ms cold into shared memory), the total is about 430–600 ms (86–120 ns/row): borderline. **The zero-copy slurp and the window-domain merge are as necessary as the byte fold.** Matching vanilla_target as written (301 ns/row) does not pass Bar 1.

## The runtime finding underneath both programs

A ~456 ns generic loop iteration and µs-scale core map/vector ops (assoc 23–31 µs on a 407-map) are a separate producer from any compiler lever. They are what vanilla_main pays per row, and they make the target's per-chunk materialization cost about 14–24 ms. This needs its own investigation (the cost of the generic call path), outside the ROW / HINTS / SCAN / LOOPCALL levers.
