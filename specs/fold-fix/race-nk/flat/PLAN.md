# The flat API on three hosts — plan (race-nk, 2026-11-17)

The operator, 2026-11-17 (verbatim): "I'd like to get the full api built out. And the full flat api needs to be built
out. And it needs to be integrated into deftype, like in eve. … Maybe put some low level adapters into eve, letting
you plug in the low level primitives like tuples, with the eve impl living over it. Then we can plug in the similar
low level features in CLJ/JVM and CLJS/JS. And try to get it going fast on all 3 hosts."

## What exists (read 2026-11-17, eve atom.broker claude/nice-keller-r7n2fz 78b51e408; valuescript 1brc-race-nice-keller)

- **Eve's flat layer is already the full API**, one `.cljc` (src/eve/flat, 13,269 lines): the EVS1 reader and writer
  (chunk.cljc) and its handles — FlatMap, FlatVec, FlatColVec, FlatList, FlatSet, FlatBatch, FlatRow, FlatRecord,
  FlatTagged — plus columns (column.cljc), the in-place slab-io view (sio.cljc), and **eve-deftype's flat sisters**
  (sister.cljc: every eve-deftype type gets a flat kind whose field reads go to column[row]).
- **What it lacks is a host seam.** chunk.cljc holds 131 reader conditionals; its byte layer (ru8…rf64, varints, the
  `Buf` writer — three `deftype Buf`s) is written per host inline, and the handles reach bytes through it. Its JVM
  numbers are the ones measured 11-17 (fc/pack 67.6 → 7.5 ms after this lane's fixes; get ×407 still a linear key
  walk at 9.8 ms — the KMAP/MAP lookup decodes every key).
- **Eve's adapter pattern is the seam we need** (adapters/README.md, doc/adopter-tiers.md §4 "THE FAST SET"): a
  feature is an interface namespace, an inbuilt portable implementation, and fast host implementations held to the
  portable answer byte for byte by a conformance test (int32, codec, slab-io/vs, crypto …).
- **VS (R7, building):** a FlatMap in VS core over two string leaves (an EVS1 chunk + the HAMT-order leaf), the window
  → chunk builder, and the analyzer's cursor sites (mapv over entries, reduce over vals / a map over vals, count, get),
  every other read forcing a HAMT. Eve's JVM reader reads the VS chunk as it lies.

## The design: one flat implementation (eve's), host primitives plugged under it

```
  eve.flat.chunk / column / sister   ← shared, written ONCE over eve.flat-io (no byte-level host branches)
  ───────────────────────────────────────────────────────────────────────────────
  eve.flat-io  (NEW adapter feature)  chunk bytes · reads · in-place key compare · writer · typed tuples · cursors
     flat-io/portable   byte arrays, plain arithmetic (today's :default arms, moved)       every host, inbuilt
     flat-io/jvm        byteArrayViewVarHandle LE loads, Arrays.mismatch compares,         JVM, bb (fast)
                        a tuple = a vector type over the chunk's bytes (no copy)
     flat-io/js         DataView / Uint8Array.subarray, TextDecoder, a tuple = a           ClojureScript, nbb (fast)
                        typed-array view
     flat-io/vs         a chunk = a VS string leaf; reads = mmap loads at rt-blob-off;     ValueScript (fast)
                        the writer = rt-strleaf + stores (R7's builder); a tuple = VS's
                        row (core's flat-map-row / the U2.2 tuple); the cursor = the
                        compiler's lowering (R7's rd-fc sites, generalized)
```

The contract of `eve.flat-io` (first cut; the conformance test fixes it byte for byte):
- **chunk:** `(chunk bs)` the host's chunk of bytes · `(chunk-len c)`.
- **reads:** `u8 u16 u32 i32 i64 f32 f64` at an absolute offset (little-endian) · `varint` → `[v next]` ·
  `utf8 c off len` → the host's string · `scalar c off` (eve's scalar bytes at off → the value).
- **in place:** `key-cmp c off len k` — the stored key bytes against a host key in eve's key-byte order, no copy (the
  open eve item "in-place key compare") · `bytes= c off len bs`.
- **writer:** `(buf width)` · `put-u8 … put-f64` · `put-bytes` · `align` · `pos` · `seek` · `finish` → chunk bytes.
- **tuples and columns:** `(tuple c data-off n kind)` a row of n fixed-width elements that reads as the host's vector
  without copying · `(col c data-off n kind)` a typed column view (kinds of FORMAT-V1 §5).
- **cursors:** `(cursor c node)` over a VEC / COL / KMAP / BATCH node: `n`, `key-at i`, `val-at i`, `row-at i` — what
  seq, reduce, reduce-kv and the handles' iteration run on.

Eve's handles and sisters then read through these alone; a host makes them fast by plugging its implementation.
On VS, VS core's FlatMap is the VS realization of a KMAP-rooted handle (the R7 type grows into it), so a flat map the
compiler makes and one eve makes are the same value.

## Units, in order (each: measured before, one build where a build is needed, done bar a measurement)

0. **R7 lands** (building 12:3x AM ET) — the VS primitive layer and the compiler's cursor sites. Done bar: flatsem
   twins byte-equal to R6 on three inputs; vanilla answers = cfast's; the repeat / cold tables.
1. **The VS flat map, full API** (VS core): count, get, find, contains?, seq / first / next, keys, vals, reduce,
   reduce-kv, =, hash, print / str / pr-str, map? / coll?, empty / empty?, meta / with-meta, and the writes (assoc,
   dissoc, conj, merge, into, update, transient) answering a HAMT. With it the force is no longer needed for
   correctness — it stays only where it is cheaper. Rows come out as tuples (no fresh vector a row) where the reader
   only reads. Done bar: flatsem extended to every operation, byte-equal to the HAMT program; the core gate battery's
   map tests green with the flat map substituted.
2. **eve.flat-io** (eve repo, this lane's branch): the feature, flat-io/portable (moved, not rewritten), chunk.cljc
   over it with its byte-level conditionals gone, the conformance test (the golden chunks both directions), then
   flat-io/jvm and flat-io/js. Done bar: the flat suite green on JVM, bb and Node; the 1BRC-shape probe (xp/flatx)
   on JVM and Node — pack, get ×407 (target: binary search, from 9.8 ms toward the persistent map's 0.2 ms), seq,
   format — numbers before / after.
3. **flat-io/vs + eve's flat layer on VS** — needs EVE IN VS (task 13: the session compile's form-749 trap and the
   cons-cell name). Done bar: eve's flat suite on VS; flatx on VS beside JVM / Node.
4. **deftype integration** — a record / type value packed flat: VS's defrecord / deftype get eve's two kinds
   (sister.cljc's rule): a map whose values are records becomes a BATCH, a field read on a cursor row is one load
   (`(:min s)` as `(nth s 0)` is today). On eve's side the sisters already exist; on VS they arrive with unit 3, and
   the compiler's field-read lowering is the VS fast path. Done bar: a record-valued fold (vanilla with a defrecord
   Stats) on the flat path with answers = cfast's, and eve's sister tests on all three hosts.

JIT-LOOPBOOL (task 17) is fixed between units 1 and 2: unit 1 writes more typed loops, and the workaround is a tax.
