# Design: closing the 1BRC parallel-scaling gap, grounded in VSv1

**Status:** design only (no implementation). Branch `claude/scaling-solutions-design`, base `ad75944fb`
(origin/main). Written 2026-10-11 (US Eastern).

**Problem.** `toolchain/wasm-threads/tests/progs/bench_parallel_wasm.vs` at 500k rows is correct under 1, 2 and 4 workers
(byte-identical 407-station output) but scales _negatively_: 1 worker 4 s, 2 workers 14 s, 4 workers 35 s.
The April JavaScript runtime ("VSv1") scaled a sibling 1BRC program 4.1× on 4 cores at 100k rows; this
program's own April ancestor never produced a parallel result (§0). This document designs one solution
per identified bottleneck, each anchored to what VSv1 actually did and why it worked.

---

## 0. Provenance — what was read, what could not be verified here

**Vocabulary.** Throughout, _VSv1_ is the April 2026 JavaScript-hosted runtime — trunk commit `1b37d45e`
(2026-04-27), the reference `valuescript@ebbdac9e7:bench/VS-PERF-HISTORY-2026-10.md` uses for the same name — plus the three
2026-04-30 commits that produced its 1BRC parallel result (`fe8d1afda`, `0cc11c980`, `67a2cd0d4`).
_VSv2_ is the current wasm runtime (`src/vs/kernel/wasm/*`, `src/vs/*.vs`, `toolchain/wasm-threads/*`).
All five commits are reachable in this clone and every VSv1 citation below is of the form
`<commit>:<path>:<lines>`, read with `git show`.

**What "VSv1 scaled ~4×" actually refers to (verified, two independent readers).** The only recorded
figure is commit `67a2cd0d4`'s message: `valuescript@ebbdac9e7:bench/1brc/idiomatic_1brc_fold.vs` (the auto-par-fuse fold bench,
`pmap-sync` over pool-sized partitions) at **100k rows, 6 warmed workers on a 4-core sandbox: pipe 5.9 s
against 24.4 s serial = 4.1×** (`--no-cache`; 3.5× in mmap mode; 2.0× at 10k rows; 0.6× — slower — at 1k).
The thread-future bench the current wasm bench descends from (`valuescript@ebbdac9e7:bench/1brc/bench_parallel.vs`) has **no
recorded VSv1 scaling number**: `1b37d45e:bench/INVENTORY.md:124-143` marks every 1brc lane "needs-data",
and the April round-5 close-out lists it as "BROKEN_OUTPUT — empty result … returns `{}` — script broken"
(`docs/perf-2026-04-27-round-5-close.md:40, 58`). So the precedent is a 100k-row result on a differently
shaped program, not a 500k-row result on this one; §2.1 and §5 are written to that fact.

**Which version of the bench the headline numbers belong to is not recorded.** The bench was rewritten
on the day of this document: `259c586fa` (2026-10-11 12:02 UTC, "process directly from slurp string,
eliminate 6.8MB int-array copy (fixes 2w OOM)") changed `process-chunk [buf start end]` to `[start end]`,
every `(aget buf i)` to `(byte-at i)`, `(def buf (file-bytes file))` to `(def buf (slurp file))`, and added
the `byte-at` closure over `.charCodeAt`; `ad75944fb` (12:05) is the validation commit. Neither message
carries timings, and no bench doc or perf-history file records 4 s / 14 s / 35 s. Before the rewrite a
byte read was `prog--aget--2` → `rt-aget1`, returning a stored box offset that `file-bytes` had minted once
per byte at load (small values, cache hits) — zero fresh boxes per read — and that version OOM'd at 2 and
4 workers per its own commit message. So the `charCodeAt` boxing component of bottleneck 1 (§3.2, §4.1
step 5) exists only at the tip and is tagged _tip only_; the numeric-tower boxing, the allocator convoy,
the replay and the clock are common to both versions. The brief's measurements should be re-attributed
to a version by whoever holds the measurement log, or re-run (§7).

**Not available on this box, and therefore not re-verified here:**

- The four-agent research reports the task names (`~/workspace/1brc-bottleneck-research/*.md`) do **not
  exist** in this container (`ls` fails; nothing matching is committed on any fetched branch). The
  measured figures quoted from them (48× allocation blowup at 4 workers, 67 MB → 1196 MB, 2.08 clock
  bumps per row, the clock no-op A/B 4.6× → 4.0×) are carried verbatim from the task brief and are
  tagged _(research brief, unverified here)_ wherever used.
- The toolchain was **absent when the first revision was written**; it was installed for the 2026-10-11
  revision (wasmtime 45.0.1, wabt 1.0.39, the `vs` launcher — `scripts/ensure-wasm-toolchain`, now run by
  the session hook). The compiled bench's shape is now **measured**, not inferred — the block below; claims
  that still rest on reading alone keep their _inferred_ tag.
- Rule 19 (estimates carry their basis): every magnitude in §5 names the measurement it rests on.

**Measured on this box (2026-10-11, after the toolchain install; the commands, logs and the compiled
modules are in the session scratchpad, reproducible from the commands named here):**

- `vs compile toolchain/wasm-threads/tests/progs/bench_parallel_wasm.vs` takes 4 s and links over **`valuescript-core.wasm`**
  (the compile receipt's `LINK-TEMPLATE` line), not over the builder `valuescript.wasm`. The core template
  carries 1,580 globals — 395 immutable i32, 68 immutable i64, **1,117 mutable i32** — and exports exactly
  `memory` and `_start`; the builder carries 8,384 (7,235 mutable). Where §3.5 and §4.2 quote the builder's
  figure it is the compiler's own; the program-relevant figure is the core's.
- The compiled bench is 682,343 bytes with 1,700 globals (1,237 mutable i32): the template's 1,117 plus
  **120 leaves of its own**. Its `_start` holds **625 `global.set`s, every one a relocation set** — the 505
  of the template's 1,116 relocations that `lk_init_trim` kept (receipt `I 505 1116 1348 13039`) plus the
  program's 120 — all calling one `leaf.buf` / `leaf.intern` pair (function indices 2091 and 2092), and
  **47 form entries, of which 15 are the template's and precede the program's relocation loop** (the first
  entry follows the first relocation group and precedes the last `global.set`). So §4.2 Option B's publish
  must sit after the last `global.set` (confirmed), and the "different function-index pair" candidate for
  the legacy extractor's failure is refuted on this module.
- **The pre-replacement extractor works on this module.** `transform.py`'s `extract_literal_init` as of
  `923011fcc^`, run on today's `wasm2wat` text of the bench, returns a 625-`global.set` body plus the
  `call boot-init · drop` prefix — the complete relocation set. The commit's stated reason for replaying all
  of `_start` ("stopped at the first non-matching instruction") does not reproduce here, and the core
  artifact it ran against is today's landing (`993c0d272`); the historical cause is **not known**. §4.2
  Option A is therefore the legacy path as it stands, and its first gate is a worker run under either host.
- `transform.py` on the compiled bench: TCB at 17,027,664 (max data end 17,011,268), "worker init globals:
  625", a 697,329-byte threaded module.
- **Bench timings on this box** (500k rows from `valuescript@ebbdac9e7:bench/1brc/generate.js`; the mesh host is `mesh.mjs` under
  Node 24; the gap-analysis agents were running concurrently, load average 7.7–11 on 4 cores, so absolute
  times are inflated against the brief's quiet-box 4 s / 14 s / 35 s): serial under `wasmtime` **14.5 s**;
  mesh 1 worker **9.5 s**; 2 workers **23.8 s and 17.0 s** (two runs); 4 workers: the first run **blocked for
  the full 15-minute ceiling** (3 % CPU, every thread in state S, RSS 1.1 GB, the last output a worker's
  replayed `stations=0`), the second run **36.2 s** with the correct 407 stations. The regression shape the
  brief reports (1 worker < 2 < 4) reproduces; the intermittent 4-worker hang is new information for §4.2
  and §4.5 (a blocked wait, not the allocator convoy — that would spin). Two more facts the runs show:
  each worker printed the replayed program's `{}` and `stations=0` before main's output (29 output lines at
  4 workers against 2 serially — the garbage output of §3.5, reproduced), and each worker warned
  `export 'vec_set_current_thread_id' missing; transient owner guards inactive` (likewise for the
  `vec_transient` and `sarr` setters): the linked program does not carry the three setter exports, so the
  hosts' thread-id stamping (§3.5, §4.2 "the stamps stay host-side") is **inert today**, and §4.3 step 1's
  setter route needs the link to keep and export those functions first.
- **The production Rust host** (`vs/wasm-threads/wasmtime-host`, built here with `cargo build --release`
  in 5 min 14 s against wasmtime 45.0.1) on the same transformed module and input, load average 3–11:
  **1 worker 10.2 s, 2 workers 37.1 s, 4 workers 89.3 s**, every run correct (the result lines are identical
  to the serial run's) and every run preceded by one replayed `{}` / `stations=0` block and three
  missing-setter warnings per worker. The brief's 4 s / 14 s / 35 s shape — each doubling of workers more
  than doubling the wall time — is therefore reproduced on the production host, on today's bench, with a
  tool that can now be re-run after every design step in §5.

What **was** read directly (full citations in each section): the current bench, the worker transform
and both mesh hosts, the kernel allocator, the program runtime's numeric tower, box cache, write-window
clock and var registry, the compiler's numeric routing, the VSv1 thread module, worker bootstrap, JIT
intrinsics, thread-owned allocator, 1BRC bench programs and the pmap-sync commits.

---

## 1. The diagnosis in VSv1 terms (one page)

VSv1 scaled because **its 1BRC hot loops never took a shared lock, compare-and-swap or counter per
row**. Each worker was a separate V8 isolate with its own JS heap. In the thread-future bench
(`bench_parallel.vs` — as written; on that trunk it produced no output, §0) the whole hot loop lived in
that private heap: the file bytes were a Node `Buffer`, the hash table JS arrays, integer arithmetic raw
JS operators on unboxed numbers. In the fold bench that
produced the recorded 4.1× (`idiomatic_1brc_fold.vs`), every row _did_ allocate in the shared slab — a
transient-map `assoc!` and a small map literal per row — but **through the worker's own thread-owned
pages**, so no per-block compare-and-swap was shared with any other thread. In neither bench did a store
bump a shared clock. The shared slab carried what had to cross threads: closure references, per-chunk
results, and (in the fold bench) the per-chunk partial maps. Startup was concurrent and workers
initialised by _attaching_ to main's state, never by re-running the program.

VSv2 inverted every one of those properties without intending to:

| Property               | VSv1 (why it scaled)                                                                                                                                       | VSv2 today (why it collapses)                                                                                                                                                                            |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Per-row integer math   | JS operators, V8 small-int, zero allocation (`1b37d45e:src/vs/jit.js:892-897`)                                                                             | every `*`, `bit-xor`, `bit-and`, `inc` is a numeric-tower call that returns a _boxed_ Long; boxes ≥ 4096 miss the cache and allocate (`program_runtime.vs:3702-3718, 4266-4280, 2501-2507, 15102-15125`) |
| Where allocation lands | per-isolate heap, or the slab through **thread-owned pages** with no compare-and-swap on the allocation path (`1b37d45e:src/vs/eve/thread_alloc.js:14-26`) | every box is a slab block from a **shared** per-class current page with an atomic cursor and a compare-and-swap per claim (`alloc.vs:928-980, 596-660`)                                                  |
| Array stores           | `a[i] = v` inline (`jit.js:947-956`)                                                                                                                       | `aset` first bumps a **single shared 64-bit clock** with an atomic read-modify-write (`core.vs:8667-8668`, `program_runtime.vs:14926-14927`)                                                             |
| Worker init            | attach slab, create per-thread allocator, wait for messages (`thread.js:2196-2217`)                                                                        | replay the whole of `_start`'s initialisation, input `slurp`, merge and the compiler template's own inlined init included (`transform.py:184-231, 320-330`; §3.5)                                        |
| Worker spawn           | all N spawned concurrently (`thread.js:647-660`)                                                                                                           | sequential spawn, per-worker compile, serialised init (`mesh.mjs:60-104`, `main.rs:110-141`)                                                                                                             |

The five designs below restore each property in the current substrate, in the order that moves the
scoreboard fastest (§5). None of them adds JavaScript: every runtime change is `.vs` or WAT in the
kernel, the transform change is Python, and the host change is in the Rust host (`main.rs`). The Node
host `toolchain/wasm-threads/mesh.mjs` is JavaScript the tree's own policy does not admit — run here,
`bash vs/scripts/js-census --check` prints `NOT-ADMITTED other toolchain/wasm-threads/mesh.mjs … FAILED`, and
`CLAUDE.md` says "write no JavaScript" — so this design only _deletes_ from it (§4.5) and adds nothing.

---

## 2. VSv1 reference: what it did and why it worked

This section is the shared evidence base; each design in §4 points back here.

### 2.1 Threading substrate and the 4× result

- **Substrate.** Node `worker_threads`; "Workers share Eve's PagedSlabIO via SharedArrayBuffer. Data passes
  between workers as Ref handles (BlockAddr i32) — zero copy, zero serialization. Atom CAS via
  Atomics.compareExchange on shared root SAB." (`1b37d45e:src/vs/thread.js:1-7`). Each worker is its own
  V8 isolate with a private JS heap; only the slab pages are shared.
- **Spawn.** `getPoolWorker` spawns `availableProcessors()` workers **concurrently** with `Promise.all`
  (`thread.js:647-660`); `spawn` passes the slab transfer config via `workerData`
  (`thread.js:437-449`). The 0cc11c980 fix added `@(thread-warm-pool!)` so a program can block until the
  pool is ready instead of silently running sequentially (`0cc11c980` message, item 1).
- **Shipping a function.** A call ships `{cid, fnSource: f.toString(), closure: [...serialised refs],
  args}` (`thread.js:536-549`); the worker reconstructs it with `new Function('$','$ns','__closure__', …)`
  and caches by CID (`thread.js:1637-1663`). Core built-ins are short-circuited to the worker's own
  runtime table (`0cc11c980`, item 2). Slab values cross as `{__ref: {pageCIDHex, offset}}`
  (`thread.js:571-580`).
- **Chunking.** The async `pmap` materialises each chunk as a slab vector so workers read items through
  shared memory, and dispatches chunks round-robin (`thread.js:1259-1300`). `pmapSync` — the path the
  fold bench used — instead walks the collection once into a JS array and ships each worker's chunk by
  structured clone, `nChunks = min(n, poolSize)` (`67a2cd0d4:src/vs/thread.js:1372-1535`). The measured
  4.1× (§0) came from three fixes in `67a2cd0d4`: partitions sized to the pool —
  `(partition-all (max 1024 (quot (count seed) (available-processors))) seed)` — so a 4-core box ran 4
  main-side merges instead of 98 (`67a2cd0d4:src/vs/macros.js:3105-3124`); removing the workers'
  `resourceLimits`, whose OOM kills had capped parallelism at 2–3 of 4 workers
  (`67a2cd0d4:src/vs/thread.js:482-494`); and O(n) iterator materialisation of the lazy partition seq.
  Per dispatch VSv1 paid real overhead — a page-sync of _every_ slab page before each call
  (`1b37d45e:src/vs/thread.js:183-197`, ≤ 50 ms), closure recompilation from source on every call
  (`:1934-1948`) — and won by amortising it over few, large chunks; the current wasm mesh's mailbox
  dispatch is far cheaper and already uses one chunk per worker.
- **Blocking without the event loop.** `pmapSync` had workers post results on a transferred
  `MessageChannel` port _and_ `Atomics.add` a shared counter; main did `Atomics.wait` on the counter and
  drained the ports synchronously with `receiveMessageOnPort` (`fe8d1afda` message). The current wasm
  mesh's mailbox + `memory.atomic.wait32` is the same shape and is **not** a bottleneck (the brief
  exonerates it; nothing below touches it).

### 2.2 Worker initialisation: attach, do not replay

A Node worker's bootstrap is `core.initWorker(slabConfig)` with `slabConfig.threadId =
worker_threads.threadId`, then `postMessage({type:'ready'})`, then a message loop
(`1b37d45e:src/vs/thread.js:2196-2242`). `initWorker` attaches the shared slab, sets the Ref slab, loads
the runtime-atom offset the main thread wrote, and returns (`1b37d45e:src/vs/core.js:606-640`). The
worker-side runtime object is created lazily on the first `call` message (`thread.js:1719-1730`). **No
program top-level form runs on a worker** — the worker script is `thread.js` itself and the only data
crossing at spawn is `{slabConfig, notifySab}` (`thread.js:437-451`). How a worker then saw main's
definitions (verified line by line): main's `def`/`defn` is emitted as `$ns["user/NAME"] = …`
(`1b37d45e:src/vs/jit.js:1171-1182`), which `_nsSet` stores into the slab runtime atom's `:ns` map —
storable values directly, functions as a `"__fn:<cid>"` marker plus their JIT-emitted JS text in the
`:fn-source` map (`1b37d45e:src/vs/runtime.js:1676-1690, 1731-1743`). A reference to a global inside a
shipped body is emitted as `$.$ns["user/TABLE-SIZE"]` (`jit.js:851-874`); on the worker that read goes
through `_nsGet`, which falls back to the slab `:ns` map and compiles a `__fn:` marker from `:fn-source`
with `new Function` (`runtime.js:1418-1470`). The worker's runtime is hydrated **eagerly, once**, when it
is created: the tail of `createRuntime` iterates every key of the slab `:ns` map and mirrors it onto the
worker's `$` (`runtime.js:6316-6339`). Workers never write defs back (`$._isWorker` guards,
`runtime.js:1685-1729`). One wrinkle the record carries: unqualified user fns are emitted as a direct
property read `$.<munged>` (`jit.js:868-872`), and on 04-30 those reads were still failing on workers
("f is not a function") until `bc163eb8b` made the worker's `_nsGet` mirror each compiled fn onto
`$[munge(shortName)]` and walked every `:ns` key before invoking a dispatched fn
(`bc163eb8b` message; `67a2cd0d4:src/vs/thread.js:2246-2272`) — the "ns mirror loop on each call" that
`0cc11c980` counts among the per-dispatch overheads. `docs/cross-thread-state-plan.md` (last edited
2026-04-17) is the audit that motivated moving the def registry into the slab; by `1b37d45e` that move
had landed (`runtime.js:1406-1410`: "$ns reads/writes go through the shared slab atom at slot 0"), so the
runtime source, not the plan, is the record of April state.

`bench_parallel.vs` was written to have each worker re-read the _file_ privately
(`(thread-future (fn [] (process-chunk (file-bytes fpath) start end-pos)))`,
`1b37d45e:bench/1brc/bench_parallel.vs:78-89`) — a `readFileSync` into the worker's own heap, not a
replay of the program — but on that trunk it produced no output (§0). The program that did scale read
the file once on main and shipped each worker its partition of lines by structured clone
(`67a2cd0d4:bench/1brc/idiomatic_1brc_fold.vs:79-80`; `67a2cd0d4:src/vs/thread.js:1428-1440`).

### 2.3 Per-byte reads and arithmetic: zero allocation by construction

- `file-bytes` is `_readFileSync(path)` — a Node `Buffer` in the calling isolate's heap
  (`1b37d45e:src/vs/runtime.js:6200`).
- `(aget buf p)` compiles to `buf[p]` (`1b37d45e:src/vs/jit.js:940-946`) and `(aset a i v)` to `(a[i] = v)`
  (`:947-956`); `inc`/`dec` to `(x + 1)`/`(x - 1)` (`:964-975`); `(int x)` to `(x|0)` (`:1029-1034`). The
  intrinsics are emitted unconditionally from `emitCall` for core symbols at the listed arities
  (`:1083-1084`).
- `+ - * / < > bit-and bit-or bit-xor bit-shift-left unsigned-bit-shift-right` compile to the bare JS
  operators via `_INTRINSICS_BINOP` (`jit.js:892-897`). V8 keeps the results as unboxed small integers or
  doubles; no slab, no runtime call, no allocation.
- The slot table was `make-array` — `new Array(n).fill(null)`, JS heap
  (`1b37d45e:src/vs/runtime.js:5432-5437`; `bench_parallel.vs:9-16`) — and the station name was
  `(.toString buf "utf8" lstart p)`, a direct method call producing a JS string (`jit.js:2242-2278`;
  `bench_parallel.vs:52`). `=` / `not=` were the one runtime call per byte, `$._valEq`, an `a === b`
  fast path that allocates nothing (`jit.js:1011-1026`, `runtime.js:1994-1999`). **Per row** nothing
  allocated in the slab; per chunk and per station some things did: `int-array` was slab-backed
  (`V.eveIntArray`, `runtime.js:5438`, `core.js:4480` — one 16 KB class-15 block per chunk behind a
  plain `Ref`), and `js/Array.` / `js/Map.` were rewritten to the slab-backed `$.slabArray` /
  `$.slabMap` (`jit.js:2110-2142`), so the result array, each station entry and the merge map were slab
  allocations. (Two oddities, inferred, not executed: the inlined `sums[idx]` stores landed as
  properties on the JS `Ref` object, not in its slab block, `core.js:889-897`; `let`/`loop` emitted
  IIFEs whose inlining by V8 is unknowable statically, `jit.js:1457-1502, 1936-1987`.)
- In the fold bench, by contrast, each row did `(get acc name)` on a transient slab map, allocated a
  small slab map literal and `assoc!`-ed it (`67a2cd0d4:bench/1brc/idiomatic_1brc_fold.vs:12-32`); every
  one of those allocations went through the worker's own `ThreadAllocator` (`thread_alloc.js:293,
  317-330`). That is the configuration under which 4.1× was measured.

**Semantic note the design must not copy blindly:** VSv1 numbers were JS doubles. `(* (bit-xor h b)
0x01000193)` was _inexact_ past 2^53 and `(unsigned-bit-shift-right x 0)` truncated via ToUint32.
VSv2's numeric tower is Clojure's: exact 64-bit longs with overflow detection (`b1973a4` message). The
unboxing design in §4.1 keeps VSv2's semantics; it only removes the _boxing_ of results, not the
arithmetic contract.

### 2.4 Allocator under contention: thread-owned pages

VSv1's allocator was the eve `ThreadAllocator`: "One `ThreadAllocator` instance per thread per slab …
No CAS on the hot alloc path. No locks. Cross-thread free is a single `add32` on the queue's write cursor
plus a byte write into a slot." (`1b37d45e:src/vs/eve/thread_alloc.js:1-32`). Mechanism:

1. `alloc(size)` drains return queues of owned pages, pops the per-class free list, else bump-allocates
   on an owned page with `ownerBitmapAlloc` — plain byte reads and writes on a page only this thread
   allocates from, with a `knownFull` flag and a per-page cursor (`thread_alloc.js:166-215`;
   `1b37d45e:src/vs/eve/bitmap.js:26-64`).
2. `free(addr)`: if `page.owner === this.threadId`, clear the bit and push to the free list; otherwise
   push the offset onto the page's return queue with one atomic add (`thread_alloc.js:311-345`,
   `:413-433`).
3. The only contended operation is claiming a _page_, once per page, not per block
   (`docs/thread-owned-pages-plan.md:72-110`); page creation itself touches no shared compare-and-swap
   (`1b37d45e:src/vs/eve/page_pool.js:263-291`). Orphaned pages are adopted by a compare-and-swap on the
   page header's owner field when a thread finds none of its own free (`thread_alloc.js:247-273` call
   site, `:509-599` release and adopt).
4. Every slab allocation on a thread went through that thread's allocator: `allocBlockDirect` →
   `threadAlloc` (`1b37d45e:src/vs/eve/alloc.js:262-296, 942-951`); a worker starts with zero owned pages
   and claims its first on its first allocation (`thread_alloc.js:130-158`).

The thread id came from Node (`thread.js:2205-2210`: "Without this, every worker inits at threadId=0 and
parallel allocs from different workers race on the same owned-page lists"). The plan that introduced
this model lists exactly today's VSv2 symptoms as its _before_ state: "Bitmap CAS contention: Every
allocation does `Atomics.compareExchange` on shared bitmap words" and "Slab growth races"
(`docs/thread-owned-pages-plan.md:41-50`).

CLAUDE.md rule 12 names this model as the required shape ("eve uses `{entry, offset}` in
`_myFreeLists[cls]` plus a bitmap bit"); the current kernel already carries its wasm half — see §4.3.

### 2.5 No write clock

VSv1 had no global clock bumped on array stores. Its retirement was an epoch-based retire-tree diff
("Walks old HAMT tree vs new HAMT tree. Where offsets differ … either retire the old node or
immediately free it", `1b37d45e:src/vs/eve/retire.js:1-12`); the write-window clock is a 2026-09/10
VSv2 campaign addition ("THE WRITE WINDOW (campaign remainder, Phase 2)", `program_runtime.vs:14918`).
Verified here: `git grep -i -E "write.?window|storebump|store_bump|win_clock|store.?clock" 1b37d45e --
src/vs` returns nothing, and a verifier's wider search (`writeBarrier`, `storeCounter`, `rt-store`, …
over the 468-file tree) also returned nothing. VSv1's only shared monotonic counters were the global
epoch (incremented per successful atom swap) and the per-epoch reader-count ring, bumped ±1 by
`Atomics.add` in `beginRead`/`endRead` around a runtime-atom read (`1b37d45e:src/vs/eve/epoch.js:1-17,
171-209`) — never on an array store.

---

## 3. VSv2 today: the mechanisms the designs change

### 3.1 The bench and its inner loop

`toolchain/wasm-threads/tests/progs/bench_parallel_wasm.vs`: main does `(def buf (slurp file))` once (line 140), defines
`byte-at` as `(fn [i] (bit-and (.charCodeAt buf i) 255))` (line 143), spawns one `thread-future` per
chunk whose closure calls `(process-chunk s e)` (lines 146-156), joins and merges (159-173). The name
loop per byte is

```clojure
(recur (inc p)
       (bit-and (* (bit-xor h (byte-at p)) 0x01000193) 0xFFFFFFFF))   ; lines 100-102
```

and a row ends with 2–4 `aset`s into `make-array` slots and an `int-array` (lines 79-92).

### 3.2 Numeric routing and boxing

- The analyzer routes every `+ - * inc dec … bit-and bit-or bit-xor … unsigned-bit-shift-right` in a
  user namespace to `vs.core/num-*` (`src/vs/analyzer.vs:6752-6806`, applied through
  `num-core-name` at 6818-6823; landed as `b1973a4`, 2026-10-06). "User namespace" means any whose name
  does not start with `vs.`, `veil.`, `java.`, `clojure.`, `js.` or `goog.` (`text-chars-ns?`,
  `:6687-6691`); the bench has no `ns` form at all, so it is routed.
- `num-mul/2` → `n_arith a b 2 0`; `num-bxor/2`, `num-band/2`, `num-ushr/2` → `n_bitop`
  (`program_runtime.vs:4041, 4282-4288`). Both have an INT32 fast path (`n_arith:3705-3710`,
  `n_bitop:4268-4270`) but **always return through `mk_lng`** (`:2501-2507`): a value in i32 range →
  `cbox_i32`; up to 2^53 → a fresh `runtime_box_f64`; else `mk_lngm`, a fresh marked block.
- `cbox_i32` (`:15102-15125`): `v < 4096` → static table hit; otherwise a 64K-entry direct-mapped cache
  (`bdm`, `:15054-15062`, 512 KB) checked against the box itself; a miss → `runtime_box_i32` →
  `alloc_block 3` (`runtime.vs` `runtime_box_i32`: class 3, a 32-byte block). The cache tables live in
  shared slab memory off header cell 65532 and are filled racily by every thread ("A lazily filled slot
  races benignly across threads", `:15021-15033`).
- Raw scalars below 65536 are themselves the value (`i32p`, `:3640-3646`); everything else is a block.
- Measured cost of a cache-missing box: ~161 ns and 32.3 B retained, never reclaimed in a run
  (`valuescript@ebbdac9e7:bench/VS-PERF-HISTORY-2026-10.md` §"nqueen's memory growth", items 2–4: the `box_big` probe runs
  700 ms / 146 MB on the routed builder against 50 ms / 23.5 MB on the pre-routing builder
  `f87257fc`, whose emitted code kept "the arithmetic inline").
- `.charCodeAt` is a _host-served_ method name (`src/vs/analyzer_scope.vs:535-541`): the call keeps the
  bake's `h.c1` ground row — `ground.json` row 415 `{"leg":"h.c1","name":"charCodeAt","target":"cca"}`.
  The arm is `cca`: `(runtime/runtime_box_i32 (kernel/string_byte_at s (uzp i)))`
  (`program_runtime.vs:7953-7954`; WAT twin `program-runtime.wat:8841-8842`, where `$box_i32` is the raw
  `runtime_box_i32` import, `:107`). So **every byte read allocates a fresh 32-byte block**, bypassing
  `cbox_i32`'s static table even though the value is always < 256. `slen` (`program_runtime.vs:7951-7952`)
  and its non-string twin `$flen` (`program-runtime.wat:5601-5605`) box the same way, but they are the
  `h.g` `length` table arm, not an `h.c1` ground row, and are not on this bench's path (it uses `count`).
- **The backend still has inline arithmetic — it just cannot see routed names.** Its operand machine
  types are exactly four: raw i32 (`0x7f`), raw f64 (`0x7c`), a boxed slab value (`HOST`) and a float box
  (`HOST-F64`) (`src/vs/wasm/backend.vs:34-35, 101-102`); `0x7e` (i64) is spelled by the valtype decoder
  (`:85`) but has no coercion arm (`d-coerce`, `:365-391`), no local type and no emission. The inline arms
  that preceded the routing are present and still serve the language's own namespaces:
  `d-emit-call-arith` (`:1840-1871`, `wasm/+`/`src/vs/wasm/*` at the operands' type), `d-emit-bitwise`
  (`:1807-1812`, raw-i32 `bit-xor`/`bit-and`), `d-emit-call-cmp` (`:1008-1032`). They key on
  `call-core-name` = the callee's full name filtered by `core-name?` (`jit_wasm.vs:57, 12237-12245`), an
  exact match against the roster at header cell 508 (`program_runtime.vs:7930-7948`), which holds bare
  names — `"+"`, `"="`, `"bit-xor"` (`src/vs/core_vars.vs:99, 106, 137`) — and no `vs.core/num-*`. A routed
  callee therefore has core name `""`, every arm misses, and the call lowers to the generic by-name
  crossing `u.d<n>(boxed args…, name)` (`backend.vs:2489-2493`) whose result is `HOST`. Each crossing
  boxes every argument through `d-host-operand` (`:410-421`): an f64 by `box-num-runtime-form`
  (`:326-339`; integral in i32 range → `cbox_i32`, a miss at ≥ 4096 is a block; otherwise
  `leg:runtime.box-f64`, fresh for anything not an integral in [0, 4096), `program_runtime.vs:15126-15137`).
- **Loop locals in a routed namespace are boxed, not f64.** A `loop`/`recur` slot's machine type is the
  widening fixed-point join of its init and every `recur` feed over the lattice "i32 < f64 < float box,
  i32 < offset < float box" (`jit_wasm.vs:3004-3047`); every fn parameter is a slab offset
  (`whost-param-env`, `:10217-10226`). A routed `num-*` call types as a slab offset (`:9530`, verifier
  reading) and the join widens f64 or i32 with an offset to an offset (`w5-join-skip`, `:2178-2190`), so
  the bench's `p`, `i`, `idx` are boxed locals, and `(inc p)` is a by-name crossing whose `mk_lng` result
  at an offset ≥ 4096 is a `bdm` miss — a fresh block per byte. (The self-recursive-fn `pbyte` rule at
  `:1425-1434` is about fn _parameters_, not body-loop slots.) `h` starts as the literal `0x811c9dc5`,
  which `d-emit-literal` types f64 because it is above i32 range (`backend.vs:598-604`), and is fed
  `HOST`; its join **is** the float box — `w5-join-skip` joins an offset feed with an f64 init to
  `HOST-F64` (`jit_wasm.vs:2182-2190`) — so each `recur` normalises the crossing's result
  (`backend.vs:341-349, 384-388`): an INT32 box (a hash below 2^31) becomes a fresh `box_f64`
  (`program_runtime.vs:15127-15131`), a FLOAT64 box passes. An arithmetic result is i32 only when every
  operand is a |v| ≤ 32768 literal (`w5-arith-rt`, `jit_wasm.vs:4258-4286`). Of the two hash literals,
  `0x01000193` is in i32 range and boxes through `cbox_i32` into a stable `bdm` slot (a hit after the
  first miss), while `0xFFFFFFFF` is an f64 form boxed fresh per use through `leg:runtime.box-f64`; the
  literal-row DOUBLE cache at `program_runtime.vs:2861` is the kernel literal rows', not this path.
- **What a crossing costs, and two costs no bottleneck names.** A `u.d<n>` by-name call site is
  `<args> · i32.const <leaf S> · call u.d<n>`, and THE LINK resolves `(S, n)` once, rewriting it to a direct
  `call F` (or an adapter) — not a run-time walk of the closure dispatch chains (`boot.wat:573-575,
  3194-3200`). So each routed `vs.core/num-*` crossing in the bench is one direct wasm call plus its operand
  boxing; the per-op _allocation_, not dispatch, is what the design charges. Two costs sit beside it:
  (i) `byte-at` is a `def`'d fn _value_, applied through a funcref-table row by `call_indirect`
  (`boot.wat:3194-3200`), twice per byte; (ii) every value-position read of a `def`'d constant —
  `TABLE-MASK`, the seven `SLOT-*` indices, about ten per row — is emitted as `call h.V(<interned name>)`
  (`backend.vs:703-720`; the inline-constant probe exists but "A production mb carries neither env",
  `jit_wasm.vs:486-495`), and the bake binds `h.V` to `vars.wat`'s `vr-get`, a **linear scan** of the
  registry rows by interned-name identity, then by content (`vars.wat:3-4, 129-158`); the hashed var-read
  cache `vrc` (`program_runtime.vs:15073-15100`) serves only the fn-value and by-name rows, not this path.
  Neither (i) nor (ii) allocates; both are candidates for the adjacent lever in §4.1 risk (d).
- The tower's own INT32 fast path records what call-per-op costs even without boxing: "MEASURED (chain
  s5, plb2 nqueen 12 — every op a call there): 1846 ms against chain s4's 899" (`program_runtime.vs:3636-3639`).

**Per-row allocation count (two independent static readings; the brief's figure is 50–70).** The inner
loop calls `(byte-at p)` **twice** per byte — once in the `(= (byte-at p) 0x3B)` test
(`bench_parallel_wasm.vs:60-63`) and once in the hash step (`:100-102`) — and `byte-at` is a `def`'d
closure, so each call is a by-name dispatch into the closure chain, then the `h.c1` crossing to `cca`,
then a `num-band` crossing. Per name byte the fresh class-3 blocks are: two `cca` boxes, the `bit-xor`
result (a `bdm` miss or an f64 box), the `*` result (never fits i32), the `0xFFFFFFFF` literal's f64 box,
the `bit-and` result (`bdm` miss), `(inc p)` (`bdm` miss) and the `recur` re-box of `h` into its float-box
slot (about half the bytes) — **≈ 8 per byte** — alongside 9 routed-row calls (direct after the link),
2 `h.c1` crossings and 2 `call_indirect` applications of `byte-at`.
`= … 0x3B` is a cached BOOL (`prog:vs.core/num-equals/2` → `eqv_m` → `box_bool`,
`program_runtime.vs:19699`; the ordered compares are `pcmpf`, `:17364-17374`); `bit-and … 255` and the
small literals hit the static table. The row tail (';' test, sign, digits, newline scan with
`(byte-at i)` + `(inc i)` per byte, `idx`, the running sum ≥ 4096) adds ≈ 22. For a 10-byte name and
"12.3": **≈ 95–100 blocks (~3 KB) per row, with ≈ 130 direct row calls each boxing its operands, ≈ 20
`call_indirect` applications of `byte-at`, ≈ 10 uncached registry scans for the `def`'d constants, and 2
clock bumps on the match path** (8 bumps on a station's first insert, `bench_parallel_wasm.vs:79-86`). This is the static count
the rest of the document quotes; the brief measured 67 MB → 1196 MB, which at 32 B per block is
≈ 35M blocks ≈ 70 per row — the same order, and the exact figure is prototype item 2 in §7. At 500k
rows the static count is ≈ 48M blocks, ≈ 1.5 GB.

### 3.3 Allocation path

`alloc_block(class)` (`src/vs/kernel/wasm/alloc.vs:928-980`): atomic-load the class's **shared**
current page from the slab header's `CUR_PAGE_TABLE` (`:46-48, 366-373`), then `bitmap_alloc(page)`
(`:596-660`): atomic-load the page's `PHV2_NEXT_FIT` word cursor (`:615`), scan words, and claim one bit
with `atomic-rmw-cas` on the 32-block word (`:645-648`); on success atomic-store the cursor (`:648`).
Uncontended that is 3 atomic loads, 1 compare-and-swap and 1 atomic store per block, all on
process-global cells; **a loser re-loads and retries the same word** rather than moving on
(`:653-654`), and every claim writes two shared cache lines — the bitmap word and the 64-byte page header
that holds `NEXT_FIT` next to the read-only fields the scan plain-loads first (`:102-120, 141`). The
header comment is explicit that this is single-thread machinery: "The single-thread `alloc_block` above
maintains a shared `cur_page` table per class — not race-free under concurrent allocation"
(`:982-988`). When the page is full, `scan_pages_for_free` walks every claimed region, takes any
class-matching page **regardless of owner**, and on a hit overwrites the _global_ class slot (`:684-756`,
`:731-736`); `claim_region` bumps the global region counter and may `memory.grow` (`:445-470`);
concurrent slow paths can each mint a page and the last `set_cur_page` wins (`:955-979`).

The owner-page half of VSv1's model is **partly in the kernel and unused by the program runtime**:
`alloc_page_for_thread(class, page_size, owner_id)` stamps `PHV2_OWNER` (`:1016-1050`),
`bitmap_alloc_in_page` / `bitmap_free_in_page` (`:1052-1093`), `read_page_owner` (`:1095-1096`), the
per-page return queue `rq_push` / `rq_read_write` / `rq_set_read` (`:1118-1161`) and
`release_page_ownership` / adoption by compare-and-swap on `PHV2_OWNER` (`:1185-1194`). Two honest
caveats (verifier reading): `bitmap_alloc_in_page` is literally `(bitmap_alloc page)` — the same atomic
compare-and-swap loop — despite its "owner-only (no atomics)" comment (`:994-998, 1052-1053`); and
`rq_push` has **zero callers and no drain routine** anywhere in wasm, and reserves a slot with an atomic
add before plain-storing the entry with no per-slot ready flag (`:1128-1146`). `free_block_off` has no
owner check: every free is an atomic read-modify-write on the target page's word plus an atomic cursor
store, whoever owns the page (`:1662-1672`). The comment's "host side: kernel_thread_alloc.vs"
(`:1012-1013`) names a file that is not in the tree. Nothing in `src`, `test` or `toolchain/wasm-threads`
calls `alloc_page_for_thread`, `read_page_owner`, `rq_push` or `release_page_ownership` (grep, this
session and a verifier's).

Reclamation: commit `87de85192` (2026-10-10) added epoch-based retirement, but the same day
`3c67b0483` reduced `rt_retire_block` to an immediate `(free_block_off off)` — "Simplified to immediate
free; the retire_min_safe_epoch call was trapping. TODO: Re-implement deferred retirement"
(`src/vs/kernel/wasm/retire.vs:293-298`) — and `11815fa87` disabled `retire_sweep`, which now has no
caller; the only callers of the `rt-epoch-*` rows in `core.vs` are the `prog--js--kr-retire_*` interop
shims (`core.vs:8707-8713`), which no program path on this bench reaches, and `thread.vs` has none. So a
committed swap frees replaced nodes at once on the committing thread. Otherwise "every value a program builds … stays allocated until the process exits"
(`docs/architecture.md:72-80`). The bench's hot loop does no swaps, so no worker frees anything
during the parallel phase; `bitmap_free_in_page`'s atomics are immaterial to this bench.

### 3.4 The write-window clock

A single i64 at slab-header cell 53320 (`alloc.vs:225-231`): `+1` when a statement `swap!` opens its
window, `+65536` at "each store a program makes into a place that outlives the call"
(`program_runtime.vs:14918-14929`). `store_bump` is `atomic-rmw-add :i64 53320 65536` (`:14926`); the
rows' `rt-store!` is `store_row` (`:21177-21179`); `vr-set` bumps it the same way (`vars.wat:69-73`).
The bench's `aset` goes through `prog--aset--3`, which calls `(rt-store!)` before every element write
(`src/vs/core.vs:8667-8668`); `apop` (`:8669-8670`) and transient push/pop do too (`:11222-11251`).
The kernel rows `rt-acc-set`/`rt-accpush` themselves do not bump; the bump lives in these `core.vs`
wrappers. Bump profile of the bench (verifier count): 2 unconditional `aset`s per row (the running sum
and the slot count) plus up to 2 conditional ones (a new min or max) — 2–4 read-modify-writes per row,
8 on a slot's first touch — and 32,768 at each worker's table setup (`make-table` × `make-slot`,
`bench_parallel_wasm.vs:38-48`). The bench contains no `swap!`, `atom` or transient form, so no window
ever opens and the clock's only consumers never run during the benchmark.

What the clock answers: `rt-win-fresh?` decides whether a value a statement swap writes "may be the
atom's own" — made inside the window (stamped at hand-out by `c15_stamp`, `alloc.vs:1271-1275`) in a
window no store touched since (`program_runtime.vs:21159-21176`; consumers `prog-h-state-conj-own?` /
`prog-h-state-own?` / `prog-h-state-commit`, `core.vs:9008-9040`). There is no explicit window-close
row; the window is implicit between `rt-win-open` and the statement's commit.

### 3.5 Worker initialisation and startup

- `transform.py` rewrites `thread-future` → `vs_thread_spawn`, `thread-join` → `vs_thread_join`,
  `thread-worker-loop` → `vs_worker_loop` (`:492-527`) and appends `vs_worker_init`, whose body is the
  **verbatim `try_table` body of `_start`** — "ALL initialization (literals + post-literal top-level
  evaluation)" (`:184-231`; extraction `:65-136`). While it runs, an `init_active` flag makes spawn and
  join return 0 (`:238, 320-330`). The commit that chose this says the earlier literal-only extractor
  "stopped at the first non-matching instruction", leaving workers "missing non-literal globals
  ('Expected string, got nil')" (`923011fcc`); the deadlock no-op followed (`283ab6a90`). The file
  itself flags the consequence: "If `_start`'s top-level does IO (arg parsing, file reading), the worker
  host … must provide a working WASI during `vs_worker_init`" (`:215-220`).
- Consequence for the bench: every worker re-`slurp`s the 6.8 MB input, re-runs the merge over
  zero-valued joins and prints (the "garbage output" the brief reports), and allocates on the shared
  pages while doing so.
- **What is actually per-instance — and why (verified against the linker).** THE LINK (`boot.wat`)
  relocates every compile-heap leaf the program code addresses — string and keyword literals, def
  names, call names, closure CIDs — into one appended `(global (mut i32) (i32.const 0))` per leaf,
  rewriting each `i32.const <leaf>` in program code to `global.get` (`boot.wat:576-580, 2137-2140,
  9038-9043`). Those globals are per instance by the wasm spec and are set in exactly one place: the
  relocation statements inside `_start`'s `try_table` body — the template's inlined ones, then the
  program's loop (order below) — `i32.const len · call leaf.buf · local.tee 0 ·
  i32.const 0 · i32.const len · memory.init · local.get 0 · i32.const len · call leaf.intern · global.set g`
  per leaf (`:8785-8809`; the only `global.set` the writer ever emits is `:8807`). The body's order is:
  `call boot-init · drop` (`:8774-8778`); then — **unconditionally** for anything the shipped CLI links,
  because `valuescript.wasm` is itself a pairlink generation (`valuescript.manifest.json` `generation.maker`:
  "`pairlink <template> all.rec`; gen-N+1 = gen-N over the same source"), so symtab slot `link.init` lands
  ≥ 0 in the link's cell at +660 (`:8710`) and the `if` at `:8779-8780` takes its `then` arm — the
  template's inlined init, `lk_init_inline` (`:7724-7790`): the compiler's own relocation statements (the
  subset `lk_init_trim`, `:7794`, keeps) **and the compiler corpus's own form entries and value-def
  stores**, byte-copied with no index remap; then the program's relocation loop (`:8781-8809`); then the
  program's entries, per top-level form `i32.const <form> · local.set 1 · call $entry · [call leg:def.set] ·
  drop` (`:8811-8836`). `proc_exit` sits _outside_ the `try_table` (`:8846-8849`), which is why the replay
  does not exit the worker. The template's leaves dominate the global count. A compiled program links over
  **`valuescript-core.wasm`** (the compile receipt's `LINK-TEMPLATE` line; `core.vs`'s header calls it "the
  template every compiled program links over"), which carries 1,580 globals — 395 immutable i32, 68 immutable
  i64 and **1,117 mutable i32**, all `i32.const`-initialised — of which the kernel's `.vs` sources declare 26;
  the rest are the template's relocated leaves (the module's global and export sections parsed here;
  exports are exactly `memory` and `_start`, THE LINK's output shape, `:9046-9048`). The builder
  `valuescript.wasm` carries 8,384 (7,235 mutable), the figure the refuter first measured; it is the
  compiler's, not a program's. The compiled bench carries 1,700 globals (1,237 mutable): the template's plus
  120 of its own, and its `_start` sets 625 — the 505 template relocations `lk_init_trim` kept (receipt
  `I 505 1116 1348 13039`) plus the program's 120 (§0, measured). A worker that never runs `_start` reads 0 — nil — for every literal and every name:
  the "Expected string, got nil" of `923011fcc`. Program `def` **values** are _not_ per-instance: `_start`
  stores each through `leg:def.set` → `vars/vr-set` into the slab var registry rooted at header cell 264
  (`program_runtime.vs:20102-20111`; `vars.wat:24-33, 67-70`) — the emitter side is `emit-wat-def`'s
  `def_store` import (`jit_wasm.vs:1253-1282`, `src/vs/jit/runtime_abi.vs:118-128, 375`), which the link binds to
  `vr-set` (`boot.vs:186, 9349`) — and reads resolve by name through `h.V` → `vr-get`, a linear scan of
  the registry (`vars.wat:3-4, 129-158`; `jit_wasm.vs:3899-3925`), or through `vr_find_user` /
  `vr-get-tail` for the fn-value rows (`:20214-20231`); the emitter's "var → module global" representation
  is a probe a production build never arms (`jit_wasm.vs:484-495`). The five hand-written kernel WATs are
  global-free by bake rule (`src/vs/toolchain/bake.vs:563`); the kernel's other mutable globals —
  thread-id stamps, keystream flags, regex bands — are set by their own exports or lazy latches, never by
  `_start` (verifier census; the 26 are in `ks.vs`, `regex.vs`, `runtime.vs`, `sarr.vs`, `vec.vs` and
  `vec_transient.vs`, counted here). One of them depends on main's state: `KS_ON_G` (`ks.vs:77`) is a
  per-instance mirror of the shared keystream flag at header slot 480, and `ks.vs:70-76` requires every
  non-main instance to call `ks_sync` (`:87-89`) after attaching — nothing in `transform.py`, `mesh.mjs`,
  `main.rs` or `thread.vs` calls it (refuter grep), so a keystream-on build runs its workers in passthrough
  today. So `(def buf (slurp file))` on main is already visible to every worker **without** replay; what a
  worker lacks is its copy of every relocated-leaf global — for the bench, 625: the template's 505 kept
  leaves plus the program's 120 (§0, measured) — and, on a keystream build, one `ks_sync`.
- Costs of the replay beyond the re-read (verifier reading): every worker re-runs `boot-init`'s ten
  `vr_set`s into the shared registry, whose own contract says `_start` calls it "exactly once, before any
  worker exists" (`interpreter.wat:349-371`, `boot.wat:63-65`); re-runs every def's `vr-set`, overwriting
  the same rows (main's `_start`, run last by both hosts, wins); re-runs the template's inlined init — the
  compiler corpus's own form entries and value-def stores (15 entries in the bench's `_start`, measured, §0); and leaves each worker's slurped file
  copy (> 983,040 B, so consecutive claimed regions, `program_runtime.vs:393-403`) unreachable in a slab
  with no reclamation. With spawn and join returning 0 under `init_active`, each worker's replayed merge
  reduces over a 0 handle and its `println`s print `{}` and `stations=0` (inferred — the brief's "garbage
  output").
- Startup: `mesh.mjs` spawns workers one at a time, each worker runs its own `WebAssembly.compile`
  (`:157`; main's own at `:58`), then main runs `vs_thread_init`, then each worker's `vs_worker_init` is awaited in
  turn "the boot allocator is not thread-safe for concurrent use" (`:60-104`; its comment at `:64-66`
  describes init happening in the spawn loop, but the code inits in the second loop). The Rust host
  shares one `Arc<Module>` but still serialises `vs_worker_init` under a mutex and a barrier
  (`wasmtime-host/src/main.rs:110-141, 200-246`); its comments "Replay `_start`'s literal-interning
  preamble" and "P1-10 (ks_sync) is baked into vs_worker_init" are stale (the replay is the whole body;
  `transform.py` contains no `ks_sync`). Both hosts run every worker's init **before** main's `_start`.
  The "boot allocator" the comments name is not identified anywhere; the code's own candidates are
  `alloc_block`'s shared current page (§3.3) and `vars.wat`'s unlocked lazy table allocation and regrow
  (`vars.wat:61, 95-97`). Note that `vars.wat` and its `.vs` twin diverge at this tip: `vars.vs` carries a
  spinlock on header cell 580 and an atomic root load (`vars.vs:77-99`), `vars.wat` neither; which one
  the shipped artifact assembles is not determinable here (§7).

---

## 4. The designs

Each design: VSv1 precedent → current mechanism → proposal → semantic alignment → expected impact →
risks and prototypes. Names are spelled out; no new abbreviations.

### 4.1 Bottleneck 1 — unboxed integer arithmetic in hot loops (and the `charCodeAt` box)

**VSv1 precedent.** Arithmetic and bit operations were JS operators (`jit.js:892-897`); array reads
were property access (`jit.js:940-946`). V8 kept loop variables as unboxed small integers, so the hash
loop allocated nothing. The mechanism that made it work: _values that never escape the loop never
take a heap representation._

**Current mechanism.** §3.2: each operation is a by-name crossing that boxes its arguments and its
`mk_lng` result; the hash, the product and the byte offset all exceed the 4096-entry static cache, the
64K direct-mapped cache thrashes on monotonically changing values, and each miss is a 32-byte slab
block from the shared allocator. The inline-arithmetic arms that preceded `b1973a4` **are still in the
backend** (`d-emit-call-arith`, `d-emit-bitwise`, `d-emit-call-cmp`, `backend.vs:1008-1032, 1807-1871`)
and still serve the language's own namespaces; they are unreachable from a user namespace only because
the routed callee name `vs.core/num-*` is not in the bare-name roster the arms key on (§3.2). The
builder from before the routing (`f87257fc`) ran the same counting loop 14× faster with no allocation
(`VS-PERF-HISTORY-2026-10.md`, same-box isolation table) — on those arms, with JS-double semantics.

**Proposed solution — an unboxed Long rung with escape-only boxing.**

1. _Add an i64 "Long" operand rung to the backend._ The backend already carries typed rungs — `0x7f`
   i32, `0x7c` f64, `HOST` (boxed) — with coercion forms `unbox-int-form`, `canon-box-form`,
   `wh-fi-box-i32` (`src/vs/wasm/backend.vs:85, 101-102, 271-386`) and it decodes `0x7e` as i64
   (`:85`). The f64 rung the emitter already has was chosen to reproduce the JS arm's double semantics —
   `w5-arith-rt`'s "JS-fidelity widen" (`jit_wasm.vs:4256-4267`) and the f64 parameters of
   self-recursive fns (`:1425-1432`) — VSv1's number model, not VSv2's: a Clojure long past 2^53 loses
   bits the moment it lands in an f64 slot. Adding i64 as the rung for a value the analyzer knows is a
   Clojure long is therefore both the speed fix and the exactness fix.
2. _Static long-typing of loop locals._ Extend the slot lattice (`jit_wasm.vs:3004-3047`) with i64 so
   that a `loop`/`recur` local stays on the i64 rung when its init and every `recur` argument are
   long-typed expressions: integer literals of any size (today a literal above i32 range becomes an f64
   form, `d-emit-literal`, `backend.vs:598-604`), `inc`/`dec`/`+`/`-`/`*` of long-typed operands, any `bit-*` operation
   (always long), `count`, `.charCodeAt`, `quot`/`rem`, and reads of other long-typed locals. The join
   rules must never silently widen a long into f64: i64 ⊔ f64 and i64 ⊔ `HOST` both join to `HOST`
   (boxed), exactly as today's lattice sends mixed feeds to a box. Parameters enter as slab offsets
   (`whost-param-env`, `jit_wasm.vs:10217-10226`), so `start`/`end` are unboxed once at loop entry by the
   discriminated `unbox-int-form` (`backend.vs:288-303`) and never again. Anything untypable stays `HOST`
   exactly as today. This is the analysis VSv1 delegated to V8's type feedback, done once at compile
   time.
3. _Give the routed names an inline arm, keeping Clojure semantics._ In `d-emit-uni-call`
   (`backend.vs:2420-2493`), ahead of the generic by-name `:else` arm, recognise the routed callees
   `vs.core/num-{add,sub,mul,inc,dec,band,bor,bxor,shl,shr,ushr,lt,gt,le,ge,equals,not-equals,zero?}`
   (the exact list is `analyzer.vs:6752-6806`) and, when every operand is statically long, emit
   `i64.add` / `i64.sub` / `i64.mul` / `i64.and` / `i64.xor` / `i64.shr_u` directly, with the overflow
   check `n_arith` → `l_mul` / `l_addsub` performs today (`program_runtime.vs:3690-3700`) inlined as a
   branch to the tower's existing throw (`nr_ovf`). When any operand is not statically long, fall
   through to the row exactly as today, so the tower keeps every mixed case. A range-refinement pass
   removes the check where it is provably unnecessary (e.g. `(bit-and x 0xFFFFFFFF)` < 2^32 times a
   literal < 2^25 cannot overflow). Comparisons on long-typed operands become `i64.eq` etc. producing
   i32 truth — no `box_bool`. Clojure's own `*unchecked-math*` is the sanctioned switch for the
   check-free variant and is the natural first validation target for the arm.
4. _Box only at escape._ A long-typed value is boxed through `mk_lng` exactly where it leaves the
   typed world: stored into a collection or array slot, passed to a non-inlined call, returned,
   captured by a closure, or compared with a non-long. The emitted box call is the existing
   `mk_lng`/`cbox_i32` pair, so the escaping value is bit-identical to today's.
5. _`charCodeAt` and byte reads — two steps, the first a one-liner (tip only: the `charCodeAt` path
   exists since `259c586fa`, §0)._ (a) Interim, independent of the rung work: `cca` (and `slen`) must box through `cbox_i32` instead of the raw `runtime_box_i32`
   import (`program_runtime.vs:7953-7954`, `program-runtime.wat:8841-8842`). Every byte value is
   < 4096 and hits the static table, so the per-byte block disappears (the box is the same INT32
   value; `cbox_i32` is what the emitter's own boxing already uses, `:15102`). Two things to state
   plainly: this reverses the kernel's recorded choice that "the kernel's own $box_i32 / $box_f64
   callers keep fresh boxes; only these two legs — the emitted programs' crossings — share"
   (`:15021-15023`), on the ground the same comment gives for sharing, "a box is never written after
   it is made" (`:15048`); and the one program-visible change is `identical?` on two equal byte results
   (false today, true after — the analogue of Java's `Integer` cache). `string_byte_at`'s out-of-range
   answer (−1) is safe: `cbox_i32` compares unsigned (`:15104`) and takes the hashed path.
   (b) With (1)–(3), `(.charCodeAt s i)` in a long context is emitted as a direct call to
   the kernel's `string_byte_at` (a kernel export the kernel WATs already import, `vars.wat:48`,
   `program-runtime.wat:77`; the _user module's_ frame does not import it today, so the import is added
   where the frame declares its runtime imports — `src/vs/jit/runtime_abi.vs:315-362`, the `wext-frame-open-ex`
   pattern) returning a raw i32 widened to i64, with the index passed unboxed — the analyzer's own precedent
   is the reader's "native byte load" `cursor-peek-byte` (`src/vs/analyzer.vs:4924-4930`). That
   also removes the seam boxing of the index `p`.

**Semantic alignment.** VSv2's contract (exact longs, `ArithmeticException` on overflow, the numeric
tower for Doubles/Ratios/BigInts) is preserved: the inline path is taken only when both operands are
statically long, and the overflow branch throws the same exception the row throws. Values escaping the
loop are boxed by the same functions (`mk_lng`/`cbox_i32`), so an escaping value in [−2^53, 2^53] is
bit-identical to today's. **For |v| > 2^53 the i64 rung changes the observable value, in the correct
direction:** today such a long fed through a self-recursive fn's f64 parameter slot (`jit_wasm.vs:1421-1433`
declares those params f64) is read back as its f64 approximation — `unbox-f64-form` loads the f64 at +16
(`backend.vs:307-318`) while `mk_lngm` keeps the exact i64 at +24 (`program_runtime.vs:2492-2498`) — and
loses low bits; after this change it keeps Clojure's exact value. That is a deliberate correctness
change and is listed in §6. Two arms need guards the tower has and a bare instruction lacks: `quot`/`rem`
inline as `i64.div_s`/`i64.rem_s` **only** behind a divisor-zero branch to the tower's "Divide by zero"
throw (`n_qr`, `program_runtime.vs:3761`) and a divisor-is-−1 branch that emits `(i64.sub 0 x)` for
`quot` and `0` for `rem` (`:3765`, Java's wrap of MIN/−1); without both, the inline form traps where
today's row throws a catchable exception or wraps. The _VSv1_ semantics (inexact doubles) are
deliberately **not** reproduced. What could break: an analysis bug that types a local long when a
`recur` can feed it a Double would produce a wrong `i64.trunc`; the guard is that untypable expressions
default to `HOST`, never to i64 (the backend's existing "gap, byte-identical" discipline,
`jit_wasm.vs:480-495`).

**Expected impact.** This is the root cause the brief ranks first. Per-row allocations go from ≈ 95–100
by static count (§3.2; the brief's measurement implies ≈ 70) to the escapes only — the station-name slot
writes and the running sum (~1–3 per row). Basis: the `box_big` probe (700 ms → 50 ms, 146 MB → 23.5 MB
for 4M iterations, same box, same source, `VS-PERF-HISTORY-2026-10.md`) and the pre-/post-routing nqueen
run (1.47× run time, 3.4× memory). For the bench that removes ≈ 48M blocks and ≈ 1.5 GB per run (static
count; the brief measured 1.1 GB), which is also what feeds bottlenecks 3 and 4; single-worker time
should fall by several times (estimate, basis above; the exact figure needs the prototype in §7).

**Risks and open questions.** (a) The size of the typing pass in `jit_wasm.vs` / `backend.vs` is not
measured here; the rung plumbing exists (`w5-arith-rt`, `w5-counter-step?`, `w5-demote-slots`,
`jit_wasm.vs:4267-4332`), the long-typing rule does not. Where the decisions live (implementability
reviewer's map): the per-node type read `w5-value-mt` (`jit_wasm.vs:2533`) and the `w5-call-mt` chain
(`:2630-2870`; a routed name falls through to the uni link's host default), the native numeric
projection `w13-expr-mt` (`:13734`, `src/vs/jit/wasm_numtype.vs`), the loop join `w5-loop-mts` / `w5-join-skip`
(`:3014`, `:2182`), and the backend coercion `d-coerce` (`backend.vs:365-391`, no i64 arm today). Name
recognition: `core-name?` is the kernel row `$u5corep` over the cell-508 roster (`jit_wasm.vs:12204-12207`),
so the new arm keys on the callee's short name after the `/` (`-wcnm`, `:12239-12241`) through one table
`num-add → +`, `num-mul → *`, `num-band → bit-and`, …. (b) `int-array` stores whatever word it is
handed: element coercion runs only at construction (`prog-h-arr-coerce`, `src/vs/core.vs:15801-15812`)
and `aset` → `rt-acc-set` stores the pointer (`program_runtime.vs:20842-20856`), so the running sum
still boxes once per row after this change; a kind-aware raw-i32 store for kind-3 arrays is a
follow-up, not a blocker. (c) The sweep of raw-import boxers includes `slen` and `$flen`
(`program-runtime.wat:8839-8842, 5601-5605`; an INT32 box from `cbox_i32` has the same typekey and
layout, so their call sites' inline unbox is unaffected). Sharing is retire-safe: `retire.vs:38-50`
frees a value block only under the owned-blob rule (a class-15 string leaf), never an INT32 box.
(d) _Adjacent lever, not one
of the five bottlenecks:_ the row's ≈ 130 routed-row calls are already direct `call F` after the link
(§3.2), so dispatch is not the cost there. Two neighbouring costs are: the ≈ 10 value-position reads of
`def`'d constants per row, each an uncached linear scan of the var registry through `h.V` → `vr-get`
(`vars.wat:129-158`) — constant-folding a `def` whose init is an integer literal into `i32.const` (the
`_constEnv` probe the production build never arms, `jit_wasm.vs:484-495`) or putting the hashed `vrc`
cache on the `h.V` path would remove them — and the ≈ 20 `call_indirect` applications of the `def`'d fn
value `byte-at`. Both are independent of unboxing and worth a measurement once §4.1 lands, because with
boxing gone they are the next single-worker terms. VSv1's equivalent cost was a Proxy get plus one Map
lookup per global read after the worker's hydration (`runtime.js:1418-1454`).

### 4.2 Bottleneck 2 — worker initialisation: attach to main's state, never replay

**VSv1 precedent.** §2.2: a worker attached the shared slab, stamped its thread id, created its
allocator and waited for calls; the program's top-level forms ran once, on main. State a worker needed
reached it through shared memory (slab-resident registries) or rode along with the call (closure
values, conveyed bindings). This worked because _everything cross-thread lived in the slab_ — the
principle `docs/cross-thread-state-plan.md` set out and that VSv2's kernel now satisfies better than
VSv1 did (var registry, intern table, keyword table and box cache are all slab-resident, §3.5).

**Current mechanism.** §3.5: `vs_worker_init` replays `_start`'s entire initialisation body, with spawn
and join stubbed to 0.

**Proposed solution — give workers the relocated-leaf globals and nothing else.**

The only state a worker instance genuinely lacks is its copy of the **relocated-leaf globals** (§3.5) —
625 for the bench: the template's 505 kept leaves and the program's 120 (§0) — plus, on a keystream build,
the `KS_ON_G` mirror (§3.5):
every `global.set` in `_start` is a relocation set (`boot.wat:8807` is the writer's only `global.set`, and
the template's inlined statements are byte copies of that same shape), each global is set exactly once
and program code only ever `global.get`s it (`:579-580, 1985`; `backend.vs` and `encode.vs` declare no
globals and emit no `global.set`), their values are slab offsets of interned leaves and therefore
identical for every instance under a serialised init, and everything else `_start` does — `boot-init`,
the template's and the program's def stores and forms — writes shared memory that main writes once. Two
ways to hand them over; the first is the smaller transform change and is recommended first, the second is
the one that removes init-time allocation and so unlocks §4.5 on its own.

_Option A — replay the relocation prefix only (recommended first)._ This is what the legacy extractor
intended (`transform.py:155-182`) before `923011fcc` replaced it with the whole body. Fix the extractor
properly instead: collect _every_ relocation group in the `try_table` body **by shape alone** — the
ten-instruction sequence ending in `global.set` that the writer emits (`boot.wat:8785-8809`), wherever it
occurs — with no contiguity break, no `len(seqs) < 10` guard, and **no requirement that every group call
the same `leaf.buf` / `leaf.intern` function index** (the template's inlined statements are byte-copied
with no index remap, `lk_init_inline`, `:7724-7790`, so they may name a different pair than the program's
loop, which calls the current symtab's slots 4 and 5, `:8782-8783`); and make that the body of
`vs_worker_init`. Each worker then runs `leaf.buf` + `leaf.intern` per leaf. `leaf.intern` is
`leg!intern` (`bake.vs:2355`), not `string_intern` directly: a string leaf (plain, or 0x03-marked) goes
through the locked, content-addressed `string_intern` (`string.vs:169-213`); a keyword leaf (0x02) or a
char leaf (0x04) goes through `tab_intern` (`program_runtime.vs:20421-20433, 18378-18400`), whose HAMT root
at the box table's `+32788` is read and published with **plain** loads and stores — its own comment says
"The root store races as string_intern's does (the later store wins; a keyword minted twice still
compares by its bytes)" (`:18374-18377`). Under the hosts' serialised init (today's order: every worker
before main, so the first worker creates each leaf and every later instance hits) the `global.set` lands
the same offset in every instance, so the values are exact; under a concurrent init two instances
interning the same keyword can mint two blocks and the later root store wins — so Option A is exact only
while init stays serialised, until §4.3 Phase A gives each thread its own pages, or until Option B, which
interns nothing on workers. Cost per worker: |G| intern lookups (|G| = 625 for the bench, §0) plus one `leg!buf` scratch block per leaf (`alloc_sized (n + 8)`,
`program_runtime.vs:20417`, not freed by the emitted sequence — a bounded leak the implementation lane
closes by freeing after the intern). No IO, no def stores, no `boot-init`, no WASI needed during init, no
host reorder. _Why the legacy extractor produced "Expected string, got nil" is not reproducible here_ (§0, measured):
run on today's `wasm2wat` text of the compiled bench, the extractor as of `923011fcc^` returns the complete
625-`global.set` body with one `leaf.buf` / `leaf.intern` pair (2091, 2092) — no `n1 == n2 == n3` break, no
`startswith("i32.const")` break (`:168-171`), the uniformity check (`:173`) passing, the `< 10` guard moot.
The core artifact it ran against is today's landing (`993c0d272`). The commit's own diagnosis ("stopped at
the first non-matching instruction") therefore does not describe this module, and the historical cause is
not known. What follows for the lane: Option A is the legacy extractor restored (its `< 10` guard and
uniformity check are harmless here but should go, so a module whose template statements name another pair
is still accepted), and its first gate is a worker run under either host — a worker that still reads nil
for a name would mean the missing state is something other than a relocated global, which would be new
information. The regex itself is at `:162`.

_Option B — publish/adopt (zero per-worker interning, zero per-worker allocation)._ The option that
makes worker init allocation-free, and therefore the one §4.5 depends on unless §4.3 Phase A lands first.
(There is no "leaf interned after the first spawn" case to cover: relocated-leaf globals are set exactly
once in `_start`, and a string or keyword a task interns at run time is a slab value, never a global.)

1. _Transform: collect `_start`'s `global.set` targets_ — all relocation sets, by the argument above; the
   transform still prints any `global.set` it cannot match to the relocation pattern and refuses the
   module if one exists (today it prints only a count, `:486-489`). Globals the module declares but
   `_start` never sets (thread-id stamps, keystream flags, regex bands) are **never** copied — with one
   exception handled in the adopt: `KS_ON_G` (`ks.vs:77`) mirrors header slot 480 and `ks.vs:70-76` requires
   every non-main instance to call `ks_sync` (`:87-89`) after attaching; nothing calls it today (§3.5). The
   adopt step calls `ks_sync` once; on a keystream-off build it reads 0 either way.
2. _Transform: emit `vs_globals_publish` and `vs_globals_adopt`._ Publish stores each image global to a
   table **appended to** the task control block: today's block is fully occupied by its 16-byte header
   and 64 × 64 mailboxes (`TCB_SIZE` = 65,552, `transform.py:19-23, 233-240`), so `TCB_SIZE` grows by
   16 bytes × N image globals and `place_tcb` re-derives the region fence from it (`:47-63`); the
   `vs_thread_init` bump then covers the table too. Publish ends with an `i32.atomic.store` of a
   "published" flag (wasm threads atomics have no release/acquire variants; every `i32.atomic.*` is
   sequentially consistent); adopt copies the table into the instance's globals once.
3. _When — the ordering constraint both hosts impose._ Main's leaf globals are set only inside `_start`,
   and both hosts run every worker's init _before_ main's `_start` (`main.rs:243-247`; `mesh.mjs:91-105`),
   so nothing can be copied at init time. The publish is inserted into `_start` by the existing
   `replace_func` surgery (`transform.py:424-451`) **immediately after the last `global.set` in the
   `try_table` body** — the end of the _program's_ relocation loop — and before the program's first
   `i32.const <form> · local.set 1`. It must be located by the last `global.set`, **not** by the first form
   entry: with the template's init inlined (§3.5) the first `i32.const <form> · local.set 1` in the body is
   a _template_ entry, which precedes the program's relocation loop, and a publish placed there would copy
   0 for every program leaf — `923011fcc`'s "Expected string, got nil", reproduced by design. (The
   template's entries run before the program's relocations and read only template globals, which are set
   by then.) The adopt runs in `vs_worker_loop` **once, on the first wake, between the mailbox
   `i32.atomic.load` that sees state 1 and the `call {invoke_idx}`** (`transform.py:329-370`): main's
   `i32.atomic.store` of state 1 is in program order after its `_start`, hence after the publish, and
   both are sequentially consistent, so the table is visible by then. The adopt must **not** run at
   `vs_worker_loop` entry — both hosts enter the loop before main's `_start` runs. No re-adopt is needed:
   relocated-leaf globals are set exactly once and never again. `vs_worker_init` shrinks to nothing; the
   thread-id stamps stay host-side.

_Under either option:_ `init_active` is deleted — with no replay there is no spawn-during-init, and the
cell is a _shared_ TCB word that is correct today only because init is serialised before main's `_start`
(`transform.py:231-240, 275-277, 299-301`). The "workers need WASI during init" requirement
(`transform.py:215-220`, `mesh.mjs:162-167`) goes away; workers keep a WASI instance for the tasks. Both
hosts stamp the thread ids _after_ `vs_worker_init` returns (`mesh.mjs:131-136`, `main.rs:118-133`), so
the stamps stay host-side and `vs_worker_init` is left empty (Option B) or holds only the relocation
prefix (Option A).

**Why the input is shared for free.** `(def buf (slurp file))` writes the string's slab offset into the
var registry at header cell 264 (`vars.wat:68-126`, the row store at `:122-126`); `process-chunk`'s `byte-at` reads `buf` by name
through `h.V` (`jit_wasm.vs:3899-3925`). Both are shared memory. Once workers stop replaying, the file
is read once, by main, and every worker reads the same bytes — the "slurp once, share read-only"
the brief asks for, with no new mechanism.

**Semantic alignment.** VSv1 workers resolved vars lazily from shared state at call time; VSv2 workers
will resolve `def`s the same way (registry) and receive literals by image. A function body that refers
to a var defined _after_ the future was spawned behaves as in VSv1 (registry lookup at call time). The
one divergence from today: the replayed `_start` also ran any top-level side effect on every worker
(prints, file reads); after this change those run once, which is VSv1's behaviour and the only
reasonable one.

**Expected impact.** Removes N−1 re-reads of the 6.8 MB input (each a leaked multi-region copy), N−1
replays of `boot-init`, the def stores and the merge/print tail, and every allocation they made on the
shared pages (research brief: the flood claims ~1700 1 MB bitmap pages; part of that is replay).
Startup drops from "run the program N times serially" to "|G| intern lookups" (A; |G| = 625 for the
bench, §0) or "copy |G| words"
(B). It is also the precondition for parallel startup (§4.5). Magnitude in seconds: unknown until
measured (§7); it is not the dominant term at 500k rows but Option A is the cheapest change in this
document and it fixes the garbage output.

**Risks and open questions.** (a) The template's inlined init is **present** in every module the shipped CLI links (§3.5), so the
body holds two populations of relocation statements and two of form entries. Option A's shape-only
extractor picks up both relocation populations (and so interns the template's leaves on each worker —
505 of the bench's 625, §0); Option B's publish sits after the last `global.set`. Anything in
the body that writes a global and is not relocation-shaped is a refusal in step 1, loud rather than
silent. (b) wasm globals of type f64 or externref: the transform
must size table slots by declared type (the relocated leaves are all `(mut i32)`, `boot.wat:9038-9043`;
the shipped module's 7,235 mutable globals are all i32, §3.5). A program that `(:require ["wasm:…"])`s a
foreign module (`boot.wat:3574-3586`) brings that module's globals too, including a clang
`__stack_pointer` (`src/vs/wasm/parse.vs:5457`) whose per-instance init expression gives every worker
the same shadow-stack base in shared memory; such programs need a per-worker stack base before this
design applies. The bench links none (`bench_parallel_wasm.vs:16-17` requires only `vs.thread`). (c) Keyword and string literals interned on main
before publish are reachable by offset from workers. A _string_ a worker task interns at run time (e.g. a
`str` result) goes through the locked `string_intern` (`string.vs:206-213`, "same bytes → same"); a
_keyword_ minted at run time goes through `tab_intern`, whose root publish is a plain store that races
(`program_runtime.vs:18374-18400`) — a keyword minted twice still compares by its bytes, so values do not
diverge, but the table can hold two blocks for one keyword; the claim-once publish in (e) is the fix.
(d) **The var registry's stated contract is single-writer-before-workers**: "population runs in `_start`
before any worker exists; reads after boot are data-race-free on an append-only table. Plain
(non-atomic) i32 ops" (`vars.wat:38-41`), and a full table regrows by copying the rows and re-pointing
root 264 with a plain store (`:103-121`). The bench already exceeds that contract — it `def`s `futures`,
`merged` and `entries` _after_ spawning (`bench_parallel_wasm.vs:146-176`) while workers read by name —
and §4.2 keeps that shape. **The read path also writes**: `var_lookup` (`program_runtime.vs:20203-20231`),
reached from every `h.V` read, falls back to `vars/vr-get-tail` and on a hit caches the alias with
`vars/vr-set` (`:20228-20229`), so a worker's _first bare read of a qualified name appends a registry row_
— and can regrow the table and re-point root 264 with a plain store (`vars.wat:104-121`) — while main is
still `def`ing. What makes it hold today is the write order (row before count, count last, the regrown
table's predecessor never freed), true of the WAT as written but not promised. The implementation lane
makes it explicit and covers the reader-side writer too, not only main's post-spawn `def`s: atomic-store
the count and root 264, or take the `.vs` twin's lock (`vars.vs:77-99` already takes one and stores the
root atomically), and record the contract change in the module header.
(e) **The lazily published box table and its sub-tables.** The box-table pointer at header cell 65532 and
the tables hung off it — `bdm` at `+32776`, the var-read cache at `+32780`, the fn-value memo at `+32784`,
the keyword root at `+32788` — are latched with plain check-then-store (`program_runtime.vs:15024-15033,
15073-15080, 18380-18398`). Today the serialised replay creates them before any concurrency (each worker's
`_start` replay boxes the program's literals and mints its keywords); after this design the bench stays
safe only because main boxes its literals and mints its keywords before its first `thread-future`. Once
the replay is gone, the first `bcache()` on two instances can race and leave two tables, or a split
keyword root with duplicate, offset-different keywords. The implementation lane makes the 65532 publish —
and the `+32788` root — a claim-once + CAS-publish on the pattern `string_intern_ensure` and
`ks_publish_region` already use (`string.vs:142-150`; `ks.vs:91-98`). §4.5 lists the same hazard from the
host's side.

### 4.3 Bottleneck 3 — thread-owned allocation pages (remove the bitmap convoy)

**VSv1 precedent.** §2.4: eve's `ThreadAllocator` — owned pages, a per-thread current page and free
list, plain (non-atomic) owner bitmap writes, foreign frees through a per-page return queue, orphan
adoption; one compare-and-swap per _page claim_, none per block. It worked because the hot path's only
shared operation was moved from per-block to per-page, so contention scaled with pages (≈ 1 per
32 K blocks), not with allocations.

**Current mechanism.** §3.3: one shared current page per class; every thread starts its scan at the
same `NEXT_FIT` word; one compare-and-swap per block, retried on loss. With four workers allocating
≈ 95–100 blocks per row (§3.2), all four fight for the same 32-block word (the research brief measured
a 48× blowup at 4 workers). The owner-page API that VSv1's host used is still exported from `alloc.vs` and
has no caller.

**Proposed solution — move VSv1's `ThreadAllocator` policy into the kernel, in two phases.**

_Phase A — per-thread current pages (small, removes the convoy)._

1. A per-instance **allocator thread id global** in the kernel, set by a new export at worker init — the
   pattern `vec_set_current_thread_id` already uses ("sets each worker instance's copy", `vec.vs:84-90`;
   `sarr.vs:40-46`; a third copy in `vec_transient.vs:134-143`; both hosts already loop over the three
   setters, `mesh.mjs:127-137`, `main.rs:112-131`). **Owner-id namespace:** `PHV2_OWNER` 0 already means
   "shared at mint" and "orphan, adoptable" after release (`alloc.vs:117, 1165-1170, 1189-1194`), while
   the hosts number main as 0. The allocator id must therefore be host id + 1 (main = 1, workers ≥ 2), or
   the allocator must reserve a distinct orphan sentinel; otherwise main's pages would read as adoptable
   while main is allocating from them. The export (`alloc_set_current_thread_id`) has three consumers
   that are easy to miss: the link's liveness keep-list, which names the three existing setters so the
   walk does not drop them (`boot.vs:6356-6382`); and the two hosts' setter lists (`main.rs:124-128`;
   `mesh.mjs:134` — a one-token extension of a list in a file the policy does not admit, §1; the lane
   decides whether that is allowed or whether the Node host simply keeps the shared allocator). The
   global is declared after `alloc.vs`'s existing ones (the renumbering note at `:121-126`).
2. Make the current-page table per thread **without moving row 0**. Main keeps the existing 16 slots at
   header 64..127: `boot.wat:1673` snapshots exactly those 60 bytes into slab images ("the slots"), so
   they are part of the image format and stay where they are; a single-threaded run is then
   byte-for-byte today's behaviour. Rows for the workers live in one block that main claims with
   `claim_region` inside `vs_thread_init` — before any worker allocates, by the hosts' ready/go ordering
   (`main.rs:236-242`, `mesh.mjs:85`) — and publishes with an atomic store to a free header cell (with
   the mesh's `MAX_WORKERS` of 64, `transform.py:19`, the block is 64 × 16 × 4 B = 4,096 B).
   `get_cur_page`/`set_cur_page` take the thread id, index row 0 at 64 and rows ≥ 1 in the block, and a
   worker that reads the cell as 0 traps (`unreachable`) rather than allocating through row 0. (Allocating
   the table "at first use" from `alloc_block` would be circular — `alloc_block` needs its current page to
   allocate anything — and `vs_thread_init` is transform-injected WAT (`transform.py:265-275`) while the
   reader is kernel `alloc.vs`, so this is a named cross-layer contract: cell address and layout fixed in
   `alloc.vs`, filled by the transform's `vs_thread_init`.) The header has no free cell for the table's
   root today (§4.4 step 1 lists the fully assigned bands); the ring shrink proposed there frees four
   words, and the second of them (65476) is this root.
3. `alloc_block` claims regions with `alloc_page_for_thread(class, REGION_SIZE, tid)` so `PHV2_OWNER`
   is stamped (`:1016-1050`) instead of `page_init(… 0)` "owner=0 (shared)" (`:969-971`). `bitmap_alloc`
   is unchanged in Phase A: the compare-and-swap stays, but each thread now hits a different page and
   word, so it never loses and the convoy disappears. `scan_pages_for_free` gains the owner filter it
   lacks today (it reads no owner field and takes any class-matching page, `:731-736`): for thread T it
   visits pages whose `PHV2_OWNER` is T's allocator id, and owner-0 pages (shared at mint, or released)
   only when T has no owned page with a free bit — and on an owner-0 page every bitmap operation stays
   atomic, in both phases, because another thread may be claiming on it or adopting it. It writes the
   **caller's** row of the table instead of the global slot (`:733-736`). `free_block_off` reads the
   owner with an atomic load, not `read_page_owner`'s plain load (`:1095-1096`).

_Phase B — owner-only allocation, foreign frees by queue (the full VSv1 model)._

4. Give `bitmap_alloc_in_page` the body its comment promises: today it is literally `(bitmap_alloc page)`
   (`alloc.vs:1052-1053`). On an owned page the single writer uses plain loads/stores for the bitmap
   word and the `NEXT_FIT` cursor, exactly `ownerBitmapAlloc` (`1b37d45e:src/vs/eve/bitmap.js:26-64`).
   This is new code, not a re-route.
5. `free_block_off` (`alloc.vs:1662-1672`) gains an owner check it does not have: owner →
   `bitmap_free_in_page` (its atomic read-modify-write can become a plain store once no other thread
   claims on that page); foreign → `rq_push` (`:1118-1143`). A drain routine must be **written** —
   none exists in wasm (`rq_read_write` / `rq_set_read` are only the cursor accessors, `:1145-1153`) —
   and run at the top of `alloc_block` for the owned page, VSv1's step 1 (`thread_alloc.js:180-185`).
   `rq_push`'s publish order is unsound for a concurrent drainer as written (slot reserved by atomic
   add, entry plain-stored afterwards, no ready flag, `:1128-1146`): the drain needs a per-slot ready
   marker or a store-entry-then-release-cursor protocol, as VSv1's queue had
   (`thread_alloc.js:413-433, 446-472`). And `rq_push` **refuses when the queue is full** — it rolls the
   cursor back and returns 0 (`:1131-1136`), and the queue holds 8 entries (`RQ2_CAPACITY`, `:169`, written
   at `page_init`, `:526`). A refused foreign free must not leak (VSv1 did leak it, `thread_alloc.js:343-345`;
   rule 12's "forget, don't accumulate" rules that out): the fallback is the atomic clear
   `bitmap_free_in_page` (`:1079`), which is sound only if that page's owner is no longer on the plain
   path — so a page whose queue has ever overflowed sets a header flag and its owner uses atomic
   operations on it from then on. Alternatively size the queue to the page at `page_init` (proportional
   to the bitmap); either way the choice is named here, not left to discovery.
   **RULED 2026-10-12 (operator, M9c; L03 round 4):** the second option, in bits: the queue is a pending-free
   bitmap, one bit per block, inline between the allocation bitmap and the data region (capacity = the page's
   block count, so a push can never be refused; no ATOMIC-ONLY mode, no `RQ_MAX_ENTRIES`); a foreign free is an
   atomic OR of the block's pending bit, the owner's drain exchanges the pending words and clears the allocation
   bits it finds still set. Class 15 keeps its descriptor-sized entry queue. Rationale and the ruling's text:
   `docs/port-gap-closure/lanes/L03-allocator.md` C12 and §10.
6. Worker exit: `vs_worker_loop` today simply returns on shutdown (`transform.py:339`); the transform
   adds a call to a new kernel export that runs `release_page_ownership` on each owned page
   (`alloc.vs:1185-1187`, after a final drain). Any thread whose class has no free page tries
   `try_adopt_page` before claiming a new region (`:1189-1194`) — VSv1's `_tryAdoptOrphan`
   (`thread_alloc.js:247-273, 557-599`).
7. Reclamation rides the same path. A committed swap's frees go through `free_block_off` — today
   immediately, on the committing thread (`rt_retire_block` was reduced to `(free_block_off off)` by
   `3c67b0483` and `retire_sweep` disabled by `11815fa87`, both 2026-10-10, `retire.vs:293-298`); by epoch
   once that TODO closes. In both cases a thread freeing another thread's blocks returns them by queue,
   never by touching its bitmap. Note the dependency the other way: Phase B's plain owner stores assume
   every foreign free is queued, and the immediate path exercises foreign frees on _every_ cross-thread
   commit (a main-thread `swap!` of a worker-built value), so the queue, its drain and its overflow
   fallback must land with Phase B, not after it.

**Semantic alignment with rule 12 (verbatim constraints).** No zeroing: blocks are still handed back
as-is and the builder overwrites every live field. No arenas: pages remain ordinary shared-slab pages,
readable by every thread, reclaimed block-by-block by bitmap and epoch — ownership is an _allocation
right_, not a lifetime. Free lists out of band: the bitmap plus the per-page return queue (the two
structures rule 12 itself names from eve). Nothing here is thread-local _memory_: the only per-instance
state is the thread id global, so no `ThreadUnsafe…` name is needed. Rule 12's own text names "eve
`thread_alloc.js`" — VSv1's thread-owned-page allocator — as an allocator it governs and cites its
`_myFreeLists[cls]` as the exemplar (CLAUDE.md rule 12, free-list clause), so thread-owned pages in
shared memory are a governed design, not a banned one. The stronger "no thread-locality" reading exists
only as paraphrase. `toolchain/wasm-threads/DESIGN.md:177-178, 194-196` reads: "must avoid thread-local arenas
(per John's constraint) and fit the non-thread-local allocation model … compatible with the
non-thread-local model because the nursery is SHARED, not per-thread. The bump pointer is global
(atomic), not thread-local." That note describes a bump-and-reset _nursery_ whose region is rewound per
epoch — a lifetime. Here no bytes are set aside and nothing is rewound: pages stay ordinary shared-slab
pages, blocks are freed one bit at a time, and the only per-thread fact is which thread may _set_ bits
on a page — the `_myFreeLists[cls]` / `page.owner` shape rule 12 itself names. An `ir.vs` comment
carries the same paraphrase ("the EVE non-thread-local rule", `:2744-2745`); the operator's verbatim
words are not in the tree (verifier search). Under rule 16's verbatim standard this document reads the
ruling as rule 12's literal text — no bump-and-reset arena, no thread-local backing store — which this
design satisfies; if the ruling was meant to forbid thread _affinity_ of shared-slab pages, §4.3 falls
and only §4.1's volume reduction remains for this bottleneck. That is the one open operator question in
this document (§7). Behavioural change visible to programs: none — addresses
handed out differ, values do not.

**Expected impact.** Removes the per-block shared compare-and-swap and cursor traffic for _all_
allocation, including the escapes that remain after §4.1 and every kernel-internal allocation (hash
maps, vectors, strings) a worker makes. Basis: the one measured VSv1 scaling result (4.1×, `67a2cd0d4`)
was obtained on a bench that allocated in the slab on **every row** (§2.3, fold bench) — on thread-owned
pages. That is direct evidence that per-row slab allocation scales once the allocator is thread-owned,
independent of §4.1; together with the thread-owned-pages plan's own before/after framing
(`docs/thread-owned-pages-plan.md:41-50`) it is the strongest precedent in this document. Phase A alone should flatten the "48× at 4 workers"
microbench (research brief) to near 1× because the convoy, not the compare-and-swap itself, is the
cost; Phase B removes the remaining atomics. Memory: unchanged (reclamation is §4.1's and the epoch
sweep's job, not this design's).

**Risks and open questions.** (a) Class-15 (coalescing overflow) pages have their own descriptor
table and lock (`alloc.vs:195-230`); Phase A can leave class 15 on the shared path (strings larger
than 10 KB are rare in the hot loop) and Phase B must give it an owner too. (b) `scan_pages_for_free`
walking only owned pages may leave free blocks stranded on a departed worker's pages until adoption —
VSv1 accepted the same. (c) Page-claim fairness when one worker allocates far more than others: the
region counter is still global and monotonic, so no new race, but memory growth attribution changes.
(d) Reader-side: any kernel code that _scans_ bitmaps for diagnostics (W7DBG ring, `alloc-track.wat`)
must be checked for the plain-store relaxation in Phase B; admitting legacy owner-0 pages to a Phase B
owner's scan would mix plain and atomic access on one word, so Phase B should treat owner-0 pages as
atomic-only or adopt them first. (e) Phase B's queued frees depend on a working drain and, for
retirement, on the `retire_min_safe_epoch` trap being root-caused (`retire.vs:293-298`); Phase A
depends on neither.

**Landed as (L03, 2026-10-12; `docs/port-gap-closure/lanes/L03-allocator.md` is the unit record).**
Step 1: `alloc_set_current_thread_id` / `alloc_current_thread_id` in `alloc.vs` — the setter stores its
argument verbatim (the allocator id: hosts pass host thread id + 1, main = 1, workers ≥ 2; 0 = unset, the
shared atomic path), and changing the id frees the old identity's state blocks and rebuilds the new
identity's directory from the `PHV2_OWNER` stamps, so an id switched away from and back to finds its pages;
`boot.vs`'s `_start` calls the setter with 1 as its first statement. Step 2 landed per-instance
rather than as a shared table: each instance's globals carry its own current-page directory
(`ALLOC_MY_PAGES_0..15`) and out-of-band free lists (`ALLOC_FL_0..15`, class-14 slab blocks), so no
header cell or transform-filled table was needed; row 0 at header 64..127 is untouched. Step 3:
`alloc_block` dispatches on the id to `alloc_block_owned` (directory walk, drain, free-list pop,
plain claim) or `alloc_block_shared` (the pre-lane atomic scan); `alloc_page_for_thread` stamps
`PHV2_OWNER` and mints graduated sub-pages (64 KB, 256 KB, then 1 MB — the region's remaining
sub-pages stay ORPHAN for adoption). Step 4: `bitmap_alloc_in_page` has the plain single-writer
body; `bitmap_free_in_page_plain` is the plain clear. Step 5: `free_block_off_dispatch` routes by
owner (own → plain clear + free-list push; foreign OWNED-PLAIN/ORPHAN → `ret_push`; NO-QUEUE →
atomic clear). **Round 4, under the operator's M9c ruling (2026-10-12, about 4:55 PM ET): "How did VSv1 do it?
Did not every page have its own allocator? For sure every thread has its own allocator.... I'd think every page
needs a full allocator because smaller class blobs still need to be globally addressable ... I would just expect
you to make it work like VSv1."** Every page of every class 0–14, at every page size, that an instance with an
allocator id mints carries a return queue sized to its block count, a pending-free bitmap (one bit per block plus a
summary, inline between the allocation bitmap and the data): a foreign free is an atomic OR of the block's pending
bit then of its summary bit then one add on `write`, so it can never be refused (only a double free answers 0); there
is no `rq_push` reservation, no `page_rq_cap`, no 16,384-entry ceiling and no class that mints queue-less. A block
is addressed by (page, linear index) in both directions, with no table. The only queue-less pages are the NO-QUEUE
ones, and neither cause is a class or a size: pages of a pre-layout (image) header, and the whole-region pages an
instance with no allocator id mints (owner 0 there means "no owner", so nobody exists to drain). `rq_push` remains
for class 15 (descriptor-sized entry queue). The drain (`ret_drain`, via `drain_page_if_queued`) runs at the top of
the owned path over the whole directory: it loads `write`, exchanges the summary and the flagged pending words,
clears and lists each pending block, and stores the loaded `write` into `read` (round 5: a snapshot, so the gate
`write != read` cannot go false while a finished push is unseen; the summary bit is ORed by every push, so a pusher
that dies between its two ORs is repaired by the next push into the word). Where this differs from VSv1 (growable
entry queue; FIFO; a refused duplicate): the unit record, `docs/port-gap-closure/lanes/L03-allocator.md` C12/C14 and
the round-3 audit. Step 6: `alloc_release_thread_pages` drains and orphans every owned
page; `transform.py`'s `vs_worker_loop` shutdown branch calls it (guarded on the L05 names
resolution, loud warning until then), and allocation adopts before claiming (`adopt_orphan_page`,
which drains the orphan's queue first). Step 7: reclamation rides `free_block_off` as before — the
tracking wrapper over the dispatch in step 5. Class 15 (risk a) got its owner too:
`alloc_c15_page_for_thread` and `coalesc_alloc_owned`, with the one counted kernel lock
`alloc_c15_lock` replacing the per-module copies.

### 4.4 Bottleneck 4 — the write-window clock: bump only while a window is open

**Built 2026-12-22** (ruled by John's direction of that date; `receipts/2026-12-22-perf-memory-rulings/README.md` §6
E1). The count is cell 65472, as step 1 proposes. Two things differ from step 2:

- **No try/finally in the entries.** An operand, a validator or a watch that throws leaves the count high, which is the
  under-close this section already accepts: from there every store advances the clock, as every store did before.
- **Only a swap that can use the window opens one.** A statement `swap!` opens a window when its fn is the symbol
  `conj`, `assoc` or `assoc-in`, the fns the window's answer is used for; any other statement `swap!` compiles to
  `prog-h-state-swap-plain2/3/4`, which reads no clock.

`VS_U1_OFF=wingate` holds the count at 1, so one pair measures both.

**VSv1 precedent.** §2.5: no store clock. Array stores were `a[i] = v`. The invariant the clock serves
did not exist in VSv1 because its atom commit path retired by epoch and reader count, not by
freshness-of-written-value.

**Current mechanism.** §3.4: every `aset`, `apop`, transient `conj!`/`pop!` and `vr-set` does one
`i64.atomic.rmw.add` on cell 53320. Four workers doing 2+ per row ping-pong one cache line across
cores. The research brief's A/B (clock made a no-op in WAT, bit-identical output) recovered ~16 % of
the 2-worker gap; the kernel comment itself says a window the clock has left by less than 65536 "saw
no store".

**Proposed solution — an "open windows" gate in front of `store_bump`.**

1. Add a 32-bit _open-window count_ in a **dedicated slab-header cell — and the header has no free word
   today**, so one is made: 53320–53327 was the band's only gap and the clock took it (`alloc.vs:225-228`);
   53328..65488 is the W7DBG ring's record area, overwritten whenever `W7DBG_EN` at 53312 is set
   (`:275-289`); 65488..65532 is fully assigned, with 65508 reserved as the symbol-table root
   (`boot.vs:58-62`); and the 452..516 band is full. The cheapest home is to shrink the ring by one record
   — `W7DBG_CAP` 760 → 759 (`alloc.vs:278`) — which frees 65472..65487; the count takes 65472 (zero in fresh
   memory, so it starts closed), and 65476 is available for §4.3's per-thread table root. The box table's
   `+32792` "spare" (`program_runtime.vs:15025`) is _not_ usable: `vars.wat` imports no `bcache` accessor
   (`vars.wat:44-56`), the table does not exist until the first cached box (`:15035-15042`), and the slot
   is in fact already in use at the tip as a 128-slot table (`:18447, 18493-18497`). Never fold the count
   into the clock's unused top 16 bits: `c15_stamp` copies the whole i64 into the birth words
   (`alloc.vs:1273-1275`) and `alloc_c15_birth_ge` compares all 64 bits (`:1300-1303`).
2. `win_open` (`:21165-21166`) does `atomic-rmw-add count 1` **before** advancing the clock (load-bearing,
   not stylistic: with the two atomics reversed, a store on another thread between the clock +1 and the
   count +1 reads a zero count and is silenced while the blob it stores was stamped at or after the new
   opening value, so this window would claim it); a new row `rt-win-close` decrements it. **Exactly one
   close per open:** the statement entries are `prog-h-state-swap-stmt2/3/4` (`core.vs:9078-9095`),
   produced by the analyzer's `vs-stmt-form` rewrite (`analyzer.vs:404, 429-433`), whose window is opened
   by their first three operands, evaluated before the swap's own operands; each has a known-fn arm
   ending in `prog-h-state-commit` and an unknown-fn arm `prog-h-state-swap-any` (`:9049`), both under the
   opened window, so the close follows both — emitted as a try/finally _inside_ each entry around the
   body, never also around the statement. `rt-win-close` is a compare-and-swap loop that refuses to take
   the count below 0. The entry needs its own `try_table` for that finally: the
   rows' exception machinery `prog--try-runtime` runs its finally for program exceptions but a "trip"
   (a missing arm, a host throw, a trap) skips it (`core.vs:9251-9268`), so a trip leaves the count stuck
   high — the safe direction, today's always-bump, accepted as the fail-safe outcome.
3. `store_bump` becomes: `if (atomic-load count) != 0 then atomic-rmw-add 53320 65536`. On the hot
   path this is one shared _read_ of a line that is read-mostly (no write while no window is open),
   which every core caches — no coherence traffic.

**Why this is exactly equivalent.** Every code site that touches cell 53320 (grep, this session and a
verifier's) is one of five, each present in a hand-written WAT module and its `.vs` port: `store_bump`
+65536 (`program-runtime.wat:15969` / `program_runtime.vs:14927`), `win_now` load (`:15971` / `:14929`),
`win_open` +1 (`:22124` / `:21166`), `vr_set` +65536 (`vars.wat:72` / `vars.vs:92`) and `c15_stamp` reading
`WIN_CLOCK_OFF` (`alloc.vs:1273`). `store_bump` itself has 14 callers in `program_runtime.vs` — atom and
volatile writes, a won `compare-and-set!`, atom meta, lazy-seq realisation, array push, the `*out*`
StringWriter's piece push, transient assoc/dissoc, `rt-store!`, the multimethod table, var meta, var
set/root and `stream-set!` (`:11774, 14835, 14864, 14892, 18260, 20407, 20972, 20985, 21178, 21224, 27335,
27455, 27469, 27574`; two verifiers' census) — so gating _inside_ `store_bump` and `vr_set`, in both the
WAT and the port, covers every store (`vr_set` included, so a `def` inside a hot loop is covered too);
the other three sites are unchanged. At every one of those callers the value being stored already exists
when `store_bump` runs (a parameter, or — the lazy seq, `:18254-18260` — computed and stored first), which
is the fact the equivalence argument below needs. `rt-win-fresh?` only
ever asks "did any store happen _since this window opened_" (`win_fresh`, `:21171-21176`); `c15_stamp`
_writes_ a class-15 block's birth from the clock at hand-out (`alloc.vs:1272-1275, 1490`), and the
compare against the window's opening value is `alloc_c15_birth_ge` (`:1281-1303`), reached through
`retire_blob_fresh` (`retire.vs:1146-1148`). A store that happens while **no** window is open on any
thread cannot be "since" any window that is later opened, because the later open advances the clock
past every earlier stamp. A store while _some_ window is open — on any thread — still bumps, because
the count is global. The clock stays monotonic, so stamps keep their order. The failure directions are
asymmetric. _Under-close_ — an operand of the statement throws before the entry runs (the open is the
first operand) — leaves the count ≥ 1 for the rest of the run: the clock is back to today's always-bump,
safe, with this design's gain lost from that point. _Over-close_ is the unsafe direction: a count driven
to 0 while another thread's window is open silences that thread's stores, and its `rt-win-fresh?` could
then claim a blob a store had kept. Only exactly-one-close-per-open prevents that case — a stray close
while another thread's window is open takes the count to 0 with or without a floor. The floor at 0 guards
the other case: a stray close while _no_ window is open, which without the floor would park the count at
−1 and silence the next window that opens. An adversarial pass could not break the gate; the invariant it
proved and its four preconditions are recorded in §8.

**Alternative (held in reserve).** Per-thread store counters (one cache line each) with `win_open`
and `win_fresh` summing all of them: removes even the shared read, at the cost of N loads per window
and a thread-count-sized table. It is safe only with _atomic_ per-thread increments and atomic summing
reads, compared by inequality, on cells that are never reset (a plain increment on thread B could be
invisible to A's fresh-time sum — a real miss), and — the condition that actually decides it — with
`win_open` reading every counter _before_ it advances the clock and `win_fresh` reading them _after_ it
reads the clock: a counter read after the clock +1 can already include a store of a blob stamped at the
new opening value (thread B allocates `s` at the new value, stores it, bumps its counter; thread A sums,
then reads `s` as its operand → equal sums, born ≥ w → "own" while the store still holds `s`). Exited
threads must leave their counter readable. It also needs the open-time sum carried through the statement
entry, which today carries three 16-bit quarters of one clock (`program_runtime.vs:14930-14939`,
`analyzer.vs:432-434`). Only worth it if a workload keeps windows open across its hot loop.

**Expected impact.** ~16 % of the two-worker gap per the brief's A/B, and proportionally more at four
(research brief, unverified here). Single-worker time: an uncontended read-modify-write per store becomes
an atomic load plus a branch — a small gain, unmeasured here, never a loss. An under-close (a throwing
operand or a trip in any statement `swap!`) silently reverts the whole run to today's clock with
bit-identical output, so the acceptance check must read the count, not just the output: the open-window
count is 0 after the bench exits, and the number of clock read-modify-writes matches the statement swaps
plus the stores made inside windows (§5). Zero semantic change.

**Risks and open questions.** (a) Closed: the five sites above are the only code that touches the
clock; none reads the store count for any purpose but the freshness test. (b) The statement entry's
exceptional exit must still emit the close — if the analyzer wraps the swap in its own `try_table`, the
close goes in the catch arm; otherwise the under-close fail-safe above holds — and today the entries have
no try at all, so after one escaped exception the count stays ≥ 1 for the rest of the run unless a
`try_table` is added around the call to `f`. (c) The freed cell 65472 must not be one `boot.wat`'s slab
image snapshots (`boot.wat:1673` copies 64..124 and 168..184 only, so it is not). (d) Operational: while _any_ window is open on _any_ thread,
every thread bumps again, so a statement `swap!` whose operand evaluation spans a parallel phase (for
example `(swap! a conj (thread-join f))` in statement position) re-creates today's traffic for its
duration. The bench has no such form. (e) The clock's introducing commit is beyond this clone's shallow
boundary (the clock is already present at `ab186bc4d`, 2026-10-04); the invariant's readable authority
is the in-tree comments (`program_runtime.vs:14918-14925`, `retire.vs:79-97`, `alloc.vs:225-230`) and
`docs/semantics.md:72-76`.

### 4.5 Bottleneck 5 — share one compiled module; initialise workers in parallel

**VSv1 precedent.** §2.1: `getPoolWorker` spawned every worker concurrently (`thread.js:647-660`) and
a program could pre-warm the pool (`0cc11c980`). Each worker's init was allocation-free apart from its
own allocator pages; spawn was concurrent and the `ready` handshake was the only ordering. (Two caveats
the record carries: at `1b37d45e` each worker had `resourceLimits` of 512 MB old / 64 MB young
generation, `thread.js:443-446`, which OOM-killed 2–3 of 4 workers until `67a2cd0d4` removed them; and
the concurrent warm-up over-spawned, "6 actually-warmed workers" on 4 cores.) VSv1 also avoided
re-parsing the runtime per
worker: the worker bootstrap enables V8's compile cache "so second-run workers skip module parsing
entirely" (`thread.js:2188-2190`) — the same "compile once, instantiate many" intent as step 1 below.

**Current mechanism.** §3.5: Node host compiles the module once per worker and serialises both spawn
and init; the Rust host shares the module but serialises init under a mutex because init _allocates_
(the replay) on the non-thread-safe shared current pages.

**Proposed solution.**

1. _Rust host (`vs/wasm-threads/wasmtime-host/src/main.rs`), the production runtime:_ it already shares one
   compiled `Arc<Module>` across threads (`:206`) and instantiates concurrently (`:230-235`). Once §4.2
   **Option B** lands — or Option A together with §4.3 Phase A — `vs_worker_init` allocates nothing on
   shared pages, so the `init_mutex` and the `init_done` barrier (`:110-141, 243`) are deleted; workers
   init concurrently and the only ordering left is the load-bearing "all instantiated → `vs_thread_init`
   → go" (`:236-242`; `DESIGN.md` TCB section). Under Option A alone the replay still allocates per leaf
   (`leg!buf`, `string_intern`'s scratch block, `tab_intern`'s 32-byte key and its path copies) and the
   mutex stays. Independently of that, the three thread-id setter calls (`:123-133`) move out of the
   mutex block in the same change: they write only the instance's own globals and need no serialisation.
2. _Node host (`mesh.mjs`):_ deletions only, because the file is JavaScript the tree's policy does not
   admit (§1). The sequential `init` loop (`:86-104`) and its "boot allocator is not thread-safe" rationale
   go with §4.2; the sequential spawn (`:60-79`) can become one `Promise.all` only by _removing_ the
   per-worker await, not by adding orchestration. The obvious further saving — compile once on main and
   post the `WebAssembly.Module` to the workers instead of each worker's own `WebAssembly.compile`
   (`:157`) — is **not** proposed, because it would grow `mesh.mjs`; it is noted here so no lane
   rediscovers it as an oversight.

**Semantic alignment.** Identical observable behaviour; VSv1's "pool ready before the first dispatch"
contract is preserved by the existing ready/go barriers.

**Expected impact.** Startup only: per-worker compile of a ~4 MB module and N serialised inits. Not a
500k-row term; it dominates small inputs and the "latency" mode of `toolchain/wasm-threads/bench-canon.vs`.
Magnitude unmeasured here.

**Risks.** The Rust host's `instantiate` writes active data segments into shared memory per instance
(`main.rs:105-107`); concurrent instantiation is already the case there and is unaffected. Two hazards
the serialisation currently hides must be gone before inits overlap: `init_active` is one shared TCB word
(§4.2 deletes it), and the lazily published header-cell registries are plain check-then-store — the var
registry root at 264 (`vars.wat:73-80`), the box-cache pointer at 65532 and the tables hung off it
(`program_runtime.vs:15026-15033`) — so two inits that both find a cell empty would each allocate and one
table would be lost. §4.2 Option A's init does no `vr-set`, but it is not clear of the box table: its per-leaf work is
`alloc_sized` (through `alloc_block`, compare-and-swap-safe, merely contended until §4.3), `string_intern`
for string leaves (its own lock, `string.vs:206-230`) and `tab_intern` for keyword and char leaves, which
reads `bcache()` — latching 65532 if empty — and publishes the keyword root at `+32788` with a plain store
(§4.2 risk e). Serialised, that is harmless; concurrent, it is the race named above — hence the Option B /
Phase A precondition in step 1. Main's `_start` populates those cells before any task runs. The bench was compiled, transformed and run here for the 2026-10-11 revision (§0); the concurrent-init change itself was not exercised. `main.rs:116-117` says a `ks_sync` step is
baked into `vs_worker_init` "when the module exports ks_sync"; `transform.py` at the tip contains no
`ks_sync`, so that remark is stale and `vs_worker_init` carries nothing but the replay (verifier grep).

---

## 5. Attack order and the scoreboard

The brief's suggested order is (1) unboxing, (2) charCodeAt cache, (3) minimal init + slurp-once,
(4) thread-local allocation, (5) write clock. After reading VSv1 it holds with one adjustment:
thread-owned pages (§4.3 Phase A) move ahead of the init change because the convoy is what turns the
remaining allocations — kernel-internal ones included — into negative scaling, and because §4.2 and
§4.5 are host/transform-only work that an independent lane can run in parallel with the kernel lanes.

| Order | Design                                                                                                                                             | Touches                                                                                                                                                                                         | Expected scoreboard movement (basis)                                                                                                                                                                        |
| ----- | -------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1     | §4.1 unboxed Long rung + `charCodeAt` through the box cache                                                                                        | `jit_wasm.vs`, `backend.vs` (corpus: one bake), `program_runtime.vs` + `program-runtime.wat` (`cca`/`slen`/`$flen`), the name table                                                             | 1-worker time down several times; per-run memory from ≈ 1.1–1.5 GB (brief's measurement / static count) to tens of MB (basis: `box_big` 14× / 6× memory, nqueen 1.47× / 3.4×, `VS-PERF-HISTORY-2026-10.md`) |
| 2     | §4.3 Phase A per-thread current pages                                                                                                              | `alloc.vs` (kernel rebuild + re-cut), `boot.vs` keep-list, the hosts' setter lists                                                                                                              | 2w/4w stop regressing: the measured 48× microbench convoy (brief) is removed; scaling then tracks the remaining allocation volume                                                                           |
| 3     | §4.2 relocation-prefix-only worker init (Option A), publish/adopt (Option B) as the follow-up — or B directly when 4 is wanted before §4.3 Phase A | `transform.py` only; `init_active` and the init-time WASI requirement deleted from both hosts                                                                                                   | N−1 input reads, `boot-init`, template-init, def-store and merge replays gone; garbage output gone; init allocation gone with B (A still interns 625 leaves per worker for the bench, serialised)           |
| 4     | §4.5 parallel worker init (needs 3 as Option B, or 3 as Option A plus 2)                                                                           | `main.rs` (the init mutex and barrier go; the thread-id setters leave the mutex); deletions only in `mesh.mjs`                                                                                  | startup cost ÷ N                                                                                                                                                                                            |
| 5     | §4.4 window-gated store clock                                                                                                                      | `program-runtime.wat` + `program_runtime.vs` (`store_bump`, `win_open`, new `rt-win-close`), `vars.wat` + `vars.vs` (`vr_set` gate), `core.vs` statement entries, one header cell in `alloc.vs` | ~16 % of the 2-worker gap (brief's A/B)                                                                                                                                                                     |
| 6     | §4.3 Phase B owner-only pages + queues                                                                                                             | `alloc.vs`                                                                                                                                                                                      | removes the last per-block atomics; needed for VSv1-level linearity on allocation-heavy workloads                                                                                                           |

**Target.** VSv1's recorded result is 4.1× with 6 workers on 4 cores at 100k rows on the fold bench,
2.0× at 10k and 0.6× at 1k (`67a2cd0d4`; §0) — scaling that depended on chunk size, on a program that
allocated per row through thread-owned pages. It is a _scaling_ precedent, not a speed target: that
bench's serial pipe was 24.4 s for 100k rows, ≈ 244 µs per row (`67a2cd0d4`'s results block), where the
current bench's 1-worker run is 4 s for 500k rows, ≈ 8 µs per row (brief) — VSv2 is already ~30× faster
serially, and what §4.3 borrows from VSv1 is the allocator model that let its per-row allocation scale,
not its absolute speed. With 1–3 landed the current bench's hot loop allocates
less per row than that fold bench did, on the same allocator model, at 5× the row count with one chunk
per worker; near-linear scaling at 4 workers is therefore the expectation, and the 1-worker baseline
should itself fall well below 4 s. These are expectations with the bases named above, not measurements
— rule 19.

**Build and landing path** (so no lane rediscovers it): `jit_wasm.vs`, `backend.vs`, `analyzer.vs` and
`core.vs` are corpus files — any byte change makes `check-artifact-freshness` read STALE until a landing.
A landing is the by-form build over the merged tree (`docs/build.md` §The per-form flow and §A landing:
session-start from the records, mint the edited files' records, `records.py linkstream` →
`toolchain/byform-link` → `toolchain/byform-land`; the generation chain is retired and proves nothing) —
one build per unit with
its change list frozen first (rule 22). `program_runtime.vs` and `vars.vs` edits must be mirrored in
`program-runtime.wat` and `vars.wat`: `scripts/dsl-port-gate` requires the port and the hand WAT to
assemble to identical bytes (`build.md` §The per-form flow). `alloc.vs` edits go through `scripts/kernel-rebuild` →
`wat2wasm` (multi-memory) → `kernel.wasm`, a cut input (`build.md` §The frozen pair). Transform and host edits need
no bake. The §4.3A setter and the §4.2/§4.5 host edits touch the same two host files (`main.rs:124-128`,
`mesh.mjs:134`); those lanes coordinate on those lines.

**How an implementation lane proves each step** (so the done-bar is a gate line, rule 17). The W7DBG
alloc-trace ring is host-seeded (`W7DBG_EN` at cell 53312) and nothing in the tree seeds or drains it any
more (the retired JS host did, `alloc.vs:249-252`), and no `measure1.py` exists under `vs/`; so the gates
are the executable ones:

- The bench at 1w/2w/4w, 500k rows, output byte-identical to today's (`stations=407`), wall time and
  peak RSS per run as `VS-PERF-HISTORY-2026-10.md` records them (`/usr/bin/time -v`), before and after
  each step.
- §4.1 — the 1-worker run's peak RSS against the brief's 67 MB baseline, and the `box_big` probe
  re-run (`VS-PERF-HISTORY-2026-10.md`, probes directory); a per-row block count needs new work — a host
  switch that stores 1 at cell 53312 and drains 53328..65488 at exit — and is named as such.
- §4.3 — the 2w/4w ratios themselves; a compare-and-swap retry counter in `bitmap_alloc` is new work,
  named as such, if the ratios alone do not settle attribution.
- §4.4 — the open-window count reads 0 after the bench exits, and an i32 counter beside the gate (new,
  one header word) shows the number of clock read-modify-writes equals the statement swaps plus the
  stores made inside windows (0 for this bench).
- §4.2 — the transform prints |G| and zero unmatched `global.set`s, and the workers print nothing.
- `toolchain/wasm-threads/bench-canon.vs` `bench` and `latency` modes as the host-side regression check for
  §4.5.

---

## 6. Semantic differences, VSv1 → VSv2, and how each design bridges them

| Topic                                           | VSv1                                                                                                                                                                                                                                                                        | VSv2                                                                      | Bridge                                                                                                                                                       |
| ----------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Numbers                                         | JS doubles (inexact > 2^53), ToUint32 shifts                                                                                                                                                                                                                                | Clojure longs, overflow throws, full tower                                | §4.1 keeps VSv2's contract; unboxing is representation only                                                                                                  |
| Where private state lives                       | per-isolate JS heap                                                                                                                                                                                                                                                         | there is no private heap: everything is slab                              | §4.1 keeps non-escaping values in wasm locals (the only private storage in wasm); §4.3 gives each thread private _allocation rights_ over shared pages       |
| How workers see defs                            | hydration of the worker runtime from the slab `:ns` map; function defs recompiled from `:fn-source` text; `$.<munged>` mirror fixed and a per-call `:ns` walk added on 04-30 (`bc163eb8b`); closure fns recompiled per call (`runtime.js:6316-6339`, `thread.js:1934-1948`) | slab var registry by name (`vars.wat`), read at call time                 | §4.2: registry reads need no new mechanism; main-side `def`s after spawn need the atomic count/root store (§4.2 risk d); only instance globals need an image |
| Literals                                        | interned per isolate (JS strings)                                                                                                                                                                                                                                           | interned once into the shared intern table, pointer in an instance global | §4.2 image                                                                                                                                                   |
| Input file                                      | fold bench: read once on main, lines copied to workers by structured clone (`pmap-sync`); thread-future bench: written to re-read per worker, but produced no result                                                                                                        | read once into a slab string                                              | §4.2 removes the replayed re-read; sharing is free                                                                                                           |
| Allocation                                      | thread-owned pages, host-side policy in JS                                                                                                                                                                                                                                  | shared pages, policy in the kernel                                        | §4.3 moves the same policy into `alloc.vs` (rule 16 arm (a): computation in `.vs`)                                                                           |
| Store clock                                     | none                                                                                                                                                                                                                                                                        | global atomic per store                                                   | §4.4 gates it; VSv1-equivalent cost when no window is open                                                                                                   |
| Startup                                         | parallel spawn, lazy runtime creation                                                                                                                                                                                                                                       | sequential spawn, serialised replay                                       | §4.5 after §4.2 Option B (or Option A plus §4.3 Phase A)                                                                                                     |
| Longs beyond 2^53 through an f64 parameter slot | n/a (doubles)                                                                                                                                                                                                                                                               | inexact today (`backend.vs:307-318` reads the f64 at +16)                 | §4.1's i64 rung makes them exact — a deliberate correctness change                                                                                           |

---

## 7. What needs a prototype before implementation (honest list)

1. **Compile the bench and read `_start`** — DONE for this revision (§0, measured): |G| = 625 (the
   transform prints "worker init globals: 625"), every `global.set` a relocation set, one function-index
   pair, 15 template entries before the program's relocations, and the legacy extractor extracting all of
   it. What remains is behavioural: run the bench's workers with a relocation-only `vs_worker_init` under a
   host and confirm every worker resolves every name (§4.2 Option A's first gate).
   1a. **Which `vars` source is assembled** — `vars.wat` (no lock, plain root load, `vars.wat:40-41, 61,
   95-97`) or its `.vs` twin (`VARS_LOCK` on cell 580 and an atomic root, `vars.vs:77-99`): they diverge
   at this tip although the port gate claims identity (`scripts/dsl-port-gate:26, 42-43`), and the
   answer decides whether §4.2 risk (d) is a real race today. `CLAUDE.md` names `bake-cut` as the
   assembler; no such script exists under `scripts/` here.
2. **Measure the 1-worker split** of time and block count between the numeric rows, `cca`,
   `alloc_block` and `store_bump` (a `--profile` run or the W7DBG ring, `alloc.vs:240-262`) to replace
   the §3.2 estimate with a count.
3. **Typing-pass scope** in `jit_wasm.vs`: `loop`/`recur` slots join over the lattice i32 < f64 < float
   box (`w5-loop-mts` / `w5-join-skip`, `:3004-3040, 2182-2190`) and in a routed namespace land on
   `HOST`/`HOST-F64` (§3.2); results are typed by `w5-arith-rt` / `w5-mul-rt-n` / `w5-counter-step?`
   (`:4256-4310`) and slot demotion by `w5-demote-slots` (`:4318-4332`); the decision points are listed in
   §4.1 risk (a). Size the change there.
4. **The ring shrink for the two header words** (§4.4 step 1, §4.3 step 2): confirm `W7DBG_CAP` 760 → 759
   frees 65472..65487 cleanly (`alloc.vs:275-289`) and that no other module addresses those bytes.
5. **The operator's verbatim words behind "per John's constraint"** (`toolchain/wasm-threads/DESIGN.md:177-178`):
   whether the ruling forbids thread-local _backing stores and arenas_ (rule 12's text, which §4.3
   satisfies) or thread _affinity_ of shared-slab pages (which would rule §4.3 out). Not in the tree;
   needs the operator.
6. **Why `retire_min_safe_epoch` trapped** (`retire.vs:293-298`): the root cause gates deferred
   retirement, which §4.3 Phase B's queued frees ride on. Phase A does not depend on it.
7. **Which bench version produced 4 s / 14 s / 35 s** (§0): pre-`259c586fa` (`aget` on an int-array of
   boxes) or the tip (`charCodeAt`). Needs the measurement log or a re-run of both.
8. **"Strings/keywords do not survive the worker→main trip yet (they read back as nil)"**
   (`bench_parallel_wasm.vs:6-8`): with the intern and keyword tables slab-resident, the likeliest cause is
   the same per-instance relocated-leaf globals §4.2 fixes (a worker without them reads 0 for every name).
   Retest after §4.2; if it persists, read `closures.wat`'s result handling and the keyword table rooted at
   the box table's `+32788`.
9. **The registry row count** each `h.V` → `vr-get` scan walks for the bench (≈ 22 defs plus `vs.thread`'s
   and any prelude rows; `vars.wat:129-144` is linear): from the linked program's registry or `.names`.
10. **Whether applying the `def`'d fn value `byte-at` allocates** (a frame or captures block): read
    `boot.wat` §5.3's resolution order for `(S, n)` and `closures.wat`'s `invoke.d1` chain.

**Closed by static reading in this pass** (no prototype needed): the charCodeAt arm's boxing (`cca` →
raw `runtime_box_i32`, §3.2); every reader of the clock cell (five sites, §4.4); `int-array` element
representation (stores the handed word, coercion only at construction, §4.1 risk b); the `0xFFFFFFFF`
literal is boxed fresh per use and `0x01000193` is a stable `bdm` hit (`d-emit-literal`,
`backend.vs:598-604`; the literal-row DOUBLE cache does not cover this path, §3.2); the hash local `h` is a
float-box slot (`w5-join-skip`, §3.2); the inline arithmetic arms still exist and why they do not fire
(§3.2); the owner-id collision and the missing drain, owner filter and exit hook in the owner-page
machinery (§3.3, §4.3); the header has no free cell and how one is made (§4.4 step 1).

---

## 8. Adversarial review outcomes

Five independent refuters read the draft against the sources (static only), each with one lens. Every
refuted or weakened claim they reported has been corrected in the text above; this section records the
verdicts so a reader knows what was tested.

1. **VSv1 fidelity.** Refuted the draft's original attribution of the 4× to `bench_parallel.vs` and its
   "nothing allocated in the slab" narrative: the recorded 4.1× is the fold bench, which allocated per row
   through thread-owned pages, and `bench_parallel.vs` produced no output on the April trunk (§0, §1,
   §2.3). Also corrected: `int-array` and `js/Array.` were slab-backed in VSv1; worker-side `$.userFn`
   resolution landed 04-30 (`bc163eb8b`); several line drifts. The bootstrap, allocator and no-write-clock
   claims stand.
2. **Semantic safety.** Refuted three claims, all now fixed: "every observable value is identical" (longs
   past 2^53 through an f64 parameter slot become exact — a named correctness change, §4.1, §6);
   owner id 0 collides with main's thread id (§4.3 step 1); and "none re-introduces JavaScript" while
   §4.5 grew `mesh.mjs`, a file the JS census refuses (§1, §4.5). Weakened and fixed: `quot`/`rem` guards,
   the 8-slot return queue's overflow fallback, row 0 of the current-page table pinned by `boot.wat`'s
   image snapshot, the var registry's single-writer contract, over-close as the clock gate's unsafe
   direction. Rule 12's reading of thread-owned pages stands.
3. **Implementability.** Spot-checked 60+ VSv2 citations: the load-bearing mechanisms stand; eleven
   line drifts and two mis-attributions (`slen` is the `h.g` arm, `=` is `num-equals`) corrected; settled
   two items the draft had left to a prototype (`h` is a float box; the literals' boxing); unified the
   per-row and per-run counts; added the build/landing path, the link keep-list and host setter lists,
   the statement-entry names and the executable gates (§4.1 risk a, §4.3 step 1, §4.4 step 2, §5).
4. **Clock-gate breaker.** Could not construct an interleaving on which the gated clock answers
   `rt-win-fresh?` differently from today's. Proved invariant: a bump is suppressed only when its count
   load read 0, which places that load outside every window's [increment, decrement] interval; before a
   window's increment every value the store can place was already stamped below that window's opening
   value (at all 14 `store_bump` callers the stored value is in hand when the bump runs), and after the
   decrement the fresh test has already run (it is `prog-h-state-commit`'s fourth argument). The four
   preconditions, all now stated in §4.4: (i) the count increment precedes the clock +1 in `win_open`;
   (ii) the decrement follows the last `rt-win-fresh?` of the statement, exactly once per open;
   (iii) `store_bump`'s count load is a sequentially consistent atomic; (iv) the count's floor at 0.
   It refuted the draft's proposed home for the count (no free header word exists; the ring shrink
   replaced it) and showed the floor at 0 defends only the no-window-open case. The per-thread-counter
   alternative was shown unsafe unless `win_open` reads the counters before advancing the clock (§4.4).
5. **Publish/adopt breaker.** Refuted one claim and weakened six; all fixed above. Refuted: Option B's
   publish placement "before the first form entry" — the template's inlined init is unconditional for
   anything the shipped CLI links (a pairlink generation; the builder's 7,235 mutable i32 globals are almost all
   template leaves, re-counted here; the program template `valuescript-core.wasm` has 1,117 and the bench's
   `_start` sets 625 — measured after the toolchain install, §0), so the first form entry in the body is the template's
   and precedes the program's relocation loop; the publish now sits after the last `global.set` (§3.5,
   §4.2 step 3). Weakened: the generation-counter re-adopt was dead machinery (globals are set exactly
   once; wasm atomics are all sequentially consistent) and adopt-at-loop-entry would have raced main's
   `_start` — adopt now runs once between the mailbox load and the invoke; `leaf.intern` is `leg!intern`,
   which routes keyword and char leaves to `tab_intern`'s racing plain root store, so Option A is exact
   only under serialised init and §4.5's mutex deletion holds for Option B or Option A + §4.3 Phase A
   (§4.2 Option A, §4.5 step 1); `KS_ON_G` is the one kernel global whose worker value depends on main and
   nothing syncs it (the adopt calls `ks_sync`); the var-registry read path writes (`var_lookup` caches a
   `vr-get-tail` hit with `vr-set`, risk d); the box-table latch and its sub-tables publish with plain
   stores (new risk e); foreign `wasm:` modules bring a per-instance `__stack_pointer` (risk b). Proposed the same-function-index check (`transform.py:173`) as the legacy extractor's failure; the
   toolchain measurement of §0 then refuted it on today's module (one pair; the legacy extractor returns all
   625 groups). Stands: program def values are slab-resident
   (registry at 264) and no per-instance global caches one; thread ids are host-side; regex bands latch
   per instance; one table, never mutated; WASI stays per worker.

## Appendix A — citation index

VSv1 (`1b37d45e` unless noted): `src/vs/thread.js:1-20, 405-500, 507-621, 647-660, 1202-1320,
1637-1700, 1711-1760, 2185-2260`; `src/vs/thread-worker.js:1-78`; `src/vs/core.js:606-640, 829`;
`src/vs/runtime.js:5732-5775, 6190-6205`; `src/vs/jit.js:885-975, 2115-2125`;
`src/vs/eve/thread_alloc.js:1-60, 120-160, 166-300, 306-420`; `src/vs/eve/bitmap.js:26-64`;
`valuescript@ebbdac9e7:bench/1brc/bench_parallel.vs`, `valuescript@ebbdac9e7:bench/1brc/solution_parallel.vs`; commits `fe8d1afda`, `0cc11c980`,
`67a2cd0d4` (messages and stats); `docs/thread-owned-pages-plan.md:1-170`;
`docs/cross-thread-state-plan.md:1-40`.

VSv2 (`ad75944fb`): `toolchain/wasm-threads/tests/progs/bench_parallel_wasm.vs`; `toolchain/wasm-threads/transform.py:1-63, 65-136,
156-231, 233-370, 424-451, 447-542`; `vs/src/vs/kernel/wasm/boot.wat:55-65, 576-580, 1673, 2137-2140,
8741-8849, 9023-9043`; `vs/src/vs/kernel/wasm/interpreter.wat:349-371`; `src/vs/toolchain/bake.vs:563`;
`scripts/dsl-port-gate:26, 42-43`; `vs/scripts/js-census`; `vs/.js-allowlist:34-35`; `toolchain/wasm-threads/mesh.mjs`; `vs/wasm-threads/wasmtime-host/src/main.rs:90-141,
195-260`; `toolchain/wasm-threads/DESIGN.md`; `src/vs/thread.vs:95-120`; `src/vs/kernel/wasm/alloc.vs:40-80,
195-270, 355-375, 440-540, 560-760, 920-1200, 1271-1280, 1662`; `src/vs/kernel/wasm/program_runtime.vs:
2480-2515, 2861, 3640-3660, 3690-3780, 4041-4045, 4260-4300, 7946-7956, 14910-14945, 15021-15140,
17454-17615, 20838-20856, 21150-21180`; `vs/src/vs/kernel/wasm/program-runtime.wat:30-45, 77, 107,
440-462, 8839-8842, 12663`; `vs/src/vs/kernel/wasm/ground.json` row 415; `src/vs/jit_wasm.vs:57, 1425-1440, 2545-2553,
3004-3047, 4258-4332, 7880-7893, 10217-10226, 12237-12245`; `src/vs/wasm/backend.vs:34-35, 85, 101-102,
288-349, 365-391, 405-425, 842-880, 598-604, 1000-1032, 1801-1871, 2420-2493`; `src/vs/core_vars.vs:99,
106, 137`; `src/vs/kernel/wasm/program_runtime.vs:482-495, 3636-3639, 7930-7948, 17364-17374`;
`src/vs/kernel/wasm/retire.vs:293-298, 1233-1268`; `src/vs/kernel/wasm/alloc.vs:102-120, 141,
1052-1053, 1128-1146, 1662-1672`; `vs/src/vs/kernel/wasm/ir.vs:2744-2745`; `src/vs/kernel/wasm/vars.vs:92`;
`src/vs/kernel/wasm/runtime.vs` (`runtime_box_i32`); `vs/src/vs/kernel/wasm/vars.wat:1-95`;
`src/vs/kernel/wasm/vec.vs:84-90`, `sarr.vs:40-46`, `vec_transient.vs:101-141`;
`src/vs/core.vs:8655-8672, 9000-9040, 11222-11251, 15812-15820`; `src/vs/analyzer.vs:4915-4940,
6740-6830`; `src/vs/analyzer_scope.vs:530-545`; `src/vs/jit_wasm.vs:480-495, 3899-3925`;
`src/vs/wasm/backend.vs:85, 101-102, 271-450`; `valuescript@ebbdac9e7:bench/VS-PERF-HISTORY-2026-10.md`;
`valuescript@ebbdac9e7:bench/1brc/PERF_INVESTIGATION.md`; `docs/architecture.md:72-80`; `src/vs/toolchain/bake.vs:2355`;
`vs/src/vs/kernel/wasm/boot.wat:579-580, 1985, 3574-3586, 7724-7794, 8710, 8779-8783, 9046-9048`;
`src/vs/kernel/wasm/valuescript.manifest.json` (`generation.maker`) and `valuescript.wasm` (global and
export sections, parsed); `src/vs/kernel/wasm/program_runtime.vs:15024-15033, 15073-15080, 18374-18400,
20197-20231, 20413-20433`; `src/vs/kernel/wasm/ks.vs:70-98`; `src/vs/kernel/wasm/string.vs:142-150,
169-213`; `vs/src/vs/kernel/wasm/vars.wat:38-41, 68-126`; `src/vs/wasm/parse.vs:5426-5457`;
`toolchain/wasm-threads/transform.py:162-173`; commits `b1973a4`,
`87de85192`, `923011fcc`, `283ab6a90`.
