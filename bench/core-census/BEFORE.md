# Core-census perf benchmarks — "before" numbers

Measured 2026-10-11 on j.slaa.us (shared 4-core box) by the core-census test-implementation
work,. Method per plan §Fixtures (F-PERF): every
CC-PERF benchmark runs 3×, reports the median, states ratios never absolutes.

Six of the ten features are entirely absent, so their "before" is the verified
`SIG-UNRESOLVED` (feature missing). Four have a runnable serial fallback / reference that
was measured now — the "after" run compares against these.

## Absent features ("before" = SIG-UNRESOLVED, verified 2026-10-11)

| Benchmark             | Harness                    | Before                                                                                                                                                                                                                                                                                                                   |
| --------------------- | -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| CC-PERF-STREAM-TPUT   | `cc_perf_stream_tput.vs`   | absent: `stream`, `>!!`, `<!!` SIG-UNRESOLVED                                                                                                                                                                                                                                                                            |
| CC-PERF-STREAM-OFFER  | `cc_perf_stream_offer.vs`  | absent: `stream`, `offer!`, `<!!` SIG-UNRESOLVED                                                                                                                                                                                                                                                                         |
| CC-PERF-WAITANY-LAT   | `cc_perf_waitany_lat.vs`   | absent: `waitable-set`, `wait-any` SIG-UNRESOLVED                                                                                                                                                                                                                                                                        |
| CC-PERF-WAITALL-SCALE | `cc_perf_waitall_scale.vs` | absent: `waitable-set`, `wait-all` SIG-UNRESOLVED                                                                                                                                                                                                                                                                        |
| CC-PERF-POOL-REUSE    | `cc_perf_pool_reuse.vs`    | absent: `thread-configure-pool`, `thread-pcalls` SIG-UNRESOLVED                                                                                                                                                                                                                                                          |
| CC-PERF-PCALLS-SCALE  | `cc_perf_pcalls_scale.vs`  | absent: `thread-configure-pool`, `thread-pcalls` SIG-UNRESOLVED                                                                                                                                                                                                                                                          |
| CC-PERF-MEM-NARROW    | `cc_perf_mem_narrow.vs`    | absent: narrow `wasm-memory-read/write-u8/s8/u16/s16/u64/s64` SIG-UNRESOLVED. No wide-op "before" recorded: the wide ops resolve in user code but there is no safe user-level scratch region to benchmark them against (first 64KiB is runtime metadata; past it is slab-managed). The "after" run measures both halves. |

## Measured fallbacks / references ("before" numbers)

### CC-PERF-PARXF — sequential baseline

`par-xf-apply` absent. Harness `cc_perf_parxf.vs` measures the sequential equivalent
`(into [] (sequence (comp (map inc) (filter odd?)) (vec (range 1e5))))` — the denominator
of the future speedup ratio (target: ≥ 2.5× at 4 workers).

| run        | ms (median of 3 inner) |
| ---------- | ---------------------- |
| 1          | 3016.3                 |
| 2          | 2715.8                 |
| 3          | 1939.2                 |
| **median** | **2715.8 ms**          |

Checksum 2500000000 on all runs (result-correct). NOTE: 1e5 elements, not the plan's 1e6 —
a 1e6-element input vector plus its transduced output exhausts the default slab
("no memory left in the slab, building a vector"). Scale the "after" run identically.

### CC-PERF-AUTO-FUSE — hand-fused baseline

`auto>>` absent. Harness `cc_perf_auto_fuse.vs` measures the hand-fused
`(reduce + (sequence (comp (map inc) (filter odd?)) (range 1e5)))` — the "after" macro
must land within 1.1× of this (target).

| run        | ms (median of 3 inner) |
| ---------- | ---------------------- |
| 1          | 356.85                 |
| 2          | 322.79                 |
| 3          | 316.61                 |
| **median** | **322.79 ms**          |

Checksum 2500000000 on all runs. Same 1e5-element note as above. (The hand-fused
reduce/sequence at 322.79 ms is ~8.4× faster than the into-vector sequential at
2715.8 ms — no result-vector allocation.)

### CC-PERF-FILEBYTES — OS reference + slurp fallback

`file-bytes` absent. Target: within 2× of the OS read rate (single bulk read).

OS `dd` reference, 100MB zero-filled fixture (`dd if=/dev/zero bs=1M count=100`;
generated locally, never committed):

| run        | rate                            |
| ---------- | ------------------------------- |
| 1          | 4.4 GB/s                        |
| 2          | 1.8 GB/s                        |
| 3          | 1.9 GB/s                        |
| **median** | **1.9 GB/s** (≈ 53 ms / 100 MB) |

Closest existing fallback, `slurp`, on the same 100MB file (harness
`cc_perf_filebytes.vs`; string, not bytes — measures whole-file read throughput):

| run        | ms (median of 3 inner) | MB/sec           |
| ---------- | ---------------------- | ---------------- |
| 1          | 479.37                 | 208.6            |
| 2          | 436.46                 | 229.1            |
| 3          | 685.55                 | 145.9            |
| **median** | **479.37 ms**          | **208.6 MB/sec** |

So today: `slurp` ≈ 209 MB/sec vs OS ≈ 1.9 GB/s (≈ 9× gap). The "after" `file-bytes`
run must land within 2× of the OS rate, i.e. ≥ ~950 MB/sec.

## How to run the "after" numbers

`vs run vs/bench/core-census/cc_perf_<name>.vs` on j.slaa.us, 3×, median. For the six
absent-feature harnesses the file does not compile until the builtins land — that is
the expected "before". For `cc_perf_filebytes.vs`, unfence the AFTER section in the
file; regenerate the 100MB fixture locally first.
