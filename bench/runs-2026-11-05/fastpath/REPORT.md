# 1BRC fast path: what VSv1 and the VSv2 hand-tuned bench do right, and how to automate it

*Research report, 2026-11-06. Read-only: nothing was edited, committed or built. All times are ET.*

*"Measured here" means run on 2026-11-05 between 8:14 and 8:22 PM ET. The box had 4 vCPUs (Intel Xeon @ 2.10 GHz), 15 GB of memory, Node v24.22.1, wasmtime 45.0.1, gcc 13.3 and VSv2 pair `6dfaae213161917f` (`run-v500k.log:1`, `run2.log:1`).*

*Run counts and warm-ups (`run.sh`, `run2.sh`):*
- *The C, JS, VSv1 (`a7d939d1`, `a6141930`) and VSv2 hand-tuned rows are each the median of 3 runs.*
- *Only the VSv2 hand-tuned and VSv1 rows had a warm-up run first. The C and JS rows had none.*
- *The `b6295207` rows and both VSv2 vanilla rows are single runs (n=1).*

*Every output was checked against cfast. Logs are in `/home/user/b1work/fastpath/summary.txt` and `marginal.txt`, outside the repo.*

---

## 1. Summary

**Same data, same box (measured here).** Wall time includes start-up. "Per row" comes from `marginal.txt`. It is the extra wall time per row going from 500k to 5M rows, or from 1k to 5M rows, which takes start-up out.

| Program | 500k, 1 worker | 500k, 4 workers | 5M, 1 worker | 5M, 4 workers | Per row, 1 worker / 4 workers | Output |
|---|---|---|---|---|---|---|
| C, `cfast.c` (gcc -O3) | 11 ms | 11 ms | 85 ms | 33 ms | ~16 ns / ~5 ns | the reference |
| **VSv2 hand-tuned** `bench_mmap.vs` (see §3, defect 1) | 201 ms | 200 ms | 449 ms | 281 ms | ~55 ns / ~18–19 ns (the worker's own timer: 220–249 ms per 5M rows = 44–50 ns, `m5/v2-mmap-1w-*.out`) | byte-identical |
| JS `parallel_fast.js` (plain Node, VSv1-era bench folder) | 181 ms | 214 ms | 376 ms | 266 ms | ~43–47 ns / ~12–14 ns | correct; double rounding |
| JS `jsref.mjs` (repo reference) | — | 231 ms | — | 390 ms | — | byte-identical |
| **VSv1 fastest correct**: `a7d939d1` `bench_parallel.vlj` (table is an array of small JS arrays) | 2,109 ms | 2,787 ms | 4,862 ms | 4,060 ms | ~605–612 ns / ~230–283 ns | correct; double rounding |
| VSv1 `a6141930` `bench_parallel_slab.vlj` (deftype struct array) | 2,070 ms | 2,868 ms | 5,555 ms | 4,960 ms | ~727–774 ns / ~382–465 ns | correct; double rounding |
| VSv1 `a6141930` `bench_parallel.vlj` (heap version, same commit) | 2,251 ms | 3,143 ms | 6,206 ms | 5,345 ms | ~833–879 ns / ~384–489 ns | correct; double rounding |
| VSv1 `b6295207` (the "100M rows in 2.0 s" commit), n=1 | — | 1,377 ms | — | 1,553 ms | — | **prints `{}`: no rows processed** |
| **VSv2 vanilla** `vanilla_1brc.vs`, default / best setting, n=1 each | 27,885 / 27,274 ms | — | — | — | ~55 µs (wall time ÷ rows, start-up included; not a marginal figure) | byte-identical |
| VSv2 vanilla, Unit 1 run (`u1m/RESULT.md`, 2026-11-05 7:12–7:38 PM ET, median of 3) | 33.23 s with everything on; 27.39 s with batched flush + key-draw skip + wasmtime inlining (`-C inlining=y`) | — | — | — | — | byte-identical |

Notes on the vanilla rows:
- Today's two vanilla runs used `/v500k.txt` at 8:17–8:18 PM ET (`run2.log`). `summary.txt` files them under its `v1k` heading, but the command line in `run2.sh` shows 500k.
- The "best" run used the same three switches as u1m's best setting (`run2.sh`).
- **Unexplained discrepancy:** today's default run (27.9 s, n=1) and u1m's default median (33.23 s, n=3) used the same `u1m/v.wasm` and pair, yet differ by 5.3 s. The cause is not known. One difference is that `run2.sh` passes `-W max-wasm-stack=67108864`. Whether that matters is not tested.

**What we were doing right.**
- VSv1's fast benches were hand-written in what this report calls the **fast shape**:
  - a byte loop over a Node Buffer;
  - integer tenths and an FNV hash;
  - a 4,096-slot open-addressing table probed on (hash, length), with no name compare. In `a7d939d1` the table is an array of 4,096 small JS arrays, each `(make-array 0 999999 -999999 0 0 nil)` with the name in slot 5 (`a7d939d1:valscript/bench/1brc/bench_parallel.vlj:6-12`). In `a6141930` it is a `deftype` struct array;
  - names turned into strings with `.toString` only on first sight;
  - one byte range per worker, each with a private table. Results cross threads as `js/Array` tuples and are merged into a `js/Map` on main, ~407 entries (`a6141930:…/bench_parallel_slab.vlj:17, 53, 68-72, 94-109`). So this was not pure ValueScript.
- VSv1's compiler emitted plain JavaScript and V8 ran it. Whether V8 kept the loop integers unboxed is not measured (§2). VSv1's own automatic or runtime wins were:
  - `$.name` var emission instead of a Proxy lookup: 100k rows, 16 s → 1.4 s (`26cab6eafe`);
  - an `encrypt:false` slab: 100k rows, 25 s → 3.4 s, 7.4× (`9c5ad18e1f`);
  - core operators lowered to JS operators: 2.3× (`635267c777`);
  - fused struct-field access (`0e5f275557`, `a61419300b`).
- VSv1's language-level automation (auto-par-fuse, auto-deftype) never reached that shape. Its best result was 27 µs a row (1M rows in 27 s), and that run needed:
  - a `^{:combiner merge-stats}` annotation;
  - a `^:pure parse-line` hint;
  - the opt-in `VS_AUTO_DEFTYPE=1`.
  
  Sources: `docs/auto-par-fuse/perf-tracking.md:7, 21, 40-46`; `afec2d19d2`.

**Corrections to the premise.**
- On this box VSv1 was never close to C: about 600 ns a row at best, against 16 ns for C.
- The "100M rows in 2.0 s" result (`b6295207`, 2026-04-13 1:00 AM ET) does not reproduce here. Every worker throws, the error is swallowed, and the program prints `{}`.
  - It was run here on a native addon rebuilt with node-gyp under Node 24 (`v1-nodegyp.log`), with an automatic npm install. The state of the original box is unknown.
- A second fast VSv1 claim was not reproduced: `0e5f275557` (2026-04-13 12:40 AM ET), "10M 1BRC 4W: 4.4s → 1.5s", about 150 ns a row.
  - Two hours later, `a7d939d1` (2:49 AM ET) "restore[d] working parallel baseline with heap arrays". Its message says the slab-native path on workers "needs the pre-shared page approach before it can work".
  - So the 1.5 s figure may also have timed broken workers. That is unverified.
- The near-C program from that era is plain JavaScript, `parallel_fast.js`, in the same bench folder. It is probably what the memory refers to, but that is inference.
- VSv2's hand-tuned `bench_mmap.vs` already uses the fast shape. On this box it is about 11× faster than VSv1 at 1 worker and 5M rows.

**The gap to automate runs from VSv2 vanilla (~55 µs a row, wall ÷ rows) to VSv2 hand-tuned (~55 ns a row marginal; 44–50 ns of worker time).**
- VSv1 has no faster architecture to copy. It offers proof that the shape works, plus two automation pieces worth considering: the fold-with-combiner emitter and stable-shape record detection. Whether the first may be ported is an open ruling question (§6 Q4).
- **A measured result constrains the plan.** On 2026-10-25, the three program shapes a compiler would emit were hand-written and timed on VSv2 (fused, then rung-parsed, then updated in place). Together they bought only **1.6–2×**. The ledger concluded "the gap is per-operation cost, not shape; the rung is a 500× cliff" (`perf-1brc-revive-STATUS.md:818-837`).
- So reshaping the program alone does not close the gap. What separates hand-tuned from vanilla is two things together:
  - every row operation stays on the unboxed rung;
  - the row writes to storage the tally and allocator never touch.

---

## 2. VSv1's fast architecture

VSv1 had two separate 1BRC lineages. Only lineage A was fast.

### Lineage A: hand-written `.vlj` benches, 2026-04-12 to 04-13

The cited commits run from `9c5ad18e1f` (2026-04-12 7:08 PM ET) to `a61419300b` (2026-04-13 1:24 PM ET).

| Mechanism | What triggered it | Why it was fast | Source |
|---|---|---|---|
| Compiler emits JS source. `loop`/`recur` becomes a `while(true)` inside an immediately invoked function. `let` is emitted the same way. | Automatic | **Inference, not measured:** V8 may keep loop integers unboxed. The emitter itself allocates on every iteration: `recur` builds a fresh `_recurArgs = [ … ]` array, and every `loop`/`let` is an IIFE `(function() { … })()`, so a nested per-row loop creates a closure on each row. Whether V8's escape analysis removes these is not measured. | `a61419300b:valscript/src/val/jit.js:1234, 1366` (IIFE), `:1402-1412` (recur array) |
| Intrinsics: `aget`/`aset`, `+ * bit-xor >>>`, comparisons and `zero?` emitted as JS operators | Automatic, when the callee is a core function | No call per operation. 10M rows: 39.0 → 16.9 s on 1 thread, 9.1 → 4.3 s on 4 workers. | `jit.js:799-960`; `635267c777` (2026-04-12 8:14 PM ET) |
| Vars read as `$.name` instead of through a Proxy lookup | Automatic | No Proxy trap or map walk per var read. 100k rows: 16 s → 1.4 s. | `jit.js:780-781`; `26cab6eafe` |
| Struct arrays: `deftype Slot [^:int32 ^:mutable …]` plus `(typed-array Slot 4096)`. `(.-f (typed-array-nth a i))` and its `set!` are fused into one runtime call, `$.slabArrayGet(arr, i, "field")` / `slabArraySet`. | The programmer wrote the types and the table; the compiler fused the access | No wrapper object or getter per access. The call is still a call: it reads `arr._slabMeta` (cached on first use), looks up `meta.offsets[fieldName]` by string, then does one `Int32Array` read. It falls back to `defTypeNth` for non-int32 fields. Microbench: 588 → 196 ms per 4M reads. | `jit.js:1236-1250, 1491-1590`; `a61419300b:…/core.js:3331-3363`; `0e5f275557`, `a61419300b` |
| Byte loop over a Node Buffer: FNV-1a hash, integer tenths, probe on (hash, length), names made with `.toString` on first sight | Hand-written | No strings in the loop | `a61419300b:valscript/bench/1brc/bench_parallel_slab.vlj:15-75` |
| One `thread-future` per byte range, a private table per worker, ~407 tuples merged in a `js/Map` | Hand-written | Data crosses threads once per worker, not once per row | same file `:80-109`; `thread.js:286-376` |
| `file-mmap` in each worker | Hand-written | No copy of the input per worker | `b6295207` patch. This is the commit that does not run. |
| `encrypt:false` slab | Runtime option | Encryption had been 22.8% of JS time. 100k rows: 25 s → 3.4 s. | `9c5ad18e1f` |

**Struct array vs heap array.**
- At the same commit `a6141930`, measured here, the struct-array bench matches or beats the heap bench:
  - 1 worker: 727–774 vs 833–879 ns a row;
  - 4 workers: 382–465 vs 384–489 ns a row;
  - 5M rows, 1 worker, wall time: 5,555 vs 6,206 ms.
- The commit message reports the same: 10M rows, slab 9.0 / 4.9 s against heap 9.2 / 5.3 s at 1 / 4 threads, "at parity or faster" (`a61419300b`).
- The `a7d939d1` heap bench is faster again (~605 ns). It runs on a different, earlier runtime, so that gap reflects runtime differences, not the storage layout. No measurement here separates "flat integer storage" from the struct type.

**Memory.** Every VSv1 bench uses a lot of memory, because each worker calls `file-bytes` on the whole file (`bench_parallel_slab.vlj:80, :91`). At 4 workers, maxrss at 500k / 5M rows (`summary.txt`):

| Bench | 500k | 5M |
|---|---|---|
| `a6141930` slab | 811 MiB | 1,785 MiB |
| `a6141930` heap | 968 MiB | 1,948 MiB |
| `a7d939d1` heap | 741 MiB | 1,294 MiB |

### Lineage B: the automatic path, 2026-04-29 to 04-30

| Mechanism | Trigger | Effect (as reported in the source) | Source |
|---|---|---|---|
| Whole-program rewrite of `->>` chains into fused transducers, with inferred purity and a cost gate (1,024 rows minimum) | Automatic | Fuses passes. Did not remove per-row cost: "Auto-par-fuse can't fix this case." | `afec2d19d2:src/vs/macros.js:1165, 1848, 2328, 3323-3440`; `vs/bench/1brc/PERF_INVESTIGATION.md` |
| `_emitFoldReduce`: `(reduce ^{:combiner m} f init …)` becomes one partition per CPU, a `transduce` per chunk on a worker, and P merges on main | Programmer annotation `^{:combiner}` | At `67a2cd0d4e`, 100k rows: parallel pipe 5.9 s against serial 24.4 s (6 warmed workers, 4-core sandbox). The pool-sized-partition fix itself took total fold time from ~12 s to ~6 s, as the commit describes it. Ceil-div split: 100k 6.3 → 3.2 s, 1M 91 → 30 s (`fedf6e06fa`). | `macros.js:2849-2881, 3046-3190`; `67a2cd0d4e`, `fedf6e06fa` |
| `pmap-sync`: synchronous dispatch to workers using SharedArrayBuffer and `Atomics.wait` | Emitted by the rewrite | Real parallelism with a synchronous result | `thread.js:1415-1600` |
| Auto-deftype: map literals with 1–8 keyword keys used at least twice become a fixed-layout type | Opt-in, `VS_AUTO_DEFTYPE=1` | Alone: 1.0–1.1× on 1BRC, because the cost moved to SHA-256 sealing per `assoc!` (`739a3fd74e`). Combined with the W4b transient fast path: serial 100k ~30 → ~14 s, parallel ~7.6 → ~6.8 s (`8bae1d24c3`). | `macros.js:1301-1460`; `739a3fd74e`, `8bae1d24c3` |
| Transient-map caches for the last key and the leaf path, plus deferred sealing | Automatic runtime | Removed SHA-256 per `assoc!`, which was 37.7% of CPU | `c09d9fe0bd`, `8f4baddb3f`, `0d649bd95c`; `739a3fd74e` (the 37.7% profile) |
| `#js [name temp]` tuple instead of a vector | Hand-written. The automatic version, "phase 9", never landed. | 1.33× at 10k rows | `0210e4e9ec`; `perf-tracking.md:90-125` |

**Best annotated, opt-in result:** 1M rows in 27 s on 4 workers, 27 µs a row.
- Program: `idiomatic_1brc_fold.vs`, with `^{:combiner}`, `^:pure parse-line` and `VS_AUTO_DEFTYPE=1`.
- Source: `afec2d19d2`, 2026-04-30 6:39 PM ET.
- The "4-core sandbox" condition comes from `perf-tracking.md:7`, not from that commit message.

---

## 3. The VSv2 hand-tuned bench

`vs/bench/1brc/bench_mmap.vs` runs on wasmtime through vs-mesh. `bench_stream.vs` is the same loop using `wasi/pread!` instead of mmap.

| Technique | Vanilla construct it replaces | Cost it avoids | Source |
|---|---|---|---|
| Raw memory window per worker from `(mmap/reserve! n)`, marked foreign so neither the allocator nor the tally (the reference counter) touches it. Layout: table @0 (4096 × 32 B), header @131072, names @131088, data @262144. | `(transient {})`, the `[min sum max count]` vectors, string keys, the slurped text | All memory management per row. See the profile note below the table. | `program_runtime.vs:419-423, 21472-21481`; `bench_stream.vs:15-17`; `vs/bench/runs-2026-11-05/b1/ANALYSIS.md:28-37` |
| mmap of the file range (`MAP-RANGE` doorbell) or `pread!` straight into the window, in 8 MiB blocks cut at the last newline | `slurp` + `str/split-lines` | A copied string per line plus vector slots. Before L1/U1 that was 8.7 KB a line, and 5M rows exhausted the slab. | `bench_mmap.vs:36-60, 158-181`; `perf-1brc-vanilla-2026-10-25.md:49-51, 101-105` |
| One call-free `loop` with 12 locals, all unboxed i64 (the emitter's "unboxed rung"), running as a 4-state machine | `parse-line`, `parse-tenths`, `add-row` as separate functions; `reduce` over a lazy `map` | Scope open/close and tally flush per call (38.7% inclusive in the pre-Unit-1 profile); boxing of numbers | `bench_mmap.vs:70-135`; `jit_wasm.vs:3294-3340`; `b1/ANALYSIS.md:52` |
| Unchecked integer arithmetic, written by hand (`unchecked-*`); min and max as compare-and-store | Checked `+ * inc min max` going through the numeric tower | Overflow tests; at one point a division per multiply. Scan time 461 → 226 ms at 5M rows. | `perf-1brc-stream-2026-10-25.md:48-60` |
| SWAR: scan 8 bytes at a time for `;`, hash a word per multiply, parse the temperature without branches | `str/index-of`, `subs`, `parse-long`, string hashing | Several string copies and parse calls per row. Scan time 226 → 136 ms at 5M rows. | `bench_mmap.vs:118-134`; `perf-1brc-stream-2026-10-25.md:61-63` |
| Open-addressing table keyed by (32-bit hash, name length), updated in place; name bytes copied once | `get` + `assoc!` on a transient HAMT keyed by a string, plus a new 4-vector every row | A map probe (~1,230 ns), an `assoc!` (~1,320 ns) and a 4-vector (~2,250 ns) per row, priced on 2026-10-25 | `bench_mmap.vs:83-116`; `vanilla_1brc.vs:29-32`; `perf-1brc-revive-STATUS.md:825-829` |
| `thread-future` per newline-aligned byte range. Each worker returns `[w rows blocks ms]`. Main merges the windows in a second rung loop and makes strings for only the ~407 entries. | `pmap` over `partition-all` of lines; `reduce merge-stats` over persistent maps | Serial slurp, split and partition on main (the 4-worker bottleneck), and lazy cells. Merge at 5M rows: 0 ms here (`m5/v2-mmap-1w-*.out`). | `bench_mmap.vs:137-279`; `perf-1brc-stream-2026-10-25.md:246-249`; `perf-1brc-HANDOFF.md:160-166` |
| Following the rung's unwritten rules by hand: addresses as loop locals; `(bit-or (mmap/i64 …) 0)` so a bare memory read is not boxed; no `aget`, `nth` or `.charCodeAt` feeding a loop local | — | Breaking one rule silently drops the whole frame back to boxed code. One rule ("guard a parameter the body reads in a memory arm") was automated by compiler fix E2: the same program went from 6,563 to 12 ms of worker time at 500k rows, builder A vs builder C, 2026-10-25. E2 is in source (`jit_wasm.vs:3655-3660`). Whether pair `6dfaae21` carries it was not checked. | `perf-1brc-emitter-2026-10-25.md:24`; `perf-1brc-emitter-data/e2-alloc-gate.txt`; `perf-1brc-revive-2026-10-24.md:87-90, 99-106` |

**The profile behind the first row** (`b1/ANALYSIS.md:9, 28-37`; `b1/plans-raw.json`, "PROFILER CAVEAT"):
- **Conditions.**
  - Pair: the pre-Unit-1 pair `d96a5aa51e72963b`.
  - Run time: 71.3 s profiled, against 52.8–55.9 s unprofiled.
  - Sampling: by epoch check, which over-weights small leaf calls, so every leaf share is an upper bound.
- **Self time by family.**
  - Tally: 33.7%.
  - Allocator: 20.3%.
  - SHA-256 sealing: 10.9%.
  - The "keystream" family: 10.5%. The keystream was **off** in that run, so this is mostly the cost of calling `ks_on`, plus `eek_pool_fill` (`plans-raw.json`).
  - **The program and vs.core together:** 4.6%. This is not the program alone.

**Historical receipt, different conditions.** 1B rows on 4 workers took 6.04 / 6.17 s, against cfast at 6.13 / 5.36 s.
- When and where: 2026-10-24 at 11:49 PM ET, on the emitter lane's scratch builder C.
- What ran: a "ctz" variant whose source is **not in the tree** (`perf-1brc-emitter-data/timing-final-window.txt`).
- Instructions per row: 136.7 against C's 127.3 (`cachegrind-per-row.txt`).
- The committed version was not re-run at 1B on today's pair.

**Defects found in this research.** None was fixed, because the task was read-only.
1. **`bench_mmap.vs` does not compile** on today's pair or the previous one.
   - The compile logs show `V 71 0 … vs.jit-wasm/emit-gap` and `G 71 NDO brc-mmap/entries` for the top-level `(def entries (sort (window->strings dst)))` at `bench_mmap.vs:290` (`compile_mmap.log:75`, `compile_mmap_old.log:75-76`, `compile_mmap_e207.log:75-76`). No exit code was recorded.
   - The figures above come from a copy, `/home/user/b1work/fastpath/bench_mmap_p.vs`. It replaces that `def` and its two `println` forms with `(defn print-out [w] …)` plus `(print-out dst)`. The hot loop is unchanged.
   - `bench_stream.vs` has the same top-level `def` at `:280`. It was not compiled here; that it fails the same way is inference.
2. **NUL names at 1k rows, 4 workers.** `bench_mmap` prints NUL bytes for 184 of 375 station names, in 3 of 3 runs. The numbers are right. The 500k and 5M runs at 4 workers are byte-identical.
3. **No name compare.** The hand-tuned table compares only (hash, length), never the names, so two stations that share both would silently merge.
   - cfast does a `memcmp` (`cfast.c:75`), which is about 20 of its 127 instructions a row.
   - The "≈ C" comparison is therefore not like for like.
   - VSv1's benches have the same omission.
4. **Double rounding.** VSv1's benches, `parallel_fast.js` and `parallel_swar.js` round the mean twice.
   - At 500k, 23 means differ from cfast by ±0.1 (15 high, 8 low, in `v1-a7d939d1-bench_parallel-1w-1.out`). The aggregation itself is exact.
   - `check2.py`, re-run, classifies them as DOUBLE-ROUNDING-ONLY. `summary.txt`'s 500k section and `run-v500k.log` still say DIFFERS, because they used the earlier checker.

---

## 4. The gap in one table

Below are the costs the vanilla program pays per row on VSv2, what in the fast shape removes each one, and whether VSv2 has that technique. The per-row costs come from the pre-Unit-1 profile (`b1/ANALYSIS.md`, pair `d96a5aa5`) and from the 2026-10-25 price list (`perf-1brc-revive-STATUS.md:825-831`, an older pair). Neither has been re-taken on `6dfaae21`.

| Per-row cost in vanilla | Evidence of cost | Fast-shape technique that removes it | In VSv2 today |
|---|---|---|---|
| A string copy per line from `split-lines`, and main holding all of them | `program_runtime.vs:23839-23880`; `perf-1brc-vanilla-2026-10-25.md:101-105` | Byte views into a mapped or read block | **Missing.** `pread!` and MAP-RANGE exist, but only hand code uses them. |
| ~4 `subs` copies plus a character-to-byte scan per row; `parse-long` on each | `program_runtime.vs:22140-22160`; `subs` ~480–610 ns, `str/index-of` ~310 ns (`STATUS:826-827`) | Byte loop on the rung with integer-tenths parsing | **Partly.** `.charCodeAt` and `mmap/u8` have rung arms (`jit_wasm.vs:5057-5113, 3370-3384`). The first `.charCodeAt` rung unit "did not fire" on 2026-10-25 (`STATUS:870`). Nothing lowers `subs` or `parse-long` to byte reads. |
| The `[name t]` vector built per row | `vanilla_1brc.vs:27`; ~1,830 ns (`STATUS:828`) | Scalar replacement (two locals) | **Missing.** Last-use frees release it, but it is still built (`analyzer.vs:10217-10260`). |
| A new `[min sum max count]` vector per row | `vanilla_1brc.vs:31-32`; ~2,250 ns (`STATUS:828`) | Fixed-stride slot updated in place | **Missing.** Immutable deftype is a flat block; `^:mutable` deftype and defrecord fall back to maps (`macros.vs:1928-1939`). Long-array slots hold boxes, so `aset` of a sum allocates (`STATUS:841-842`; `o4c/FINDINGS.md`). There is no `typed-array`. |
| `get` + `assoc!` on a HAMT keyed by a string | `(get tm name)` ~1,230 ns, `(assoc! tm name v4)` ~1,320 ns (`STATUS:827-828`) | Open-addressing table keyed by byte range, one probe | **Missing.** The kernel's `hm_assoc_mut` takes raw key bytes, but no core function exposes it (`hamt.vs:2560-2614`). |
| Lazy cells for `(map parse-line lines)` | Unit 1's frame change saved 10.10 s at 500k (`u1m/RESULT.md`) | Fused loop with no seq | **Partly.** Lazy cells are cheaper after Unit 1. Fusion runs only on `->>`/`->` (`analyzer.vs:3803-3830`), and vanilla has neither. |
| Scope open/close and tally flush per call to `parse-line`, `parse-tenths`, `add-row` | 38.7% inclusive, pre-Unit-1 (`b1/ANALYSIS.md:52`) | Inlining into one call-free loop | **Partly.** An inliner exists (`program_runtime.vs:15502`). Nothing makes the row path call-free. |
| Boxed numbers, because a var/let bound, `nth` or `get` drops the frame off the rung | The same loop: 1 ns an iteration on the rung, 500 ns off it (`STATUS:832-835`) | Every row local unboxed | **Partly.** The rung works inside user numeric frames (`jit_wasm.vs:3294-3340, 3650`). A compare with a boxed var/let went 500 → 10 ns and 482 → 2 ns on 2026-10-25 (`STATUS:864-866`). `nth` on a vector still drops the frame back to boxed code. |
| Overflow checks on `+ *` | `perf-1brc-stream-2026-10-25.md:48-53` | Unchecked arithmetic, or overflow proved impossible | **Missing.** E1 (`perf-1brc-emitter-2026-10-25.md:23`; `jit_wasm.vs:4468` `w5-emit-ovf-flag`) keeps the check and removes the `i64.div_s` from the checked multiply. The hand-tuned bench writes `unchecked-*` by hand. |
| Main slurps, splits and partitions serially; `pmap` over lines | `perf-1brc-HANDOFF.md:16-17, 160-166` | Byte range per worker, read by the worker | **Missing** as automation. `thread-future` exists (`thread.vs:115-182`). |
| `reduce merge-stats` over persistent maps | `vanilla_1brc.vs:37-42, 57` | Merge of worker tables in a loop | **Missing.** `_emitFoldReduce` is not ported. The 3-arity `pmap-sync` accepts a combiner argument and ignores it (`core.vs:7422-7425`). L06 restores no fold-with-combiner emitter, citing a ruling (`L06-auto-parallel.md:60-62`; see §6 Q4). |
| SHA-256 sealing and key-pool refills on every value made | 10.9% sealing + 10.5% keystream family, upper bounds, pre-Unit-1 (`b1/ANALYSIS.md:33-34`) | Values not made at all | Follows from the rows above. Skipping the key draw saved 1.74 s (`u1m/RESULT.md`). |

**What remains if memory management went to zero: a rough estimate, not a bound.** The pre-Unit-1 sampled profile attributes 4.6% of self time to "the program and vs.core together". Applied to the 52.8 s unprofiled minimum, that is about 2.4 s, or ~5 µs a row. This mixes a profiled run's shares with an unprofiled run's wall time. It also does not account for vs.core's own boxing and calls, which would remain. The 2026-10-25 variants are better evidence:
- The vanilla row was about 30 operations of ~100–2,250 ns each (`STATUS:825-831`).
- Changing the program's shape while those operations stayed boxed bought 1.6–2× (`STATUS:820-824`).

The lever is per-operation cost: rung typing plus storage that is not counted per row. Shape changes such as fusion and scalar replacement matter as the means of getting every operation into one rung frame.

---

## 5. Automating it at the language level: a ranked plan

**Step 0: re-measure the hand-written variants on today's pair before building anything.**
- The three intermediate programs were written by hand and measured on 2026-10-25 (`perf-1brc-revive-STATUS.md:814-824`):
  - `vanilla_fused_1brc.vs`;
  - `vanilla_rung_1brc.vs`;
  - `vanilla_inplace_1brc.vs`.
- Every output was identical to C. Serial fold time per 100k / 200k rows:

  | Variant | 100k | 200k |
  |---|---|---|
  | vanilla | 2,222 ms | 5,482 ms |
  | fused | 1,954 ms | 3,820 ms |
  | + temperature parsed from bytes | 1,707 ms | 3,321 ms |
  | + stats in a long-array written in place | 1,354 ms | 2,764 ms |

- **Together: 1.6–2×.**
- Their `.vs` sources are not in the tree; only the banked `revive2/variants-*.txt` are named.
- That run predates Unit 1 and the vk/landing pairs. Re-creating the variants and re-timing them on `6dfaae21` gives the real per-feature numbers (rule 18).
- Variants that keep every operation on the rung and keep the table in foreign memory would show how much of the hand-tuned gain each piece carries.
- Fixing defect 1, the `bench_mmap.vs` emit gap, belongs in the same step, so the target program compiles on the shipped pair.

**Ranking.** The measured evidence says F3 (rung typing) and F5 (uncounted table storage) carry the gain. F1 and F2 are enablers: by themselves they were worth ~10–30% and up to 1.6–2× together with the in-place step (`STATUS:820-824, 837`). They are listed first because F3 can only type what sits in one frame.

| # | Feature | Source pattern it recognises | What it emits | Runtime piece needed | Expected effect, bounded by measurements | Risk | What VSv1 or the hand-tuned bench proves |
|---|---|---|---|---|---|---|---|
| F1 | **Fused, call-free row loop**: transduce-direct for `(reduce f init (map g coll))` and nested forms, not only `->>`; inline small pure functions | `reduce` over `map`/`filter` of a seq, where the step and map functions are pure top-level defns below a size limit | One `loop`/`recur` over the source index, with `g` and `f` inlined | None new: inliner, purity inference (`macros.vs:3857-3994`) | Hand-applied fusion on VSv2 (with the tuple scalar-replaced) was worth ~10–30% (`STATUS:820-822, 837`, 2026-10-25 10:55 PM ET). Mainly it enables F3. | Code growth; purity must be right | VSv1 auto-par-fuse and transduce-direct (`afec2d19d2:macros.js:3386-3420`). Fusion did not change per-row cost: the best VSv1 result was 27 µs a row. |
| F2 | **Scalar replacement of small fixed tuples** | A fixed-arity vector literal that is destructured or `nth`'d by its only consumer and never escapes, e.g. `[name t]` | n locals; no vector | None | Removes one vector (~1,830 ns priced on 2026-10-25, `STATUS:828`) and its tally traffic per row. VSv1's hand-written `#js` tuple gave 1.33× at 10k (`0210e4e9ec`). | Escape proof across inlined code | VSv1 planned this as "phase 9" and never built it (`perf-tracking.md:90-125`) |
| F3 | **Rung typing through the fused loop** | `nth`/`get` on a scalar-replaced tuple, `min`/`max`, byte reads, a `let` of a bare memory read, var/let bounds, parameters | i64 locals throughout | Rung exists (`jit_wasm.vs:3294-3340`). E2 automated one hand rule (`jit_wasm.vs:3655-3660`). The boxed-operand compare landed 2026-10-25 (`STATUS:864-866`). The remaining hand rules must become automatic. | The lever by the measured evidence: the same loop runs at 1 ns an iteration on the rung and 500 ns off it (`STATUS:832-835`). Byte-loop rewrite fix4: 500k serial 10.70 s → 0.17 s (`perf-1brc-revive-2026-10-24.md:16-17`). | One missed feed silently drops the frame to boxed code; needs a diagnostic | The hand-tuned bench shows what the rung can do. VSv1's intrinsics gave 2.3× (`635267c777`); what V8 did beyond that is not measured. |
| F4 | **Byte-window strings** | `str/split-lines` whose result is only reduced or pmapped; `index-of`/`subs` whose results only feed `parse-long`, a map key or `=` | Offset arithmetic over the input bytes; a key as (offset, length); a real string made only for a new key | A byte view of a string leaf or mapped block (fix4 used `rt-addr` + `mmap` reads); `parse-long` over bytes | fix4's scan of 500k rows took 39 ms (`perf-1brc-revive-2026-10-24.md:108-114`). Removes several string copies a row (`subs` ~480–610 ns each, `STATUS:826`). | `index-of`/`subs` index by character, so the lowering needs a proof or a run-time check that the input is ASCII, or byte-index semantics | Hand-written in both VSv1 lineage A and VSv2; never automated |
| F5 | **Aggregate-table lowering** | `(reduce (fn [acc row] (if-let [s (get acc k)] (assoc! acc k (f s row)) (assoc! acc k (g row)))) (transient {}) …)` whose values are fixed-arity numeric tuples | Open-addressing table of fixed-stride numeric slots, keyed by bytes **with a full key compare**, updated in place; turned into a real persistent map once, at `persistent!` | A place for the table. Either (a) a per-thread scratch window (foreign `mmap/reserve!` exists), or (b) an in-place mutable struct array in the slab. (b) is missing: `aset` today is counted per store (100k stores leave 100,025 live blocks, `o4c/FINDINGS.md`), and long-array slots hold boxes (`STATUS:841-842`). | Removes the map probe and `assoc!` (~1.2–1.3 µs each, `STATUS:827-828`). Writing the stats into a counted long-array in place bought only the last step of the 1.6–2× (`STATUS:822-823`). The storage must be uncounted for the hand-tuned result. | Rule 12 (no arenas) and rule 26 (no stand-ins) both apply. See §6 Q1. | VSv1: at the same commit, the struct array matched or beat the heap array (`a6141930`, 727–774 vs 833–879 ns a row, measured here). Auto-deftype's shape detection alone measured 1.0–1.1× (`739a3fd74e`). |
| F6 | **Range-split parallel fold** | `(reduce m init (pmap f (partition-all n (split-lines (slurp file)))))` with `m` a combiner, or `(reduce ^{:combiner m} …)` | N `thread-future`s, each reading its own newline-aligned byte range; a private F5 table per worker; P merges on main | Port `_emitFoldReduce` (missing; whether it may be ported is §6 Q4); `pread!`/MAP-RANGE; `thread-future` | Not like for like: vanilla 500k on 4 mesh workers, fold phase, landed pair of 2026-10-25: 3,794–3,897 ms (`perf-1brc-HANDOFF.md:16`). Hand-tuned 500k on 4 workers, whole-process wall, pair `6dfaae21`: 200 ms (measured here). Main is the vanilla 4-worker limiter (`HANDOFF:17`). | Recognising that `merge-stats` combines; changing `slurp` into range reads changes the I/O pattern. Rule 11: tables are private and cross threads once. | VSv1 at `67a2cd0d4e`: parallel 5.9 s vs serial 24.4 s at 100k; ceil-div split: 1M 91 → 30 s (`fedf6e06fa`) |
| F7 | **Cheaper tally and scopes for what still allocates** (non-escaping temporaries, batched flush) | General code that F1–F6 do not cover | Elided holds and drops; batched flush | Unit 1's switches, `VS_TALLY_FLUSH=batched` | Batched flush: −2.96 s at 500k (`u1m/RESULT.md`). How far F7 alone can go is not measured. The ~5 µs a row in §4 is a rough estimate, not a bound. | Must stay VSv1's exact retire walk (rule 12) | Unit 1 measured |

**How far it could go.**
- F1–F5 together would make the program the hand-tuned loop, minus SWAR. A compiler could add SWAR later as a separate lowering of byte scans.
- The hand-written scan without SWAR measured 226 ms at 5M rows on 1 worker (`perf-1brc-stream-2026-10-25.md:59-60`), about 45 ns a row. Today's committed SWAR version shows 220–249 ms of worker time at 5M on this box (`m5/v2-mmap-1w-*.out`).
- That is the plausible ceiling only if F3 keeps **every** row operation on the rung and F5's table is uncounted. The 2026-10-25 variants show that F1/F2 plus a counted in-place store give 1.6–2×, not 1,000×.
- This is an inference from hand-written programs, not a result of any compiler feature: **none of F1–F7 has been built or measured.**

---

## 6. Open questions for the operator

1. **Where may a compiler-made aggregation table live?**
   - Option (a): F5 lowers `(transient {})` to a per-thread scratch window. It is named `ThreadUnsafe…`, holds no value, is fully overwritten before reads, is thrown away when done, and becomes a real map only at `persistent!`. That seems to fit rule 12's 2026-10-29 allowance. It could also be read as a rule-26 "out-of-band stand-in" for an eve map.
   - Option (b): the table must be real eve memory, a mutable struct array in the slab. That needs an in-place raw store that the tally does not count per write.
   - Which is allowed decides the runtime piece F5 needs.
2. **Are programmer hints acceptable for vanilla code?** VSv1's best run needed `^{:combiner}`, `^:pure` and an opt-in flag. Inferring the combiner and the tuple layout with no hint is possible but riskier. May the vanilla program carry one-line hints such as `^{:combiner merge-stats}` or `^long`, or must it stay hint-free?
3. **Priority.** F1–F6 lower a recognised pattern (1BRC and programs shaped like it), with F3 and F5 carrying the measured gain. F7 speeds up every program, but its ceiling is not measured. Which goes first?
4. **May the auto-par-fuse fold emitter be ported? The repo's sources conflict.**
   - `docs/port-gap-closure/lanes/L06-auto-parallel.md:60-62`: "APF-1 is *by ruling* (`a8f515179`, operator 2026-08-06 …); this lane restores no automatic rewrite of `->>` and no tree-reduce/fold-with-combiner emitter."
   - `docs/port-gap-analysis/evidence-ten-readers.md:661` names `a8f515179` "D1 CLOSES: retire the auto-par-fuse fusor".
   - `vs/src/vs/analyzer.vs:3807` says of the whole-program `->>` hook: "No operator ruling retired it." The hook is re-added. `perf-1brc-revive-STATUS.md:812` calls it "ported and live on this stack".
   - F1's generalised fusion and F6 depend on which reading holds.