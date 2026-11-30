# TD-9 PERF: scoreboard rows 5, 9 and 15 (the rows pending the embedder and native host), on the native front

**Run:** 2026-11-30, 6:25–6:32 AM ET. Branch `claude/perf-native-rows`; the harness is at `a19347a607`, cut from
integration `9c8cd10153`. Raw logs are in `runs-2026-11-30/`. Every REP line carries load1 at its start and end, the
wall time, the exit code, and the process tree's peak threads.

- **Machine (`machine.txt`, read firsthand):** the grok box `grok-bot-vm-524857728`, 8 cores (Intel Xeon), 16 GB,
  wasmtime 45.0.1.
- **Load:** load1 was 5.5–8.0 throughout. The G0.1 pipeline (pid 270733, m818 n24-flags) ran concurrently and was
  not touched.
- **Builds, by the repo's own non-Bazel routes:**
  - The C embedder: `term/hosts/c/build`, against the cached wasmtime 45.0.1 c-api, giving `term/hosts/c/vs-embed`.
  - The native front: `cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c &&
    spike/chicory-selfhost/aot/out/build`, giving vs, vs-aot, vs-load, vs-interp, vs-embed-native and the rest
    (13 s, rc 0). `bin/vs` then execs the native front, as its "THE FLIP" note says.
  - Nothing needed installing; the c-api tarball was already cached in `~/.cache/vs-hosts`.
- **Dev image:** the landed `src/vs/kernel/wasm/valuescript-dev.wasm`, key `f7a16406d0478f27-b5ccd216bf310933`. That is
  the same builder as Perf-C's perfc/base.

## Row 15: linker latency p95 (gate ≤ 250 ms, every edit < 1,000 ms)

The command, run from `/workspace/perf-native`, three processes. `link-latency.wasm` is `toolchain/link-latency.vs`
compiled with `VS_ENGINE=wasmtime bin/vs compile`; Perf-C's row names it check-link-latency.

```
spike/chicory-selfhost/aot/out/vs-aot --host --inherit-env --dir /::/ /workspace/perf-tmp/link-latency.wasm \
  --root /workspace/perf-native --embed /workspace/perf-native/term/hosts/c/vs-embed --work /workspace/perf-tmp/ll-work
```

| process | load1 start → end | right | total p95 (ms) | max (ms) | mini p95 | pathlast p95 | verdict |
| --- | --- | --- | ---: | ---: | ---: | ---: | --- |
| 1 (compiles dev.cwasm first; wall 61.1 s) | 6.86 → 8.00 | 80/80 | 166.1 | 196.9 | 131.1 | 175.1 | GREEN |
| 2 (wall 11.9 s) | 8.00 → 7.39 | 80/80 | 187.5 | 301.8 | 110.3 | 196.0 | GREEN |
| 3 (wall 11.9 s) | 7.39 → 7.31 | 80/80 | 168.7 | 203.6 | 139.1 | 170.9 | GREEN |

**Row 15: median p95 168.7 ms (166.1–187.5); max 196.9–301.8 ms; 80/80 right and GREEN in all three.** That is
inside the accepted 160.3 ms band's machine class (an 8-CPU box) despite load 7–8, with 62 ms of margin under the
gate. Perf-C's 4-core `vm` read 232.0 ms.

## Rows 5 and 9: parfuse at 4 workers, and the native `vs run --workers N` thread count

The command, run from `/workspace/perf-native` with `VS_MESH_RUN_CACHE_SKIP=1` (Perf-C's run-cache trap avoided),
three processes per worker count. It is Perf-C's probe `bench/perfc/par_rows.vs`, byte-identical to perfc/base
f5f4630e73.

```
bin/vs run --workers 1 bench/perfc/par_rows.vs 2000000 3
bin/vs run --workers 4 bench/perfc/par_rows.vs 2000000 3
```

Cells are ns per element: the median of the three per-process medians, then the min–max over every timed run of
all three processes. The last column is the 1-worker median divided by the 4-worker median.

| row (n = 2,000,000; the vector rows 200,000) | native, 1 worker | native, 4 workers | 4-worker speed-up |
| --- | ---: | ---: | ---: |
| `(reduce + 0 (map f (range n)))` | 1,129.8 (1,084.7–4,031.0) | 1,062.3 (1,045.8–1,182.9) | 1.06× |
| map → filter → map → `reduce +` | 565.0 (550.8–626.0) | 558.7 (545.6–625.5) | 1.01× |
| count sink | 531.8 (508.8–552.7) | 240.6 (236.1–284.1) | **2.21×** |
| `(reduce max 0 (map f …))` | 748.6 (737.7–847.6) | 733.1 (721.5–791.4) | 1.02× |
| a local-closing stage | 551.3 (548.3–602.7) | 559.0 (536.7–581.2) | 0.99× |
| transduce | 302.3 (290.1–326.6) | 294.0 (282.3–333.8) | 1.03× |
| `(reduce + 0 (map f v))`, vector | 1,307.6 (1,272.5–1,425.5) | 1,909.7 (1,828.5–2,043.0) | **0.68×** |
| the same, an order-kept F | 1,630.0 (1,598.1–1,842.3) | 2,159.3 (2,102.9–2,262.2) | **0.75×** |

All three processes of each side printed the same answers (`DONE`, exit 0). Load1 was 5.68–6.45 on the 1-worker
side and 5.70–6.58 on the 4-worker side. Process walls (rep 0 includes the compile): 1 worker 72.5 · 33.3 · 33.1 s;
4 workers 106.9 · 31.5 · 31.5 s.

**Row 5 does not reproduce: 1.6–1.9× at 4 workers holds for none of the parfuse rows on integration's native front.**
- The range rows gain 0.99–1.06×.
- Only the count sink splits (2.21×).
- The vector rows are 1.3–1.5× slower at 4 workers.

This is the same shape Perf-C's §8 found on the wasmtime leg and attributed to CORRECTION 1's boxed PAR seed. It
is now confirmed on the native host, with three processes a side.

**Row 9: native `vs run --workers 4` does not run on one thread.** The process tree's peak thread count (sampled
every 100 ms, `/proc/<pid>/status` Threads):

| | process 1 | process 2 | process 3 |
| --- | --- | --- | --- |
| `--workers 4` | `vs-embed-native` 7, `vs-load` 4 (plus the compile's cc/java) | `vs-embed-native` 7, `vs-load` 2, `vs` 1 | `vs-embed-native` 7, `vs-load` 2, `vs` 1 |
| `--workers 1` | `vs-load` 4, `vs-interp` 3 (plus the compile's) | `vs-load` 4, `vs` 1 (no embedder) | `vs-load` 4, `vs` 1 |

So the 4-worker run executes in `vs-embed-native` with 7 threads, in all three processes. Perf-B's defect (a native
`vs run --workers N` on one thread) is gone on integration.

What was not measured: these are thread counts, not threads busy. Per-thread CPU was not sampled. The count sink's
2.21× says at least two threads did useful work there, and the flat range rows say the split's slices did not
help them.

## Open

- **The native front's compile `-o` failed once.** `bin/vs compile toolchain/link-latency.vs -o
  /workspace/perf-tmp/link-latency.wasm` on the native front printed `vs: compile: cannot write …` after 85 s.
  - The same command with `VS_ENGINE=wasmtime` wrote the file.
  - I have not reproduced it a second time or diagnosed it. /workspace was 96% full at the time, with 5.4 G free.
- **Busy-thread sampling** (per-thread CPU) for row 9 is not done, if Perf-C wants busy threads rather than the
  thread count.
