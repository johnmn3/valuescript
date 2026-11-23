# Size classes — atom reclamation across the slab's sixteen classes (slice 3)

**Validated** (2026-10-06, 5:48–6:05 PM ET — [README.md](README.md) §5): retire_size_class_test.vs 135/0 and retire_size_class_line_test.vs 53/0 on the work's land #2; epoch_large_scale_test's test 4 traps there as at BASE.

Lane, slice 3, base `948192b9` (the work's design
commit on `6bb84879a`). Every measurement below ran on that base's committed builder (`vs/bin/vs`, wasmtime 45.0.1)
on 2026-10-06. Tags: **verified here (time ET)** — run on this box; **by reading** — read in the source at the base
(file:line); **don't know** — neither.

Files: [`vs/test/vs/retire_size_class_test.vs`](../../test/vs/retire_size_class_test.vs) (the per-class census
scenarios — it needs README §4's rows `(js/kr.alloc_class_audit)` and `(js/kr.retire_collect old new)`, so at BASE it
links and trips at its first audit: `RUN-TRIP form 31 js/kr.alloc_class_audit`) and
[`vs/test/vs/retire_size_class_line_test.vs`](../../test/vs/retire_size_class_line_test.vs) (the scan-budget lines,
an atom past one, HAMT collision nodes — existing rows only: **53 passed, 0 failed at BASE**, verified here 3:55 PM).

## 0. What this slice found

1. **The retire owns classes 7-15, and every scenario holds them at their high-water mark wherever the design releases
   them.** The blocks a committed
   write releases are the node blocks of the atom's own structure — map / set / list roots, HAMT bitmap and collision
   nodes, vector roots, tails, trie leaves and interiors: classes 7-14 — and owned blobs (class 15). Classes 3-6 hold
   only values (boxes, strings, keyword and key leaves) and per-call staging; the retire never releases a value below
   class 15, by design (`retire.vs` VALUE OWNERSHIP). Classes 0-2 hold nothing a program makes (§1). On a diagnostic
   copy whose class census emulates `alloc_class_audit` (§3), the 16 churn scenarios of `retire_size_class_test.vs`
   keep classes 7-15 flat over 1,000-4,100 writes after a warm-up — save what the design keeps: a nested map's inner
   versions (classes 7-10, one each a write) and every version of a list atom (class 7) — **135 passed, 0 failed**
   (verified here 4:14 PM).
2. **The write path leaks three per-call blocks — not the retire's, outside this slice's files** (§3.3): a map write's
   minted key (2 blocks a write: `kmap.vs` `tkn` / `tks` never free their staging, `program-runtime.wat` `$passoc` /
   `rt-coll-map-dissoc` never free the key leaf), a vector `assoc`'s 288-B ExtCID staging (`$pvassoc`), and a 32-B
   block per `pop` (not traced to its builder). Under churn they grow classes 3, 4, 6 (8 for an 800-B key) by exactly
   their rate; the test bounds those classes by the rate and never asserts them flat.
3. **The scan-budget line per shape** (§4): a write releases nothing once the scan of the new value and the mark
   passes 8,192 visits — a vector of numbers at 7,935 elements (3,967 with a same-size mark), a map of numbers at
   ~6,585 entries, keyword keys ~6,530, a set ~6,600, and as low as ~1,886 for a map of `[n n]` values. A list is never
   read through: every write of a list atom is inconclusive.
4. **HAMT collision nodes are constructible from a program** (§5): two 799-byte strings whose xxh3_128 collide. The
   retire's collision arms are sound under churn. **A kernel defect found:** `hamt.vs` `node_collect` (`hm_keys` /
   `hm_vals` — `keys`, `vals`, `seq`, `=`, printing) has no collision arm and walks the node's hash and entries as
   child slots: a memory fault.
5. **`epoch_large_scale_test` is not waiting on atom reclamation** (§6): its four workloads allocate ~2.1 GiB in one
   process; the retire, as designed, releases almost none of it (three tests write through swap fns the protocol does
   not know; the fourth passes its scan line at ~1,900 entries), and 55 % of each swap's bytes are non-atom
   temporaries. No `retire.vs` change; the test is unchanged.

## 1. The sixteen classes

`alloc.vs`'s table (header lines 7-39, `size_to_class` / `class_to_block_size`): bitmap classes 0-14 in 1 MB regions,
class 15 a coalescing page of variable descriptors. What a program puts in each — by reading the allocation sites,
and measured per write (§3.2):

| class |      block | what a linked program allocates there                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | the retire               |
| ----: | ---------: | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------ |
|     0 |        4 B | nothing — no site asks for ≤ 4 B (every block carries a 16-B type-CID, invariant B; `$alloc_sized` rounds every size ≤ 64 B up to class 4, `program-runtime.wat:366`)                                                                                                                                                                                                                                                                                                                                 | —                        |
|     1 |        8 B | nothing a program reaches — the one size-to-class caller that can ask for 8 B is `boot.wat:538` `$print_str` of an empty string, the builder's own printer                                                                                                                                                                                                                                                                                                                                            | —                        |
|     2 |       16 B | nothing a program reaches — the kernel readers' NIL miss blocks (`hamt.vs:522` `hm_get_off_nil`, `vec.vs:354`, `list.vs:269`, `runtime.vs`) and the boot evaluator (`eval.vs:759`); the program runtime tests presence and bounds before those readers (`$k7_hmget`: `kk_kp` first). MEASURED: no class-0, -1 or -2 region ever claimed in any program of this slice (both test files, the epoch test, every probe of this slice, and a mix of 36 read/build operations ×100 — verified here 4:06 PM) | —                        |
|     3 |       32 B | INT32 / FLOAT64 boxes (`runtime_box_i32`: cached below 4,096, memoized direct-mapped past it, `program-runtime.wat:12239`); a keyword's map-key leaf (24 + 1 + text ≤ 7 B); the kernel's per-call staging (`hm_get_off` / `hm_assoc_off` hash and flag blocks — freed); a builder handle                                                                                                                                                                                                              | a value: never           |
|     4 |       64 B | strings ≤ 40 B; a number's map-key leaf (24 + 9 B: `kmap.vs` `tkn` `[0][f64]`) and the key codec's staging; CLO blocks; the retire's own sink (`RT_SINK_CLASS`, freed)                                                                                                                                                                                                                                                                                                                                | a value: never           |
|     5 |      128 B | strings of 41-104 B; `tkr`'s staging (composite keys)                                                                                                                                                                                                                                                                                                                                                                                                                                                 | a value: never           |
|     6 |      288 B | strings of 105-264 B; `hm_assoc_off`'s value-ExtCID staging and `vec_conj_off`'s (both freed); `$pvassoc`'s (kept — §3.3)                                                                                                                                                                                                                                                                                                                                                                             | a value: never           |
|     7 |      576 B | map / set / list roots (517 B); a 1-entry map node (558 B); a list node (517 B + a number); a 1-slot vector tail (521 B); the one-child node above a collision node (525 B)                                                                                                                                                                                                                                                                                                                           | **released**             |
|     8 |      832 B | vector roots (785 B); 2-slot tails (777 B)                                                                                                                                                                                                                                                                                                                                                                                                                                                            | **released**             |
|     9 |    1,088 B | 2-entry map nodes (847 B); 3-slot tails (1,033 B)                                                                                                                                                                                                                                                                                                                                                                                                                                                     | **released**             |
|    10 |    1,600 B | 3-4-entry nodes; 4-5-slot tails                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | **released**             |
|    11 |    2,112 B | ~5-6-entry nodes; 6-7-slot tails                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | **released**             |
|    12 |    3,200 B | ~7-10-entry nodes; 8-11-slot tails; a 2-entry collision node of 800-B keys (2,421 B)                                                                                                                                                                                                                                                                                                                                                                                                                  | **released**             |
|    13 |    4,224 B | ~11-13-entry nodes (a 16-entry map's top node, a 16-keyword map's); 12-15-slot tails                                                                                                                                                                                                                                                                                                                                                                                                                  | **released**             |
|    14 |   10,240 B | 16-32-slot tails, full trie leaves and interiors (8,457 B); 32-child HAMT nodes (8,461 B) and nodes of 14+ inline entries; the retire's candidate table (`RT_CAND_CLASS`, freed)                                                                                                                                                                                                                                                                                                                      | **released**             |
|    15 | > 10,240 B | strings past 10,216 B (owned blobs); the runtime's own tables (`$bcache` 32,796 B, `$bdm` 512 KB — made once)                                                                                                                                                                                                                                                                                                                                                                                         | **owned blobs released** |

A map node is `269 + 256·children + 16·entries + Σ(8 + key + value)` B (`hamt.vs` header), a program's value one
256-B ExtCID and a number key 9 B, so an inline entry costs 289 B; which class a map of `n` keys lands in depends on
how many keys share a 5-bit slot (those sit in a child), so §3.2 gives the measured class per size. A vector tail is
exact-size, `265 + 256·n` B (`vec.vs` `alloc_vec_leaf`), when built by `conj`; a vector built linearly (`vec`, `mapv`,
a literal) has doubling tails (`$vjl`: 1, 2, 4, 8, 16, 32 slots).

## 2. The scenarios and the classes they exercise

`retire_size_class_test.vs`, each after a warm-up and one unmeasured pass (§3.1):

| deftest                                                  | the atom                                                                                                                                                            | what one write allocates (§3.2)                                                                                             | released by the retire                | kept, by design                                                              | leaked by the write path    |
| -------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- | ------------------------------------- | ---------------------------------------------------------------------------- | --------------------------- |
| `a-vector-refill-walks-its-tail-through-classes-7-to-14` | a vector refilled 0 → 40 by `conj`, then `(reset! a base)`; values from a held pool: class-3 boxes, class-4 short strings and keywords, class-5 and class-6 strings | root (8) + a tail of n + 1 slots: classes 7, 8, 9, 10, 11, 12, 13, 14 as n grows; at 32 the tail becomes the trie leaf (14) | all of it                             | the pool's values                                                            | nothing                     |
| `map-nodes-of-every-class-under-assoc-churn`             | maps of 1, 2, 4, 6, 9, 16, 24, 200, 1,000 numbers                                                                                                                   | root (7) + the path: classes 7, 9, 10, 11, 12, 13, 14, 11+14, 14+14                                                         | root and path                         | values                                                                       | 2 × class 4 (the key)       |
| `a-vector-trie-under-assoc-churn`                        | 1,100 elements                                                                                                                                                      | root (8) + 3 × class 14 (two interiors and the leaf)                                                                        | root and path                         | values                                                                       | 1 × class 6 (`$pvassoc`)    |
| `a-set-under-conj-disj-churn`                            | 12 numbers, `conj`/`disj` of a 13th                                                                                                                                 | root (7) + node (12; sometimes a class-9 child)                                                                             | root and path                         | —                                                                            | 2 × class 4                 |
| `big-strings-are-released-and-their-pages-reused`        | 8 keys → fresh 12,000-B strings                                                                                                                                     | root (7) + node (12) + the blob (15)                                                                                        | root, path, the replaced blob         | —                                                                            | 2 × class 4 (key)           |
| `a-nested-map-releases-its-outer-path-only`              | 16 keys → vectors of 3 maps `{:n :t}`, `assoc-in`                                                                                                                   | outer root (7) + 1-2 outer nodes; inner vector root (8) + its 4-slot tail (10); inner map root (7) + node (9)               | the outer root and nodes              | the inner versions (values of the outer node): classes 7, 8, 9, 10, one each | 1 × class 6, the keys       |
| `a-list-atom-releases-nothing`                           | a 3-element list, `conj` then `pop`                                                                                                                                 | conj: root + node (7, 7); pop: root (7)                                                                                     | nothing — the scan cannot read a list | every version                                                                | 1 × class 3 per `pop`       |
| `a-collision-node-under-churn`                           | 2 colliding 799-B string keys → fresh blobs                                                                                                                         | root (7) + one-child node (7) + collision node (12) + the blob (15)                                                         | all of it                             | —                                                                            | 2 × class 8 (the 800-B key) |
| `classes-0-to-2-hold-no-region`                          | —                                                                                                                                                                   | —                                                                                                                           | —                                     | —                                                                            | —                           |

`retire_size_class_line_test.vs` covers the lines (§4), an atom just below and just above one, and the collision
construction (§5).

## 3. BASE measurements

### 3.1 How: a diagnostic census copy (scratch only, never committed)

The class census row does not exist at BASE. To measure anyway — and to pre-validate the test the coordinator runs
first — each probe and the test file itself were compiled by the committed builder (`vs compile`), disassembled
(`wasm2wat --enable-all --no-debug-names`), and the body of `prog:vs.core/rt-kstat-c15` (the `alloc_c15_audit` row,
index from the `.names` file) patched to call a scratch WAT function instead of the kernel's audit: the same region
walk as `alloc.vs` `alloc_census` (`REGION_CTR` @0, `PAGE_MAGIC` @+0, class @+20, total blocks @+32, bitmap @+36; live
= the bitmap's popcount), writing 12 of README §4's 32 entries per call, cycling through three calls (a counter in
the unused W7DBG ring cell 53328). Reassembled with `wat2wasm --enable-all`, run under the launcher's flags. In the
test file only four helpers differ (`audit`, `live`, `regions`, `collect`; `collect` became
`(nth (js/kr.retire_diff_stats old new) 0)`, which counts exactly what `retire_tree_collect` counts and frees the
throwaway `old` the test hands it). The scripts sit in this session's scratch directory; nothing in the tree changed.

Three effects that are the TEST LOOP's, not the atom's, shaped the file (all verified here, 4:00-4:04 PM): a `nil`
in a value position mints a 32-B NIL block (`runtime_box_nil`, as `core.vs:7872-7878` records), so a `dotimes` whose
body ends in a value (`if`, `when`) mints one an iteration, and entering a nested `dotimes` one or two
— so the refill is a `loop`/`recur` with the write as a statement; `(mod i 1)` handed to a swap costs a 32-B block a
write (`rem` does not); and the small-int box cache boxes each number below 4,096 the first time a program sees it
(~1,700 blocks over a first 2,000-write loop) — so every scenario runs one unmeasured pass before the census.

### 3.2 What one write allocates, per class (verified here, ~4:04 PM)

200 writes of one held base, results dropped (nothing reclaims them), less a control loop; blocks per write:

| write                                                                  | classes (blocks)                                                  |
| ---------------------------------------------------------------------- | ----------------------------------------------------------------- |
| `(assoc v 0 x)`, v of 1 / 2 / 3 / 4 / 6 / 8 / 12 / 16 / 32 (tail only) | 6 + 8 + one tail of class 7 / 8 / 9 / 10 / 11 / 12 / 13 / 14 / 14 |
| `(assoc v 0 x)`, v of 100 / 1,100                                      | 6 + 8 + 2 × 14 / 3 × 14                                           |
| `(conj v x)`, v of 0 / 1 / 2 / 3-4 / 5-6 / 7-8 / 11-12 / 15-31         | 8 + a tail of class 7 / 8 / 9 / 10 / 11 / 12 / 13 / 14            |
| `(conj v x)`, v of 32 / 33                                             | 8 + 7 (the full tail becomes the trie leaf) / 8 + 8               |
| `(pop v)`, v of 12                                                     | 8 + 13 + one class-3 block                                        |
| `(assoc m 0 x)`, m of 1 / 2 / 3-4 / 6 / 9-13 / 14-18 / 20-24 numbers   | 4, 4 + 7 + a node of class 7 / 9 / 10 / 11 / 12 / 13 / 14         |
| `(assoc m 0 x)`, m of 200 / 1,000                                      | 4, 4 + 7 + 11 + 14 / 4, 4 + 7 + 14 + 14                           |
| `(dissoc m 0)`, m of 1                                                 | 4, 4 + 7                                                          |
| `(conj s x)`, s of 12                                                  | 4, 4 + 7 + 12 (+ 9 in 29 % of writes: a split)                    |
| `(assoc m k x)`, 16 keywords                                           | 3 + 4 + 7 + 13 (+ 9 / 10 in some writes)                          |
| `(conj l x)` / `(pop l)`, a list of 3                                  | 7 + 7 / 7 + one class-3 block                                     |

### 3.3 Churn, the census before and after (verified here, 4:14:00-4:14:07 PM; `retire_size_class_test.vs` on the

diagnostic copy, 135 passed, 0 failed)

Live-block growth per class 0-14 over the measured pass, less one audit's own blocks:

| scenario (writes)                 |     3 |     4 |     6 |     7 |               8 |     9 |    10 | 11-14 | regions claimed                             |
| --------------------------------- | ----: | ----: | ----: | ----: | --------------: | ----: | ----: | ----: | ------------------------------------------- |
| vector refill, 100 rounds (4,100) |     1 |     0 |     0 |     0 |               0 |     0 |     0 |     0 | none                                        |
| maps of 1 … 1,000 (2,000 each)    |     1 | 4,000 |     0 |     0 |               0 |     0 |     0 |     0 | none, but one class-4 region (the map of 2) |
| 1,100-element vector (2,000)      |     0 |     0 | 2,000 |     0 |               0 |     0 |     0 |     0 | one class-6, one class-14 (transient)       |
| set (2,000)                       |     0 | 4,000 |     0 |     0 |               0 |     0 |     0 |     0 | none                                        |
| 8 big strings (2,000)             | 4,000 | 8,000 |     0 |     0 |               0 |     0 |     0 |     0 | none (class 15 none)                        |
| nested map (1,000)                | 4,000 | 7,000 | 1,000 | 1,000 |           1,000 | 1,000 | 1,000 |     0 | classes 3, 6-10                             |
| list (1,000 writes)               |   501 |     0 |     0 | 1,500 |               0 |     0 |     0 |     0 | class 7                                     |
| collision node (2,000)            | 4,000 | 4,000 |     0 |     0 | 4,000 (class 8) |     0 |     0 |     0 | class 8 ×3; class 15 none                   |

Read: the retire's classes (7-14 and 15) stay flat wherever the design releases them; the nested map's classes 7-10
grow by its inner versions (one block a class a write — VALUE OWNERSHIP); the list keeps every version (§4). Every
other growth is the write path's or the loop's (the big strings' 2 + 2 a write is building `(str base i)`; a keyword
or 800-B key's mint adds class 3 / 8). Every scenario also bounds the memory's pages by what it keeps or leaks (in
whole regions, one per growing class), and reads its atom back in full (every index, key and pool value).

**The write path's leaks (outside this slice's files; each needs a kernel / runtime change and a rebuild):**

| leak                              | site (by reading, BASE)                                                                                                                                                                                                                                                                                                                                                                                                                                              | measured                                                                                                        | the fix it needs                                                                                                                                                                                                                                    |
| --------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a map write's key, 2 blocks       | `kmap.vs:22-26` `tkn` / `tks` copy their `km_alloc_sized` staging into `string_create`'s leaf and never free it; `program-runtime.wat:14617` `$passoc` and `:16876` `rt-coll-map-dissoc` mint the key (`$k7tokey`) and never free it after `hm_assoc_off` / `hm_dissoc_off` copied its bytes into the node (`hamt.vs` `make_single_entry_node`: `memory-copy` of the key bytes; the `$zipmap` comment at `:12499`, "the block stays live in the map", misreads this) | 2 class-4 blocks a number-key write; class 3 + class 4 for a short keyword; 2 × class 8 for an 800-B string key | free the staging in `tkn` / `tks` after `string_create` (a read leaks it too: `$k7_hmget` frees its key leaf, not the codec's staging); `$kk_free` the minted key after the kernel write in `$passoc` and `rt-coll-map-dissoc`, as `$k7_hmget` does |
| a vector `assoc`'s staging, 288 B | `program-runtime.wat:14638` `$pvassoc` stages the value's ExtCID in a fresh class-6 block for `vec_assoc_n`, which copies it (`vec.vs:1584`), and never frees it — the twin of FIXES-sf3-f22.md D1 §4 defect 1 (`vec_conj_off`, fixed)                                                                                                                                                                                                                               | 1 class-6 block a write                                                                                         | `$kk_free` the staging after `vec_assoc_n`                                                                                                                                                                                                          |
| a `pop`, 32 B                     | not traced (`core.vs:5805` `prog--pop--1` → `rt-vpop` / `rt-seq-from`); vectors and lists alike. The same one block a call: `peek`, `next`, a program's `(count v)`; none: `subvec`, `rest`, `(= 1 0)` (verified here 4:14 PM) — so not the kernel pop                                                                                                                                                                                                               | 1 class-3 block a `pop`                                                                                         | don't know until traced                                                                                                                                                                                                                             |

## 4. The scan-budget line, per shape

A committed write releases a nominated node only when the scan of the new value (and of the escape mark, when it is a
block) finishes within `RT_SCAN_BUDGET` = 8,192 visits; an inconclusive scan releases nothing — by design, FIXES-sf3-f22.md
D1 §10.5's trade-off (`retire.vs:250-258`). A visit is a node, a collection value or an element; a map's scalar keys
(a number, keyword or string key is kv bytes, never a 256-B slot) cost none; a plain scalar value costs one. The line
is the first size whose write is inconclusive, measured by the receipt of one write on a fresh path copy
(`retire_diff_stats`, field 3), verified here 3:36-3:54 PM:

| shape                               |                              line | at the line                                                                                 |
| ----------------------------------- | --------------------------------: | ------------------------------------------------------------------------------------------- |
| vector of numbers                   |      **7,935** (7,934 conclusive) | 1 root + 248 leaves + 9 interiors + 7,934 elements = 8,192 visits                           |
| vector of numbers, a same-size mark |                             3,967 | the two scans share one budget                                                              |
| map of numbers                      | 6,585 (step 5: in (6,580, 6,585]) | ~1.24 visits an entry (its value, ~0.24 nodes)                                              |
| map of numbers, a same-size mark    |         3,100 (in (3,095, 3,100]) |                                                                                             |
| map of keyword keys                 |         6,530 (in (6,525, 6,530]) | keys cost no visit                                                                          |
| set of numbers                      |         6,600 (in (6,575, 6,600]) | a program set is a map root flagged @+517 — scanned as a map                                |
| map of `[n n]`                      |         1,886 (in (1,884, 1,886]) | root + tail + 2 elements a value                                                            |
| map of `{:a n}`                     |         2,456 (in (2,454, 2,456]) | root + node + 1 value a value                                                               |
| vector of `{:a n}`                  |         2,702 (in (2,700, 2,702]) |                                                                                             |
| list                                |                        0 — always | the scan cannot read a list (inline value copies): `[0 0 1 1 0 0]` for a conj on 3 elements |
| a value holding a fn                |                        0 — always | a CLO block is not walked (FIXES-sf3-f22.md D1 §10.5)                                       |

Through an atom (the value built by statement `conj`-swaps so the mark stays the initial `[]` — an atom marks its
initial value, and a same-size mark halves the line): 400 `assoc`-swaps on a 7,800-element vector grow the memory
**0 pages**; on 8,100 elements **208 pages** (~33 KB a write: root, two interiors, a leaf, kept), verified here
3:56 PM. `retire_size_class_line_test.vs` pins each line at a size on either side of it.

The epoch test's own shapes (§6): its test-2 map (`{:val i :data s}` values) passes its line at **1,900** entries
(verified here 3:46 PM); its test-1/3 maps (`{:payload … :tags […] :depth {…}}` values) at a few hundred, and a write
there released nothing even with known swap fns (E5 below).

## 5. HAMT collision nodes

**How the kernel hashes a key** (by reading). A program map mints each key canonical (`program-runtime.wat` `$k7tokey`):
a number `[0][f64]` (`kmap.vs` `tkn`), a string `[1][text]` (`$str_key` → `tks`; `[1][3][text]` when the text leads with
`:`, 0x03 or 0x04), a keyword its text's string key, a collection a `tkr` leaf `[4][sha32]`. `hm_assoc_off` hashes the
key leaf's bytes with `xxh3_128` (`hamt.vs` `key_canonical_span` → `xxhash.vs`), a transcription of XXH3-128 with the
default secret. A collision node is made when two different keys' 128-bit hashes are equal (`hamt.vs:1598-1610`; or
equal in the 125 bits the 25 levels use, `:1102-1107`).

**Colliding keys can be constructed.** Past 240 bytes XXH3 accumulates each 8-byte work additively
(`xxhash.vs:375-400` `accumulate_512`): data word `d` of lane `i` adds `d` to `acc[i^1]` and `lo32(d^k)·hi32(d^k)` to
`acc[i]`, `k` the secret word at `8(stripe + i)`. Toggling bit 32 of work 1 in stripe 0 (span bytes 8-15) and in
stripe 10 (span bytes 648-655) changes `Σd` by `+2³²` and `−2³²` and the products by `−L` and `+L` when both words
have the same `lo32(d^k) = L` and opposite bit 32 — possible because the secret words at offsets 8 and 88 have equal
high bits in their low four bytes (`lo32` XOR `0x6a6e1844`) and equal bit 32. With printable text: `(ctext "b" "c")`
and `(ctext "c" "b")` below differ only at text bytes 11 and 651, and both spans (800 bytes, no full block, both
lanes outside the last stripe) end with identical accumulators — hash `7c4408d3f75c54be ecc271bde67c4b72`; a one-byte
control hashes `b2a7633f…`. Computed over a transcription of `xxhash.vs` (its 48 secret words, its accumulate, its
long loop, its merge), verified here 3:50 PM.

```clojure
(defn dots [n] (apply str (repeat n ".")))
(defn ctext [c11 c651] (str "coll..." "aa00" c11 "xyz" (dots 632) "%y^Z" c651 "xyz" (dots 144)))
```

**In the language** (verified here 3:52-3:55 PM): `{KA 1 KB 2}` reads `count` 2, `(get m KA)` 1, `(get m KB)` 2; a
write to either key releases **3** blocks (root, the one-child node, the collision node) where the control pair
`(ctext "b" "b")` / `(ctext "c" "c")` releases 2; a `dissoc` out of the collision node, 3. The retire's collision arms
(`retire.vs:569-583` `rt_collision_node_diff`, `:942-945` the scan's arm) hold under churn: 2,000 fresh-blob writes
alternating the two keys keep classes 7 and 12 flat and claim no class-15 region; both blobs read back
(`retire_size_class_line_test.vs`, and the census in §3.3).

**DEFECT (found here, not fixed: `hamt.vs` is not this slice's file):** `hamt.vs:2662-2731` `node_collect` — the walk
under `hm_keys` / `hm_vals`, so `keys`, `vals`, `seq`, `first`, `=` and printing of a map — has no collision arm (every
other walker has one: `:373`, `:1566`, `:1792`, `:2032`, `:2225`, `:2379`, `:2489`). On a collision node it reads the
collision hash as `data_bm` / `node_bm` and the entries as child slots: `(keys {KA 1 KB 2})` faults, `memory fault at
wasm address 0x2e2e2f33` — a key's `....` bytes read as a node offset, plus 261 (`hamt.vs` `node_collect` ← `hm_keys`
← `program/k7keys` ← `vs.core/vs-keys`, verified here 3:51 PM). The fix it needs: a `T_HAMT_NODE_COLLISION` arm that
walks `count` entries from `HAMTK_COLL_ENTRIES_OFF` with `skip_to_kv`, as `node_dump_kv` does at `:2379`. Until then a
program that ever holds two such keys cannot enumerate the map.

## 6. `epoch_large_scale_test` — the verdict

**The trap** (verified here, 3:25-3:26 PM). `VS_TEST_TIMEOUT=120 vs/bin/vs test -v epoch_large_scale` →
`WALLED(run trap)`, 21 s. Compiled with `--debug` and run: tests 1-3 print PASS, then

    out of memory: no memory left in the slab, building a map. A compiled program frees only what an atom's write replaces (vs/docs/architecture.md, Memory).
    … <wasm function 1910> ← <wasm function 1913> ← program/zipmap ← clo-ab451b24ecf36467 ← … ←
      program/prog:vs.core/rt-call1 ← vs.core/prog-h-state-swap-stmt2 ← form13 ← _start   (wasm `unreachable`)

Test 4's swap fn builds its `entry` map literal (`$zipmap`, `program-runtime.wat:12481`); an allocation inside it (the
key mint or `hm_assoc_off`) answers the allocator's sentinel, and `$zipmap` calls `$oom_map` → `$slab_full` (`:18609`,
`:18668` — the two unnamed frames above it; "building a map" is `$oom_map`'s label), which prints its line only when
the region counter is past `LAST_SOUND_REGION_SLOT` (2,046: all 2,047 1-MB regions claimed, 32,753 pages) or the last
claim's memory was refused, then traps. The `program/zipmap` frame is real — the map literal's builder — not a
misnamed function.

**The arithmetic** (verified here, 3:44:11-3:44:32 PM, an instrumented copy printing the pages and the per-class census
after each test):

| point                              |                                      pages | regions by class (3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15) |
| ---------------------------------- | -----------------------------------------: | -------------------------------------------------------------- |
| start                              |                                        513 | 1 each, 14: 3                                                  |
| after test 1 (5,000 `large-swap`s) |   9,745 (+9,232 = 577 MiB, 118 KiB a swap) | 6 8 1 6 65 62 15 38 6 9 13 362 1                               |
| after test 2 (10,000 `assoc`s)     | 22,065 (+12,320 = 770 MiB, 79 KiB a write) | 11 14 4 12 123 138 32 49 16 30 30 902 1                        |
| after test 3 (4,000 `large-swap`s) |  28,961 (+6,896 = 431 MiB, 110 KiB a swap) | 15 19 4 16 172 187 43 80 20 38 39 1,159 1                      |
| test 4, swap 2,000                 |       32,465 (1.86 pages = 119 KiB a swap) | 17 22 5 18 212 216 49 101 22 40 41 1,268 1                     |

Test 4 needs 3,000 × 1.86 ≈ 5,570 pages and tests 1-3 leave 32,753 − 28,961 = 3,792: it walls at swap ~2,050. The
whole file needs ≈ 34,530 pages — 5 % over the ceiling. At the wall class 14 holds 1,268 of the 2,047 regions
(126,761 live 10,240-B blocks, 1.21 GiB). Run alone, test 4 passes: 513 → 6,577 pages (verified here 3:48 PM).

**Where a swap's bytes go** (verified here, 3:45:50-3:46:55 PM; KiB an iteration, `Δpages × 64 / n`):

| measured                                                                                                    |         KiB |
| ----------------------------------------------------------------------------------------------------------- | ----------: |
| E3 — a new keyword `(keyword (str "w7-" i))` alone: the keyword-intern table's path copy, never freed       |        14.8 |
| E2 — test 1's `entry` literal alone (`$zipmap` path copies per key, the strings, `[:x :y :z]`)              |        31.2 |
| E1 — keyword + entry (`large-swap`'s `let`, no map write)                                                   |        56.3 |
| E4 — `(swap! a large-swap PAD 2 i)` at 5,000 entries                                                        |       101.4 |
| E5 — the same entry written by KNOWN fns `(swap! a assoc k e) (swap! a update :count inc)` at 6,000 entries |        81.9 |
| E6 — the same two writes on a plain value, no atom                                                          |        81.9 |
| test 2's value `{:val i :data …}` alone / its keyword alone                                                 | 10.8 / 14.8 |
| test 2's write below its line (0-1,000 entries) / past it (2,000-10,000)                                    | 33.8 / 57.3 |

So of a large swap's ~101 KiB, ~45 KiB (E4 − E1) is the two path copies of the 5,000-entry map that the atom keeps
and ~56 KiB is non-atom temporaries; of a test-2 write past its line, ~23.5 KiB is the kept path copy.

**Why the atom keeps them — by design, not a defect** (by reading `core.vs:7934-8073`, and E5 = E6):

1. Tests 1, 3 and 4 write through swap fns the protocol does not know — `large-swap` (a program defn) and test 4's
   anonymous fn. `prog-h-state-swap-any` hands them the version marked and never retires the old one: the fn may keep,
   store or embed its argument, and nothing proves these do not.
2. Test 2's `assoc` is known and its writes are retired — until its map passes its scan line at ~1,900 entries; the
   remaining ~8,100 writes are inconclusive and release nothing (§4). A known-fn rewrite of `large-swap` would not help
   either: E5 released nothing at 6,000 entries (E5 = E6).
3. Everything else — keyword-intern path copies (~15 KiB a new keyword, ~20,000 of them), map-literal construction,
   strings — is non-atom allocation, which nothing reclaims (`vs/docs/architecture.md` §Memory: "a run's total
   allocation, not its live data, must fit under the 2 GiB ceiling").

**What would un-wall it.** Atom reclamation alone, if it released every replaced version here, would take back ≈
12,000 × 45 KiB + 8,100 × 23.5 KiB ≈ 713 MiB ≈ 11,400 pages and the run would end near 23,100 pages, inside the
ceiling (an estimate: test 1's path copies are smaller while its map is small). That needs two changes to the design, neither a `retire.vs` defect: (a) the swap protocol retiring after a
program fn it can prove keeps nothing of its argument (an escape analysis the analyzer does not have), and (b) a retire
that can clear a candidate without scanning the whole new value past 8,192 visits — FIXES-sf3-f22.md D1 §10.5's
"per-node summary or ownership marks", a representation change. Without them, a collector for non-atom temporaries
(out of this work) or running each of the four workloads in its own process (each fits alone; the largest, test 2,
claims 770 regions) would do it. **The test is unchanged:** its assertions are not wrong — its comment's premise is
("slab classes approach their 256MB address space limit … 3000 swaps … is the safe headroom after tests 1-3", the eve
mmap2 slab's per-class model; here all classes share one 2 GiB ceiling and the headroom is ~2,050 swaps) — and shrinking
or splitting the workload to fit is weakening the gate's consumer, a decision this slice leaves to
the coordinator with the numbers above. The `testing.md` row "its fourth test executes `unreachable` in
`program/zipmap`" stands, with this cause.

## 7. Reproduce

```
export PATH=/opt/node24/bin:/opt/wabt-npm/node_modules/.bin:$PATH
VS_TEST_TIMEOUT=60 vs/bin/vs test -v 'retire_size_class_line'      # 53 passed, 0 failed at BASE (~9 s)
VS_TEST_TIMEOUT=60 vs/bin/vs test -v 'retire_size_class_test'      # needs README §4's rows (at BASE: RUN-TRIP form 31)
VS_TEST_TIMEOUT=120 vs/bin/vs test -v 'epoch_large_scale'          # WALLED(run trap), ~21 s
vs/bin/vs run vs/test/vs/retire_size_class_line_test.vs            # prints the two atom page counts (0 / 208)
```

## 8. Left open

- The write path's three leaks (§3.3) — `kmap.vs`, `program-runtime.wat`; each a kernel / runtime change and a rebuild.
- `hamt.vs` `node_collect`'s missing collision arm (§5).
- The `pop` block's builder, untraced.
- `epoch_large_scale_test` stays WALLED for the reason in §6; un-walling it is a design change or a test decision.
- `retire.vs`: no code change — no defect found in its size-class handling, its collision arms or its scan.
