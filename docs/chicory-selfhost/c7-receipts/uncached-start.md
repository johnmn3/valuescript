# Uncached-start breakdown (`aot/out/vs` vs `bin/vs`, 2026-11-24 22:47–22:52 ET)

Measured on the shared 4-core box (`claude/zealous-lamport-t99phl`, `5a4f89bac8` / tree with `front.wasm` seed `7cf0791a` predating `src/vs/main/*.vs` tip `90f84b8b`). Private empty caches (`/workspace/c7-cache/cold-wt` and `/workspace/c7-cache/cold-nat`), fixture `/tmp/three.vs` (`1\n2\n3\n`).

## Summary

| runner | cold wall | warm wall | load (before -> after) | cache size |
| --- | ---: | ---: | --- | --- |
| `bin/vs count /tmp/three.vs` | **12.139 s** | **0.579 s** | 1.53 -> ~1.5 | ~16 MB (`cold-wt`) |
| `aot/out/vs count /tmp/three.vs` | **308.195 s** | **0.561 s** | 1.53 -> 7.24 | 740 MB (`cold-nat`) |

Earlier 1,009 s observation (`C7-STATUS.md` / Coordinator 22:11) occurred under heavy concurrent suite/build load; on the quiet box (load 1.53 -> 7.24) the exact same cold path takes **308.2 s**, vs **12.1 s** for `bin/vs` (which pre-compiles `valuescript.wasm` once into wasmtime's code cache) and **~26.4 s** in the earlier cold `bin/vs` record.

## Stage-by-stage breakdown (`cold-nat`, 308.2 s)

Because `cold-nat` started with an empty `VS_AOT_CACHE` / `XDG_CACHE_HOME`, `vs.c` found no `<cache>/front/front.wasm` + `front.sources` and rebuilt `front.wasm` (`90f84b8b`) from the committed seed `src/vs/main/front.wasm` (`7cf0791a`), triggering **7 native module builds** (Endive + ModC emit + `cc`/`ld`) plus wasm execution in the seed/builder:

| # | key prefix | module (`module` sha prefix, `names` sha prefix) | C files | `.so` size | emit C | cc + link | total stage (with preceding wasm work) |
| --- | --- | --- | ---: | ---: | ---: | ---: | --- |
| 1 | `02325fb4` | seed `src/vs/main/front.wasm` (`7cf0791a`, `833460c5`) | 1,095 | 12.5 MB | 4.0 s | 21.3 s | **25.3 s** (22:47:07 -> 22:47:32) |
| 2 | `16a07da0` | `valuescript.wasm` (`a1e26109`, `0c2c5096`) | 979 | 35.8 MB | 8.3 s | 73.2 s | **108.9 s** (incl. ~27.4 s seed `--print-sources` + javac ModC) |
| 3 | `4d934224` | `valuescript-core+rx+lib.wasm` (`7d1f7fc4`, `d9c46a5d`) | 527 | 11.0 MB | 2.7 s | 16.1 s | **82.9 s** (incl. ~64.1 s builder linking `core+rx+lib`) |
| 4 | `ccebede6` | `valuescript-core+lib.wasm` (`c0c0fae2`, `bdf66de5`) | 527 | 9.6 MB | 3.0 s | 3.8 s | **~42 s** (incl. ~35 s linking `core+lib`) |
| 5 | `a09198c2` | `attach-sourcemap` named (`d73255cd`, `69c5c296`) | 571 | 4.9 MB | 1.5 s | 7.4 s | **8.9 s** (tool validate build in seed) |
| 6 | `a35182ec` | `attach-sourcemap` unnamed (`d73255cd`, `-`) | 9 | 4.5 MB | 1.1 s | 7.6 s | **8.7 s** (seed left `attach-sourcemap.names` behind) |
| 7 | `4bd1cf31` | rebuilt `front.wasm` (`90f84b8b`, `1753e824`) | 1,162 | 15.2 MB | 3.0 s | 16.5 s | **~30 s** (compile `front.vs` + emit + cc + link + `count`) |

## Where the time goes

1. **Per-module native object builds (Endive/ModC + `cc`/`ld`):** **~169.5 s (~55%)** across the 7 modules (`23.6 s` C emit + `145.9 s` `cc`/link, incl. Endive jar fetch/compile). Even `src/vs/main/front.wasm` and `src/vs/kernel/wasm/valuescript.wasm` — fixed binaries in git — were compiled from scratch via Endive + `cc`.
2. **Front rebuild from stale seed (`src/vs/main/front.wasm` `7cf0791a` != `90f84b8b`):** **~138.7 s (~45%)** of wasm execution (`--print-sources`, linking `core+rx+lib` and `core+lib`, compiling `attach-sourcemap.vs` and `front.vs`, plus `attach-sourcemap` building twice because the old seed did not preserve `.names` beside the cached tool).
3. **Actual `count /tmp/three.vs` work once warm:** **0.561 s** (`bin/vs`: **0.579 s**).

## Conclusion

The cold-start bottleneck is split almost evenly between **(a) rebuilding 7 `.so` modules locally via Endive + `cc` (~170 s)** and **(b) rebuilding `front.wasm` from a stale seed on an empty cache (~139 s)**. Reusing `vs-aot`'s existing content-addressed layout (`<key>/<HOST>.<recipe8>/module.so`) as a prebuilt/fetched object store (`VS_AOT_STORE`, local dir or URL via `curl`) eliminates per-module Endive + `cc` builds for shipped/shared modules, and keeping `src/vs/main/front.wasm` current (with a relative `front.sources` manifest) avoids the front rebuild altogether on a clean checkout.
