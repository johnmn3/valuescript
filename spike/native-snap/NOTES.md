# The -e snapshot on the native engine (r8-native-snap)

Landed on `release/r8-clang-wasm` (John 2026-12-01 5:18 PM ET: "Land that on main" — this goes in the same
engine repack as the REPL pack and the zero-compile gate; do not merge until darwin-aarch64 passes
`gate-fresh-clone.sh`). POSIX `snap_kick` / `snap_run` use `eval-snap bake-image`, `vs-aot --build`, and
`vs-load --image` (optional `--image-hot`). Windows, or a kick that only built `snap.cwasm`, keeps wasmtime.
A packed `snap.img` may bake CI ROOT, so a fresh clone's first `-e` is still `eval_any_run`; the kick is local.

Original brief (John 4:52 PM ET): run the -e snapshot in our own native AOT runtime (vs-load + a module.so) instead of
`wasmtime run snap.cwasm`; goal warm `-e` <= 20 MB peak RSS and <= 15 ms on linux-x86_64, identical output.

## What it is

1. `eval-snap bake-image <eval-any.wasm> <names> <dump> <out.wasm>` (toolchain/eval-snap.vs): the baked module
   without the dump's segments and without memory.init — `_start` loads the mutable globals back from the block at
   `n` and starts after the snap point. The dump itself is the memory image (`[0, n)` then the globals block).
2. `vs-load --image <dump>` (aot/vs-load.c): after the module's init, the image is mmap'd MAP_PRIVATE|MAP_FIXED over
   memory 0. Copy-on-write: a run pays only for the pages it touches. A sparse copy of the dump is 14 MB on disk
   (62 MB apparent).
3. `vs-load --image-hot <file>`: the pages most probe forms touch, each faulted first as a WRITE (atomic OR of 0), so
   it is one private page and not a read fault that maps up to 15 cached neighbours too (the kernel's 64 KiB
   fault-around). 721 pages (2.8 MB) for this snapshot.
4. Hot-first code layout: the module's C compiled with -ffunction-sections -fdata-sections and linked by lld with
   --symbol-ordering-file (the functions and data the probe forms touch, first). Page faults on text map 64 KiB
   windows; with the hot code contiguous those windows are mostly hot.

## Measured (linux-x86_64 box, warm page cache, `(+ 1 2 6)`, 2026-12-01 ~5:10 PM ET)

| run | peak RSS (time -v, median of 5) | wall (hyperfine -N, 100 runs) |
|---|---|---|
| wasmtime run snap.cwasm (as shipped) | 63.5 MB | 23.0 ms |
| wasmtime + snap-cow.patch (active segments, dense CoW image) | 43.0 MB | 14.6 ms |
| vs-load --image, module.so as vs-aot builds it | 24.8 MB | 7.7 ms |
| + hot-first link order | 18.0 MB | 7.6 ms |
| + --image-hot (write-faulted hot pages) | 13.4 MB | 8.1 ms |

Outputs (stdout, stderr, exit code) identical to the shipped wasmtime snapshot on 28 forms (proto/ harness).
Forms outside the probe set: 15-16.6 MB with everything on.

Floor (fault-around set to 4 KiB, i.e. only pages truly touched): 9.4 MB = code ~3.2, image ~2.7, module rodata
~1.2, libc/ld/libm/sqlite ~2.5, anon ~0.9.

## Why packed eval-any is slow and big

eval-any runs every namespace's init before the form: vs-load alone 0.21 s and 38.5 MB (17.5 MB of heap built in
linear memory by init, 15.9 MB of module text touched by it). Through vs-aot each call also runs `cc-wasm-boot
--version` (clang.wasm under wasmtime, ~30 ms, 79 MB peak) only to name the object recipe: that is the path's
70-79 MB peak. A 1.9 s figure seen earlier came from runs that re-extracted eval-any's 32 MB module.so from the
packed store (tar + zstd children) on each call, a cache-key miss, not from eval itself.

## Landing (one engine repack, after the current repin)

- vs.c snap_kick: after the dump, `bake-image`, `vs-aot --build` the baked module (named build: every file but
  `_start`'s is an object-cache hit against eval-any's objects; packing eval-any's objects or building them once
  per engine is needed, or the first snapshot costs a full ~1,300-file compile), write the dump sparse as
  `snap.img`, run the probe forms with page tracing to write `snap.hot` (and the symbol order for the link).
- vs.c snap_run: exec `out/vs-load --image snap.img --image-hot snap.hot <module.so> <snap.wasm>` directly — not
  through vs-aot (its recipe probe is the 79 MB clang.wasm run) and not wasmtime.
- vs-aot: -ffunction-sections/-fdata-sections in COMP_FLAGS (a new recipe: every object recompiles once) and an
  optional ordering file at link (lld --symbol-ordering-file; Apple ld64 -order_file; link.exe /ORDER).
- macOS: same mmap/CoW; no Linux fault-around, so the hot-page/order wins are expected to be smaller there and need
  measuring on John's Mac. Windows: MapViewOfFile with FILE_MAP_COPY over the reserved window (vs-load's Windows
  memory reservation differs).
- Page tracing for snap.hot needs /proc/self/pagemap and a cold page cache (posix_fadvise DONTNEED + MADV_RANDOM);
  proto/ has the harness (pm.c, pm2.c, cold.py, order.py). mkimg.py is the Python stand-in used before bake-image
  compiled; the pipeline itself takes no Python.
