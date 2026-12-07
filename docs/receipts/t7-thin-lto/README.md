# T7: thin LTO in the native build (vs-aot), through clang.wasm + lld.wasm

Box: 8-core Xeon, 16 GB, linux-x86_64, the pinned `cc-wasm-boot` (clang 22.1.6 + lld as wasm). Base: main
`3cdc3696e75`. Program: prim_rows (scoreboard rows, 563 C files in its module). Raw files in `raw/`. 2026-12-05 ET.

## What changed (src/engine/aot/vs-aot.c)

Under `cc-wasm-boot` each file compiles to ThinLTO bitcode (cached per file as before), lld writes one index per
object (`--thinlto-index-only`, < 1 s for 563 files), and each object's backend is its own clang process, `jobs`
at a time, cached by its index bytes (`<objcache>/thin/<key>.o`). Import limit 30 instructions
(`VS_AOT_LTO_IMPORT`). `VS_AOT_LTO=0` restores the per-file build; `VS_AOT_LTO=thin` forces it under another clang
+ lld. On by default on Linux only (macOS asks with `VS_AOT_LTO=thin` until ld64.lld's distributed thin link is measured there); off at -O0, on Windows, and under any other compiler (so the CI packs, built with the runner's host cc, are
unchanged). In the recipe when on, so its objects and module.so have their own keys.

lld's in-process thin link (coord/lever-t7's shape) was 259 s on 563 files under lld.wasm (no WASI threads): a first
build minutes slower. The distributed form runs the backends on every core.

## Native A/B, scoreboard rows (prim_rows 100000, VS_MAX_THREADS=1, warm caches, each arm built by its own vs-aot)

| row | -O2 per file (ns/op, med, runs 1/2) | thin LTO (ns/op, med, runs 1/2) | thin/base |
|---|---|---|---|
| long-add | 0.50887 / 0.50885 | 0.5071 / 0.89815 | 1.326 |
| double-add | 0.50842 / 0.50864 | 0.52515 / 0.55496 | 1.062 |
| double-mul-add | 1.75794 / 1.75746 | 1.75761 / 2.28516 | 1.140 |
| double-cmp | 1.76771 / 1.86152 | 1.7662 / 2.14591 | 1.073 |
| defn-call-long | 0.50845 / 0.50854 | 0.50801 / 0.84796 | 1.291 |
| defn-call-double | 1.75765 / 1.99694 | 1.89433 / 1.93315 | 1.021 |
| closure-call | 0.51712 / 0.54706 | 0.51177 / 1.09351 | 1.406 |
| hof-call | 0.50873 / 0.50868 | 0.50689 / 0.83201 | 1.277 |
| protocol-mono | 396.588 / 414.367 | 284.178 / 309.801 | 0.732 |
| protocol-bi | 398.542 / 413.523 | 294.297 / 299.757 | 0.732 |
| multimethod-call | 5856.37 / 6898.54 | 4641.75 / 4709.37 | 0.736 |
| kw-lookup | 243.317 / 260.028 | 150.706 / 151.719 | 0.601 |
| map-get-int | 810.53 / 879.229 | 655.458 / 620.495 | 0.755 |
| map-assoc | 1723.48 / 1705.91 | 1337.25 / 1332.44 | 0.778 |
| vec-nth | 126.048 / 141.369 | 85.6667 / 85.8495 | 0.642 |
| vec-conj | 625.513 / 697.688 | 501.946 / 499.407 | 0.758 |
| vec-assoc | 973.682 / 1021.76 | 731.529 / 712.834 | 0.724 |
| record-field | 145.998 / 161.951 | 101.062 / 104.368 | 0.668 |
| record-new | 1668.07 / 1754.62 | 1311.47 / 1278.04 | 0.757 |
| str-concat | 861.532 / 847.494 | 629.596 / 624.701 | 0.734 |
| char-scan | 402.402 / 400.613 | 337.824 / 334.344 | 0.837 |
| aget-long | 9.50213 / 9.73287 | 7.54296 / 7.55605 | 0.785 |
| aset-long | 8.25794 / 8.25684 | 7.09638 / 6.85856 | 0.845 |
| list-walk | 853.52 / 853.829 | 654.149 / 660.345 | 0.770 |
| vec-seq-walk | 679.558 / 681.55 | 536.053 / 549.82 | 0.798 |
| vec-reduce | 20.3859 / 20.6997 | 16.4438 / 16.3609 | 0.798 |
| lazy-map-reduce | 1.34007 / 1.35102 | 1.27293 / 1.264 | 0.943 |
| atom-swap | 1999.22 / 2027.38 | 1637.17 / 1720.76 | 0.834 |
| alloc-vec2 | 1811.49 / 1838.24 | 1453.52 / 1516.06 | 0.813 |
| alloc-map2 | 6663.15 / 7093.17 | 5627.89 / 5806.49 | 0.832 |
| kw-eq | 8.44679 / 7.91465 | 6.46053 / 6.63175 | 0.801 |
| stored-record | 3279.8 / 3408.44 | 2775.66 / 2962.95 | 0.858 |
| stored-map2 | 7615.96 / 7682.2 | 6329.38 / 6814.47 | 0.859 |
| stored-vec2 | 5274.72 / 5169.1 | 4434.99 / 4619.18 | 0.867 |
| **geomean (34 rows)** | | | **0.858** |

The same comparison on hand-built modules (lto.sh: same flags, swapped module.so; raw/ab-*): import limit 30 ×0.833 /
×0.813, LLVM's default 100 ×0.800 / ×0.784, 10 ×0.932 / ×0.903. 30 is kept: most of 100's speed for 60% of its backend time.

## Build time (fresh cache, prim_rows; raw/series-1.txt, wall of `bin/vs run`)

| step | -O2 per file | thin LTO |
|---|---|---|
| first build (cold cache, whole program) | 111.9 s, 93.6 s | 110.3 s |
| warm rerun | 0.98 s, 1.00 s | 0.85 s |
| one-function edit | 35.9 s | 43.8 s |
| another program (hello) on the same cache | 14.2 s | 30.6 s |

Compile phase alone (lto.sh, 563 files, 8 jobs): -O2 per file 17.9 s; thin 10.3 s bitcode + 0.5 s index + 24.5 s
backends (39.7 s at import limit 100). A new program pays its backends again (its index differs), so +8 s on an edit
and +16 s on a new program; seconds, not minutes.

## Re-measured 2026-12-06 on main c2b4803b580, through the scoreboard harness (raw-2026-12-06/)

`test/perf/scoreboard/scoreboard.vs --engine native --runs 3`, each arm on a fresh `XDG_CACHE_HOME` (clang.wasm
seeded), same tree and packed front/kernel; base = main's packed `vs-aot`, thin = `vs-aot` built from this commit's
`vs-aot.c`. Order base-1, thin-1, base-2, thin-2, 12:59-1:20 PM ET, the box shared with two other landings (load 6-24).

| | base round 1 | thin round 1 | base round 2 | thin round 2 |
|---|---|---|---|---|
| first build (prim_rows, cold cache) | 100.3 s | 119.8 s | 86.8 s | 117.1 s |
| warm rerun | 0.99 s | 0.88 s | 1.03 s | 0.92 s |
| headline GEOMEAN VS÷JVM (31 rows) | ×9.9 | ×8.2 | ×10.7 | ×6.0 |
| stored GEOMEAN VS÷JVM (3 rows) | ×258.0 | ×212.8 | ×270.8 | ×221.8 |

Native thin/base, same round: 31 rows ×0.778 and ×0.906; stored ×0.811 and ×1.141 (thin-2's allocation rows and the
stored table ran under a load burst: list-walk, vec-seq-walk, alloc-vec2 and the stored rows rose against round 1's
thin by 1.5-2×, while the dispatch and lookup rows held at ×0.70-0.75). First build +19.5 s and +30.3 s: seconds, not
minutes.
