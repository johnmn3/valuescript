# VSF — a light flat map for VS, read by cursors and transducers over typed chunks

Race-nk lane, written 2026-11-16 11:11 PM ET at the operator's direction (verbatim, 2026-11-16 ~11:10 PM ET): "you can make a
custom version of the flat data … use them with these cursors … transducers over typed chunks to simulate typed views
over data, and using cursors directly over the byte arrays … combined with the design of current flat values, with
cached linear scanning and the pointer table in the root for fast random access … impl'd super fast using the
transducers and cursors over typed chunks or tuples". Eve's FORMAT-V1 (eve doc/flat/FORMAT-V1.md §2, §4, §5) is the
model: a self-describing chunk, typed columns aligned to their element size, a utf-8 column whose n+1 offsets are the
random-access table, keys in ascending byte order (KMAP's canonical order), one leaf block a chunk.

## The value

- A flat map is a struct shape "vs.core/FlatMap" (the LineView pattern, core.vs line-view-bundle): fields
  [bytes (ref: one STRING_LEAF holding the chunk), n (int32)]. THE TALLY counts the struct and its one leaf and never
  reads the chunk: nothing inside it names a block (FORMAT-V1 §7's "closed" chunk). No kernel change.
- The chunk (little-endian, offsets from the payload start, 8-aligned):
  | off | field                                                               |
  | --: | ------------------------------------------------------------------- |
  |   0 | magic "VSF1"                                                        |
  |   4 | n u32 — rows                                                        |
  |   8 | ncols u32 — value fields per row                                    |
  |  12 | kind u32 — the value columns' element kind (FORMAT-V1 §5: 10 = i64) |
  |  16 | koff u32 — the key offset table: n+1 u32 (the root's pointer table) |
  |  20 | kbytes u32 — the key bytes                                          |
  |  24 | cols u32 — column 0's data; column c at cols + 8·n·c                |
  |  28 | flags u32 — bit 0 keys ascending by bytes                           |
- Rows are in ascending key-byte order: (get m k) is a binary search over the offset table; a cursor walks rows in
  order and keeps its last row (cached linear scan: sequential access is O(1) a step).

## Reads (stage 1: a citizen)

count, get / contains? / find, seq (entries), reduce, reduce-kv, keys, vals, first, empty?, map? / coll? / seqable?,
=, hash, pr-str / str / print — answered from the chunk. A row's value is a uniform int64 tuple (c-speed U2.2's tuple,
built by struct_alloc + raw puts), a key a string leaf (mmap/bytes over the key bytes). Any write — assoc, dissoc,
conj, merge, into a flat map, transient, update, with-meta — promotes to a persistent map first (the window→HAMT
build rt-row-map does today), then writes. Tuple fixes carried here: (rseq tuple) answers its reverse; a tuple key
over a vector-keyed map no longer traps (-c2-get3 routes it through the key-classifying path).

## Cursors and transducers (stage 2: fast)

The analyzer's root-form hook (beside R4's eager map) rewrites a reduce / reduce-kv / mapv / transduce whose source
is a map, vals, keys or vector into (if (flat-map? c) <cursor loop> <the form as written>):

- the loop's state is the row index in a wasm local; [k v] binds k from the key column and v as a ROW;
- (nth v j) of a row with a literal j is one load from column j (mmap/i64 at cols + 8·(n·j + i)); a row that escapes
  (stored, returned, passed on) is built as a tuple — the only allocation;
- (reduce f init (map g (vals m))) composes g into the step (the transducer over the typed chunk): over a flat map
  it is a loop over the column g reads.
  The fold engine splits a flat source by row ranges, so =>> / the auto-par pass run the same loop per slice.

## Where it starts

rt-row-map answers the flat map: the merged fold window (keys + four fields) copied once into the chunk, sorted by
key bytes. Cold and repeat runs both take it; the fold store's bytes can be the chunk.

## Done bars (measured, rule 18)

- vanilla m5 / v500k answers = cfast's, cold and repeat, 1 and 4 workers.
- rt-row-map's share of a repeat run (11.6% today) under 1%; the phases form (11.3%) under 1% after stage 2.
- the semantics probe (bin/tupsem.vs's checks, extended to a flat map: get, find, keys, vals, seq, =, hash, print,
  assoc → promotes) all ok.

## Revised 2026-11-16 after the probe (supersedes "The value" / "Reads" above where they differ)

- The chunk IS eve's EVS1 packed chunk (FORMAT-V1), not a VS-only "VSF1" layout: KMAP root, a utf-8 key COL (n+1 u32
  offsets), a VEC of i64 COL tuples, keys in eve's key-byte order (string scalar bytes [0x05][len][utf-8]: length first).
  Eve's JVM reader reads it (LOG, probe entry). A second leaf holds the HAMT iteration order (n u32).
- No read arms across core: the flat map lives only in a deferred def (the analyzer's rd machinery — slurp's deferred
  text and the file-range lines use it today). A form whose every read is a cursor site reads it raw; any other read is
  preceded by the force (rd-force-form), which builds the HAMT. So nothing outside the analyzer's sight ever sees it.
- Cursor order = the HAMT's order exactly (kernel xxh3_128 over [0x01][bytes], CHAMP walk) — measured exact on five
  key sets. The frozen change list is in LOG.md.
