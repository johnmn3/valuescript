# Unit 0 result: measure and fix the benches

Plan: `vs/bench/runs-2026-11-05/cspeed/PLAN.md` §3 "Unit 0" (PLAN.md:573-614). Pair 6dfaae213161917f, wasmtime 45.0.1, 4 CPUs.
The runs took place on 2026-11-06 from 00:00:52 to 00:43:37 ET. The builds ran 2026-11-05 at 23:59:41 ET (runs/build.log:1).
All log paths below are relative to `/home/user/wt-1brc/vs/bench/runs-2026-11-06/u0/runs/` unless they start with `/` or name another directory.

## In one paragraph

Unit 0 produced its table, and every cell is either measured or holds the log of its failure. Three of those results change the plan.

- **Correctness.** The two fixed hand-tuned benches are now correct. They are IDENTICAL to cfast at every size and worker count, with 0 NUL names, and they keep colliding stations apart. But the full key compare knocked their scan loop off native code: they cost **34,222 ns a row** at 1 worker, against 40.0 ns for the same bench without the compare. So the "with the compare" figure measures a boxed fallback, not the compare.
- **5M rows.** No vanilla-family program finishes 5M rows on this pair. All eight runs fill the 2 GiB slab and exit with rc 134. The plan's grading metric, (5M − 500k) ÷ 4.5M, therefore cannot be measured for vanilla or its variants. 500k figures stand in for it.
- **Fusion.** Hand fusion alone cuts vanilla's fold by **61%**. The plan expected up to 14%.

The stack flag is not the cause of u1m's 5.3 s gap. The compile gap's cause is named: a one-line emitter defect at backend.vs:2056.

## Corrections made while checking the table against the logs

I recomputed every median, rc, check class, NUL count, station count and phase median from the per-run `.err`/`.out` files and `rows.log`. All the timing figures in the table matched. Three statements in the measurement report did not match, and they are corrected here:

1. **Load at start.** The report said "Load was 0.20 before I started". No log shows 0.20.
   - The load was 0.03 at the build (build.log:1) and 0.55 at the first run (part1.log:1, 00:00:52 ET).
   - It rose to 3.69 by the door part at 00:26:58 (part1.log), after this run's own 4-worker 5M runs. So the door microbench started on a loaded box.
2. **Load in the A/B.** The report compared u1m's start load (0.68-1.14) with "~0.5 here".
   - The A/B actually started at load 1.50 / 2.19 / 1.79 (part1.log, PART ab 00:28:38). Its second pass started at 0.91 (part2.log:1).
   - Today's box was therefore _more_ loaded than u1m's, yet ran the same binary about 6 s faster. Load does not explain the gap.
3. **Rows that fit in the slab.** For fuseonly, about 1.8M rows fit, not 1.9M: (2,046 − 41) MiB ÷ ((595 − 41) MiB ÷ 499k rows).
   - Vanilla's figure of about 1.2M rows is right.
   - Both are inferences from maxrss, not measurements.

## The done-bar table

**Recipe for every cell:**

- Each cell is the median of 3 wall_ms runs (`rss.py`), each checked with `/home/user/b1work/fastpath/check2.py` against cfast. "n=1" marks a single run.
- Marginal = (wall_5M − wall_500k) ÷ 4.5M.
- `rows.log` has one line per run: rc, maxrss, check class, NUL count, station count.
- `summary.txt` and `marginal.txt` are written by `../summ.py`.
- The binaries are in `/home/user/b1work/u0m/`, built by `../build.sh` (build.log: 11 compiles, all rc 0, gaps=0).
- `vanilla_1brc.wasm` is byte-identical to `/home/user/b1work/u1m/v.wasm` (`cmp`).

### A. Hand-tuned benches (vs-mesh, block 8388608, `phases`)

| Row                                    | 1k   | 500k   | 5M         | Marginal ns/row | Check                                                                       | Logs                                      |
| -------------------------------------- | ---- | ------ | ---------- | --------------- | --------------------------------------------------------------------------- | ----------------------------------------- |
| cfast 1w                               | 2 ms | 12     | 85         | **16.2**        | IDENTICAL 9/9                                                               | cfast-1w-{v1k,v500k,m5}-{1..3}.err        |
| cfast 4w                               | 9    | 12     | 41 (35–86) | **6.4**         | IDENTICAL 9/9                                                               | cfast-4w-{v1k,v500k,m5}-{1..3}.err        |
| bench_mmap **fixed** 1w (with compare) | 228  | 16,961 | 170,961    | **34,222**      | IDENTICAL 9/9, 0 NUL                                                        | bench_mmap-1w-{v1k,v500k,m5}-{1..3}.err   |
| bench_mmap **fixed** 4w (with compare) | 195  | 6,859  | 66,384     | **13,228**      | IDENTICAL 9/9; 0 NUL at 1k/4w in 3 of 3                                     | bench_mmap-4w-{v1k,v500k,m5}-{1..3}.err   |
| bench_mmap_p 1w (without compare)      | 235  | 250    | 430        | **40.0**        | IDENTICAL 9/9                                                               | bench_mmap_p-1w-{v1k,v500k,m5}-{1..3}.err |
| bench_mmap_p 4w (without compare)      | 201  | 185    | 287        | **22.7**        | 1k: DIFFERS 3/3 (1,445 NUL bytes, 207 of 375 stations); 500k, 5M: IDENTICAL | bench_mmap_p-4w-{v1k,v500k,m5}-{1..3}.err |
| bench_stream **fixed** 1w              | 206  | 17,054 | 165,963    | **33,091**      | IDENTICAL 9/9, 0 NUL                                                        | bench_stream-1w-{v1k,v500k,m5}-{1..3}.err |
| bench_stream **fixed** 4w              | 208  | 6,726  | 63,727     | **12,667**      | IDENTICAL 9/9, 0 NUL                                                        | bench_stream-4w-{v1k,v500k,m5}-{1..3}.err |

In both fixed benches the worker phase is the whole wall: `workers-ms` 16,785 of 16,961 ms for bench_mmap at 500k/1w, and `merge-ms` 0 (summary.txt).

### B. The collision file (collide.txt: 4,000 rows, 25 stations; reference collide.expected.txt)

| Row                                | 1w                                 | 4w                                       | Logs                                   |
| ---------------------------------- | ---------------------------------- | ---------------------------------------- | -------------------------------------- |
| bench_mmap fixed                   | 296 ms, IDENTICAL 3/3, 25 stations | 223 ms, IDENTICAL 3/3, 25 stations       | bench_mmap-{1,4}w-collide-{1..3}.err   |
| bench_stream fixed                 | 311 ms, IDENTICAL 3/3, 25 stations | 215 ms, IDENTICAL 3/3, 25 stations       | bench_stream-{1,4}w-collide-{1..3}.err |
| bench_mmap_p (control, no compare) | DIFFERS, 21 stations (n=1)         | DIFFERS, 21 stations, 44 NUL bytes (n=1) | bench_mmap_p-{1,4}w-collide-1.err      |

### C. Vanilla with phases

1w uses serial wasmtime with `-W max-wasm-stack=67108864`; 4w uses vs-mesh. Chunk-lines is 250000.

| Row                                  | Wall                                                                                 | slurp / split / fold / format (ms, medians) | Check         | Logs                               |
| ------------------------------------ | ------------------------------------------------------------------------------------ | ------------------------------------------- | ------------- | ---------------------------------- |
| vanilla 1w 1k                        | 212 ms                                                                               | 0 / 1 / 72 / 48                             | IDENTICAL 3/3 | vanilla-1w-v1k-{1..3}.err          |
| vanilla 4w 1k                        | 252 ms                                                                               | 1 / 1 / 69 / 48                             | IDENTICAL 3/3 | vanilla-4w-v1k-{1..3}.err          |
| vanilla 1w 500k (the A/B "with" arm) | 27,275 ms (26,505–27,315)                                                            | 57 / 823 / 26,174 / 52                      | IDENTICAL 3/3 | vanilla-1w-v500k-stk-r{1..3}-1.err |
| vanilla 4w 500k                      | 22,173 ms (21,839–22,336)                                                            | 49 / 837 / 21,053 / 51                      | IDENTICAL 3/3 | vanilla-4w-v500k-{1..3}.err        |
| vanilla 1w 5M                        | **rc 134 at 41,973 ms**, "out of memory: no memory left in the slab, building a map" | —                                           | no output     | vanilla-1w-m5-1.err:1              |
| vanilla 4w 5M                        | **rc 134 at 19,402 ms**, same out-of-memory error                                    | —                                           | no output     | vanilla-4w-m5-1.err:1              |

**Start-up, from the 1k runs:**

- The four phases account for 121 ms of the 212 ms wall at 1w, and 119 of 252 ms at 4w.
- So about **91 ms (1w) and 133 ms (4w)** go before the first phase starts: instantiation and the top-level defs.
- The first run, with a cold wasmtime cache, took 447 ms (1w) and 775 ms (4w) (vanilla-{1,4}w-v1k-warm-1.err).

### D. Item 5: the `max-wasm-stack` A/B (vanilla, 500k, 1w, 3 runs per arm)

| Arm                                                                                        | Median        | Runs (ms)                | Fold median | Logs                                 |
| ------------------------------------------------------------------------------------------ | ------------- | ------------------------ | ----------- | ------------------------------------ |
| with `-W max-wasm-stack=67108864`                                                          | **27,275 ms** | 27,315 / 26,505 / 27,275 | 26,174      | vanilla-1w-v500k-stk-r{1..3}-1.err   |
| without the flag                                                                           | **26,660 ms** | 26,503 / 27,303 / 26,660 | 25,572      | vanilla-1w-v500k-nostk-r{1..3}-1.err |
| best (`-C inlining=y`, `VS_TALLY_FLUSH=batched`, `VS_EEK=skip-when-ks-off`, plus the flag) | **20,739 ms** | 21,098 / 20,451 / 20,739 | 19,607      | vanilla-1w-v500k-best-{1..3}.err     |

### E. The variants (serial, 1w, `phases`)

5M failed for this whole family, so the marginal cannot be computed. In its place the table gives the per-row cost at 500k, (wall_500k − wall_1k) ÷ 499k. The variants' 1k figure is a single warm run.

| Variant                         | 1k (n=1)  | 500k wall                  | 500k fold | Per row (500k − 1k) | 5M                                               | Logs                                                        |
| ------------------------------- | --------- | -------------------------- | --------- | ------------------- | ------------------------------------------------ | ----------------------------------------------------------- |
| vanilla (reference)             | 212 (n=3) | 27,275                     | 26,174    | 54,234 ns           | OOM, rc 134, 42.0 s                              | section C                                                   |
| fuseonly (F1 fusion + inlining) | 151       | **11,326** (11,125–11,567) | 10,299    | 22,395 ns           | OOM, rc 134, 36.3 s                              | vanilla_fuseonly_1brc-1w-{v1k-warm-1,v500k-{1..3},m5-1}.err |
| fused (+ F2)                    | 156       | **10,523** (10,173–10,568) | 9,416     | 20,776 ns           | OOM, rc 134, 34.4 s                              | vanilla_fused_1brc-1w-… (same pattern)                      |
| rung                            | 148       | **10,672** (10,558–11,139) | 9,632     | 21,090 ns           | OOM, rc 134, 35.5 s                              | vanilla_rung_1brc-1w-…                                      |
| inplace                         | 149       | **10,388** (10,265–10,507) | 9,328     | 20,519 ns           | OOM, rc 134, 33.5 s                              | vanilla_inplace_1brc-1w-…                                   |
| F5 hand site, `loop` spelling   | 209       | **29,718** (29,686–29,751) | 28,677    | 59,136 ns           | OOM ("building a runtime block"), rc 134, 31.1 s | vanilla_f5_1brc_loop-1w-…                                   |
| F5 hand site, `reduce` spelling | 215       | **31,089** (29,850–31,177) | 29,945    | 61,872 ns           | OOM ("building a runtime block"), rc 134, 28.9 s | vanilla_f5_1brc_reduce-1w-…                                 |

Every 500k run was IDENTICAL, 3 of 3 for every variant, and every 1k warm run was IDENTICAL.

### F. Door microbench

3 runs of 3 reps each, N = 500,000. Each figure is the median of the three run medians, in ns/op. "Own" subtracts the loop-only median.
Logs: door-{1..3}.{out,err} and door.summary.txt. Run walls were 31,810 / 32,101 / 31,545 ms, starting at load 3.69 (see corrections).

| Case                         | Median | Own   |
| ---------------------------- | ------ | ----- |
| loop-only                    | 311    | —     |
| construct `[a b c d]`        | 5,272  | 4,961 |
| construct StatsL (`^:long`)  | 6,898  | 6,587 |
| construct StatsI (`^:int32`) | 4,860  | 4,549 |
| read-loop-only               | 313    | —     |
| `(nth v 1)`                  | 1,213  | 900   |
| `(.-sum StatsL)`             | 1,070  | 757   |
| `(.-sum StatsI)`             | 1,050  | 737   |

Static counts per construction (../door_bench.summary.txt):

| Function       | Instructions | Calls |
| -------------- | ------------ | ----- |
| mk-vec         | 13           | 7     |
| StatsL--vs-new | 54           | 21    |
| StatsI--vs-new | 58           | 25    |

## What each result means for the plan

### The hand-tuned bench and its key compare (Unit 0 item 1, and Unit 2's target)

The fix is correct:

- IDENTICAL 9/9 at 1k, 500k and 5M on 1 and 4 workers, for both benches.
- 0 NUL names at 1k/4w in 3 of 3 runs, where bench_mmap_p gives 1,445 NUL bytes in 3 of 3.
- Both the NUL-name fix (bench_mmap.vs:219) and the output defn (bench_mmap.vs:316-320) work.

The cost is not the compare's own cost:

- `scan-rows` with the compare has **1,033 calls**, against 384 without it. The calls include 408 `box-i32`, 115 `num-uadd/2` and 6 `num-umul/2`.
- The function now has only 15 `i64.add` and 2 `i64.mul`. Without the compare it has 72 and 8.
- Sources: diag/bench_mmap.scanrows_calls.txt, diag/bench_mmap_p.scanrows_calls.txt, diag/native_ops.txt. These are `--debug` copies of the same sources.
- So the per-row arithmetic left native code and became boxed library calls. The wall moved from 40 ns a row to 34 µs.
- In C, the compare is about 20 of cfast's 127 instructions a row (REPORT §3). That 34 µs is not what a key compare costs.
- Which construct in the compare (bench_mmap.vs:99-124) causes the fallback: **don't know**. The shipped pair has no `VS_RUNG=why`; Unit 1 adds it (PLAN.md:630).

**Consequence for Unit 2.** PLAN.md:825 grades Unit 2 "against Unit 0's hand-tuned figure **with** its key compare", and reports first anything above 2×.

- Against 34,222 ns, that bar would be looser than vanilla after fusion, which is already about 20.6 µs a row in its fold. So it is no bar at all.
- The only honest hand-tuned figure today is bench_mmap_p's: **40.0 ns a row at 1w and 22.7 at 4w**, plus a compare cost that is still unknown.
- The plan quoted 55 ns and 18 ns from 2026-11-05 (fastpath/marginal.txt). Today's 1w figure is lower and today's 4w figure is higher.
- The fallback is a measured defect, so it is work, not a finding. It can be bisected by program edits to bench_mmap.vs:99-124 without any compiler change, or diagnosed with `VS_RUNG=why` once Unit 1 lands. Until then the compare's cost stays "unknown until measured".

### 5M and the slab ceiling (Unit 0 item 6, and the grading metric)

All eight vanilla-family 5M runs exited rc 134 at 2.03-2.04 GB maxrss (rows.log, the `-m5` rows; each `*-m5-1.err:1`).

- vanilla and the four fused variants fail "building a map".
- Both F5 spellings fail "building a runtime block".

The ceiling is the slab's 2,046 regions of 1 MB, which make 2 GiB (vs/src/vs/kernel/wasm/program_runtime.vs:85255-85258).

How fast the programs fill it, from maxrss at 500k against 1k:

- vanilla holds about 1.7 KB a row, so about 1.2M rows fit;
- fuseonly holds about 1.1 KB a row, so about 1.8M rows fit (inference, not measured).

**Consequence.** Neither Unit 1 nor Unit 2 can be graded on the 5M marginal for the vanilla family until per-row retention drops. Units 1 and 2 should report at 500k, using (500k − 1k) ÷ 499k and fold-ms ÷ 500k. They should state the 5M marginal only once a 5M run completes. This touches §5's 1B-row question (PLAN.md:908), which already names the 2 GiB ceiling.

### Unit 1's expected delta, restated from fuseonly

PLAN.md:568 said "fold phase: up to −14% [E] … replaced by Unit 0's fusion-only measurement". The measured figures:

- **Fold at 500k/1w:** 26,174 → 10,299 ms, **−60.7%**. Per row: 52.3 → 20.6 µs.
- **Wall:** 27,275 → 11,326 ms, **−58.5%**.
- **Direction of the plan's error:** it under-estimated the gain by about 4×.
- **Unit 1's expected delta is now:**
  - F1's generated fused step should reach fuseonly's fold, about 10.3 s at 500k/1w, if it produces the same shape as the hand fusion.
  - F3's share on top of that is unknown until Unit 1's leave-one-out switches measure it.
  - At program level, the hand-written rung variant gains nothing over fused: 10,672 against 10,523 ms. That is not F3's compiler rules, so it does not settle F3's share.

### Unit 2's expected delta, restated

- **F2 (fused against fuseonly):** 11,326 → 10,523 ms (−7.1%).
- **In-place stats (inplace against rung):** 10,672 → 10,388 ms (−2.7%).
- **Fold target:** bench_mmap_p's 40.0 ns a row (1w) and 22.7 (4w), plus the compare cost that is still unknown (see above).
- **Wall, by the plan's own formula (PLAN.md:831).** At 500k/1w the non-fold terms are:
  - start-up ≈ 91 ms;
  - slurp 57;
  - split 823;
  - format 52;
  - total about **1,023 ms**, of which split is 80%.

  Wall = that sum + 500k × the fold marginal. At 40 ns that is about 1.04 s [E]. At 500k/4w the same terms sum to about 1,070 ms (start-up 133, slurp 49, split 837, format 51). The 5M terms are not measured (out of memory).
- **Split is the largest remaining term once the fold is fast.** It is what removing main's serial split (`VS_F6_FWD`, §5) would recover.

### F5: the site spelling, and tier 1's gain

- **The faster spelling is `loop`:** 29,718 ms against `reduce` 31,089, medians of 3. The ranges do not overlap (loop max 29,751 < reduce min 29,850).
- **Per PLAN.md:440 and :548, `loop` (first/next) is Unit 2's tier-1 spelling.**
- **Tier 1 is slower than vanilla.** The hand site is _slower_ than vanilla: +2,443 ms (+9.0%) for loop, +3,814 ms (+14.0%) for reduce.
  - D-2.3 (PLAN.md:548) estimated tier 1 alone at a single-digit-percent gain at 500k. The measured sign is a loss, so the plan over-estimated tier 1.
- **What these rows do and do not measure:**
  - Both files still fold over `(seq (map parse-line lines))` with `[name t]` destructuring (vanilla_f5_1brc_loop.vs:240-242), which is vanilla's lazy pipeline. So these rows measure the table on top of vanilla's pipeline, not on top of the fused loop.
  - Whether `agg-probe` runs as native code is not verified (no `VS_RUNG=why`).
  - The key is copied with `mmap/bytes!` on every row.

### The door (Unit 2's "before" figure)

**Construction:**

- A `^:long` struct costs **more** to build than a vector: 6,587 against 4,961 ns own, which is +1.6 µs.
- `^:int32` costs 4,549 ns. It is valid at 500k only, because `unchecked-int` wraps.
- W3's static reading of the constructor:
  - each field index is passed as a Double built per construction: 2 `box-i32` + `rt-dbl-bits` per field (macros.vs:1979 `-leg-slab-body`);
  - there is one `lookup-value` of the shape var per construction (the B-2.3 target);
  - today's `-leg-hint-code` (macros.vs:1925-1926) does not read `^:long`, so StatsL's fields are ref fields.
  - These account for StatsL's 54 instructions and 21 calls, against the vector's 13 and 7.

**Reads:** `.-sum` saves 0.14 µs against `nth` (757 against 900 ns own).

The figures agree with W3's earlier single run to within about 7%.

### The compile gap's named cause (Unit 0 item 2)

| Probe                                | Result                                         | Log                                 |
| ------------------------------------ | ---------------------------------------------- | ----------------------------------- |
| P1, `^:redef` on `window->strings`   | compiles                                       | ../gap/p1_redef.compile.log:84      |
| P2, no `sort`                        | still gaps, `V 71 0 1505 vs.jit-wasm/emit-gap` | ../gap/p2_nosort.compile.log:75     |
| P3, the loop in a zero-argument defn | the defn emits; the def gaps at form 72        | ../gap/p3_zeroarg.compile.log:75-76 |

So `sort` is not the cause. The inliner copies the called defn's body, which includes `fmt-tenths` and `round-div` and their `(let [neg (neg? v) …])`, into the def's value init (program_runtime.vs:15886, :15900). `^:redef` turns that template-making off (:15912).

Smallest reproducer: `(def e (let [b (zero? 5)] b))` (../gap/mini/r2_let_zero.vs).

- With `VS_UNI_FRAME=why` it prints `UNI-GAP w5-coerce #object[] -> 127` (mini/r2_let_zero.why.log).
- With `VS_UNI_FRAME=bytes` it compiles (mini/r2_let_zero.bytes.log).

**The cause:**

- In the DSL backend's value-position arm of `d-emit-call-cmp`, vs/src/vs/wasm/backend.vs:2056 reads `(jw/w5-rung-test? node env) (d-rung-test cx node env)`. It returns a bare form where the value walk expects a `[form mt]` pair.
- `d-coerce`'s `:else` then gaps.
- The byte emitter's twin answers `(do (w5-emit-rung-test mb node env) 0x7f)` (vs/src/vs/jit_wasm.vs:7269-7272).
- Only a value def fails as a whole form, because a value def has no byte-emitter frame to fall back to.

**The producer fix:**

- It is one line: `(cu/pair (d-rung-test cx node env) 0x7f)` at backend.vs:2056.
- It was named before Unit 1 freezes, so under rule 22 it goes on Unit 1's frozen list ("Unit 0's compile-gap producer fix", PLAN.md:631). It needs a records landing.
- Its tests are r2 (prints `false`) and r5 (prints `1`).
- The compiler was not edited in Unit 0. The bench programs sidestep the gap by moving the output into `(defn print-out [w] …)`.

### The collision result (Unit 0 item 7)

`../collide.py` mirrors the bench hash (bench_mmap.vs and cfast.c:44-54). It found four pairs with equal (hash, length) and different bytes; ../collide.pairs.txt lists them.

- They cover the masked last word, a first-word mismatch on a name longer than 8 bytes, a one-word name, and a last word of exactly 8 bytes.
- Each pair's second name first appears after worker 0's quarter, so `merge-window` must insert and compare it.

Results:

- Both fixed benches keep all **25 stations**, IDENTICAL to collide.expected.txt at 1 and 4 workers, 3 of 3.
- The control without the compare (bench_mmap_p) merges the pairs into **21 stations**. At 4w it also prints 44 NUL bytes.
- cfast at 1 and 4 workers is byte-identical to collide.expected.txt.

The file separates a bench with the compare from one without it, and the compare keeps the two stations separate. This passes the plan's test at PLAN.md:611.

### The stack A/B verdict (Unit 0 item 5)

**`-W max-wasm-stack` does not explain u1m's 5.3 s gap.**

- The two arms overlap: with the flag 26,505-27,315 ms, without it 26,503-27,303 ms. The medians are 27,275 and 26,660.
- Both u1m's recipe (/home/user/b1work/u1m/run.sh:4) and run2's (/home/user/b1work/fastpath/run2.sh:8) already passed the flag. So it was never a difference between them, and REPORT.md:36's candidate is ruled out.

**Today's runs match run2, not u1m:**

- On the same pair and byte-identical binary, today's six default-recipe runs fall between 26.5 and 27.3 s. That matches run2's 27.9 s, not u1m's 33,097-33,492 ms (/home/user/b1work/u1m/run.log:32-34).
- The best setting shows the same gap: 20,739 ms today against u1m's 27.39 s (REPORT.md:31).

**What does not explain it:**

- A cold cache: u1m's first run was not its slowest.
- Load: today's A/B started at a _higher_ load than u1m's (corrections above).

**Cause: don't know.**

**The recipe settings, fixed from these measurements:**

- **Default:** `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864`. The flag is kept because it is harmless, and vs-mesh sets 64 MiB itself (term/hosts/wasmtime/vs-mesh:60, :184).
- **Best:** the default plus `-C inlining=y --env VS_TALLY_FLUSH=batched --env VS_EEK=skip-when-ks-off` (../run.sh:65). It measured **20,739 ms against 27,275 (−24%)** at 500k/1w.

### Vanilla at 4 workers

22,173 ms at 500k against 27,275 at 1w. With 250,000 chunk-lines there are only 2 chunks at 500k, so at most 2 workers fold. The 4w figure is a 2-way figure at this size.

## What failed or was not done

- **5M for the whole vanilla family.** vanilla at 1w and 4w and all six variants exited rc 134, out of slab, after 19-42 s. Their marginals are not measurable on this pair; 500k substitutes are given. Each was run once at 5M.
- **The fixed benches' native loop.** bench_mmap and bench_stream with the compare are correct but fall off native code: 34,222 and 33,091 ns a row at 1w. The construct responsible, within bench_mmap.vs:99-124, is not isolated. No fix was made, because Unit 0 measures only.
- **u1m's 5.3 s gap is unexplained.** The flag is ruled out, and today's runs of the same binary reproduce run2's 27 s.
- **A process defect in ../run.sh, fixed mid-run.**
  - `row`'s loop variable `i` was not local, so the no-flag A/B runs r2 and r3 were skipped on the first pass.
  - They ran later, back to back (part2.log, 00:31:36-00:32:31 ET), after the "best" runs.
  - So the A/B is interleaved only for its first pair.
- **Single runs.**
  - The 1k figures for the variants are single warm runs.
  - bench_mmap_p on collide.txt is one run per worker count, as a control.
  - The variants were run at 1w only, as the brief asked.
- **The door ran on a loaded box** (1-min load 3.69 at its start, part1.log), because of this run's own preceding 4-worker work.
- **A mid-run commit.** runs/bench_mmap-1w-m5-3.{out,err} was committed by the orchestrator mid-run. The working-tree copy is the finished run (wall_ms=172681).

## Files

All under `/home/user/wt-1brc/vs/bench/runs-2026-11-06/u0/`:

**Bench and variant sources:**

- edited benches: `vs/bench/1brc/bench_mmap.vs` and `vs/bench/1brc/bench_stream.vs`;
- the six variants: `vanilla_{fuseonly,fused,rung,inplace}_1brc.vs` and `vanilla_f5_1brc_{loop,reduce}.vs`.

**Tooling:**

- `build.sh` and `run.sh`;
- `summ.py`, `scanrows_calls.py` and `count_instrs.py`;
- `collide.py`, with `collide.txt`, `collide.expected.txt` and `collide.pairs.txt`;
- `w2_check.sh`.

**Other inputs:**

- `door_bench.vs`;
- `gap/`: the probes, mini reproducers and `summary.tsv`.

**Logs:**

- `runs/`: rows.log, part{1,2,3}.log, build.log, build/, summary.txt, marginal.txt, door.summary.txt, diag/, and the per-run .out/.err files.
