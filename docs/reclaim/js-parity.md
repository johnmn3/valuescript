# JS parity — `retire.vs` against the eve walker and reader ring (slice 4)

**Validated** (2026-10-06, 5:48–6:05 PM ET — [README.md](README.md) §5): retire_parity_test.vs 67/0 (with the epoch-0 deftest) and retire_parity_base_test.vs 118/0 on the work's land #2.

Lane, slice, base `948192b93` (2026-10-06). Written
2026-10-06, 3:20–4:15 PM ET. The question: does the wasm twin `src/vs/kernel/wasm/retire.vs` hold the JS VALUE
CONTRACT — the same diffs freed, the same keeps kept, the same epoch gating? Every clause below is either the same, a
difference the twin's own header explains, or a defect with a repro and a proposed patch.

Provenance tags: **verified here (time)** — measured on the committed builder in this session; **by reading** — from
the source cited, not executed; **don't know** — said so where it applies.

## 0. Sources and method

| what | where |
|---|---|
| the JS walker | `vs/src/vs/eve/retire.js` at `a4c38a698` (= `2cb9afe75^`, 2026-09-03, 1,147 lines — the last version before the kernel twin took over; `2cb9afe7` deleted its knc arm). Three walkers: `retireTreeDiff` (eve layout, immediate free, :85-616), `collectRetireOffsets` (deferred collect, :618-932) and, inside the collect walker, the **knc arm** (:634-838) — the one JS walker written over the KERNEL layout. :1010-1147 (remote-atom helpers) have no twin counterpart and are out of scope. |
| the JS reader ring | `vs/src/vs/eve/epoch.js` at `389c1feb5` (= `2daa7e264^`, 2026-09-04, 450 lines); its constants `vs/src/vs/eve/constants.js` :121-145, same commit. |
| the JS gating policy | `vs/src/vs/core_host.vs` at `389c1feb5` — the swap protocol that fed both (ported to `.vs`, still calling the JS): `_tryFlushRetires` :6284-6312, `_retireNewTree` :6342-6359, `-af-retire-enqueue` :8398-8410, `-af-end-read` :8425-8428, `-af-close-frame` / `-af-with-eval-epoch` :8537-8638, `-af-deref` :8694-8715, `-af-cas` :8721-8757, `-af-swap-cas-win` :8759-8794. |
| design context | VSv1's epoch-forgetting design (status 2026-06-10; deleted since): "We do not GC. We forget old epochs." — explicit retire-on-swap, gated by reader epochs. |
| the twin | `vs/src/vs/kernel/wasm/retire.vs` at base `948192b93` (1,181 lines). Its first cut at `2cb9afe75` (591 lines) was a near-verbatim twin of the knc arm, and the differential `vs/test/v_b5_knc_retire_repoint_test.mjs` at `a4c38a698` read "both arms name the same dead set at every step" for maps and sets (120 assocs with splits, replace and dissoc "including the value blocks", set conj/disj) and kernel ⊇ eve for vectors. Every departure since is dated: `51d9ab76` (09-27, the value arm under by-reference values, the reachability scan), `74fef83f` (09-27, the escape mark), `cdc99b16` (10-04, emptied and shrinking vectors), `35ce6a6c` (10-04, the new-value scan; a shape change nominates the old tail and right edge), `87e445b4` (10-05, `kwlf` keyword blocks in the scan). |

Method: each JS behavior was read at its commit and paired with the twin's line; every count the tests assert was
first measured with scratch programs on the committed builder (verified here, 3:30–3:50 PM ET); the tests
(`vs/test/vs/retire_parity_base_test.vs`, `vs/test/vs/retire_parity_test.vs`, §6) carry one deftest per clause.

**"JS n" in the tests and below**: for maps and sets, the knc arm's count (it read the kernel layout); for vectors and
lists, which the knc arm never walked (:831-837 dispatches maps and sets only — a kernel vector or list yielded
nothing), the eve arms' count for the same shape, in the mode named.

## 1. Result

**60 clauses: 32 SAME · 27 DELIBERATELY DIFFERENT · 1 DIFFERENT AND WRONG** (plus two inherited hazards the twin
shares with the JS, listed in §4 and counted SAME) — as measured against the twin at `948192b93`.

**Status after the work's fix** (the coordinator, `retire.vs` `retire_min_safe_epoch`, this work's branch; verified at
the work's validation — vs/docs/reclaim/README.md): §4's D-1 patch is applied as written — the scan runs over the
floor's distance behind a wrapping epoch, and epoch 0 is scanned — so D-1 [E3] is fixed (the twin's i32 epoch now
gates as eve's unbounded one did while the floor trails the epoch by less than 2^31) and the inherited S-1 [E11] is
closed (the twin now DIFFERS from the JS there, deliberately: a reader pinned before the first increment is seen).
S-2 [E12] stays an API hazard with no consumer.

The node walk — what a positional diff frees, the root, the path, the shared subtrees skipped, the SPLIT and SHAPE
CHANGE guards, whole trees against nil, the collect mode's freeing nothing, refused frees — is the JS contract. The
reader ring is eve's, slot for slot. Every difference is in one direction: **the twin frees less where the kernel
shares, and more only where its reachability scan proves the block unreached.** The deliberate differences, one line
each:

- **[O1][O2][O4][L4][V6][M7] VALUE OWNERSHIP** — eve copied each compound value per entry, so freeing a replaced value
  (recursively) was sound there; the kernel stores values BY REFERENCE and shares them (cached boxes, interned
  literals, one block at two keys), so the twin releases a value only when it is an owned blob (a class-15
  STRING_LEAF) that the scan of what stays live does not reach, and never recurses into a collection value
  (retire.vs:31-54; measured trap :44-47; the JS itself measured its value recursion unsound, retire.js:647-655).
- **[K1] what protects a hand-out** — JS: time (a reader's epoch pin, a top-level form at a time); twin: reachability
  (the escape mark, kept for as long as the atom lives).
- **[K2] a kept version** and **[K3][O3] the new-value scan** — JS had neither; a new value that holds the old version
  (an undo history, `[v]`) lost its blocks under the JS diff.
- **[K4] inconclusive scans release nothing** and **[K5] the candidate table is bounded** (2,560) — leak over UAF.
- **[V2][V3][V5] vectors** — JS freed a replaced vector's ROOT only ("no per-node sharing diff"); the twin pairs tail and
  trie positionally and settles every candidate with the scan, so it releases the path a vector edit drops.
- **[V4] a shrunk trie's left part** is never nominated — a known leak.
- **[L2] lists** — the twin stops at any old node the new list holds (JS: at the new head only); **[L3]** but a list new
  value makes the scan inconclusive, so a list-to-list retire releases nothing.
- **[A3] classification** by the CID word AND the tag (the JS read +256 of blocks it did not know were roots);
  **[A4]** an unknown node tag traps (the JS freed it).
- **[O5]** eve's array-map arm has no kernel layout to walk.
- **[C2] one walker for both modes** (JS: the collect mode had its own, root-only for vectors and lists);
  **[C3]** a caller-owned out block with a cap.
- **[X1]** a lost CAS's tree is never released (JS freed it).
- **[E2]** the ring is a region claimed on the first pin (`-1` when the claim fails).
- **[G1]** no deferred queue: a linked program retires at commit, on one thread; **[G2]** no class-15 RETIRED status.

**The defect (DIFFERENT AND WRONG):** [E3] the twin's epoch is an i32 compared signed; eve's was 128-bit. After 2³¹
increments `retire_min_safe_epoch` answers the negative current epoch while readers are pinned. Latent: no linked
program increments the epoch today. Patch in §4.

## 2. Layouts

| | eve (the JS walkers) | kernel (the twin) |
|---|---|---|
| block header | type byte @+0 (retire.js:9-15) | ExtCID 256 B @+0, type tag @+256, payload @+257 (retire.vs:180-220) |
| map / set root | 264 B: `[type][pad:3][count:i32][root ExtCID @+8]` (:44, :262) | count @+257, root child ExtCID @+261 (class 7); a program SET is a MAP root with KNC_FLAG_SET at +517 |
| bitmap node | 12-B header: `[type][flags][kv_total:u16][data_bm @4][node_bm @8]`, children @12 (:10, :42) | data_bm @+261, node_bm @+265, children @+269, then hashes (dc×16) and the kv region |
| collision node | 0x03, count u8 @1, entries @36 (map) / 0x02 @20 (set) (:11, :43) | 0x03 count u8 @+257, entries @+293 (map) · 0x02 entries @+277 (set) |
| vector root | `[cnt @4][shift @8][root ExtCID @12][tail ExtCID @76][tailLen @140]` (:57-63) | count @+257, shift @+261, tail_len @+265, tail ExtCID @+273, trie ExtCID @+529 (class 8) |
| vector node | 32 slots, full size | 32 slots @+265 (class 14) — a TAIL leaf is exact-size, 1–32 slots (vec.vs:465-482) |
| list | header + cells `[next ExtCID @0][vlen @256][value]` (:575, :600-606) | root head ExtCID @+261; node vlen @+257, next @+261, its element inline |
| a map / vector value | an inline scalar, or a Ref ExtCID to a compound (retire.js:120-158) that eve "COPIES … into the slab per entry" (retire.vs:33-35) | a 256-B ExtCID to the value's OWN block, shared (hamt.vs `hm_assoc_off`) |
| a collection KEY | serialized bytes | a 33-B content-addressed `tkr` leaf `[4][sha32]`, recovered through the KI registry at header slot 496 (kmap.vs:49-116) |
| epoch / floor / ring | 128-bit seqlocked epoch @root+20, floor @root+40; a dedicated 1 MB ring region (constants.js:121-145, alloc.js:337-340) | i32 epoch @464, floor @468, ring base @472 (a region claimed on the first pin) (retire.vs:111-121) |

## 3. The clauses

Columns: the JS behavior (path:line at its commit; `retire.js` = `a4c38a698`, `epoch.js` / `core_host.vs` =
`389c1feb5`) · the twin's counterpart (`retire.vs` line at `948192b93`) · verdict · evidence (a deftest: **B** =
`retire_parity_base_test.vs`, runs at BASE; **N** = `retire_parity_test.vs`, needs the new rows; or "by reading").

### A. Entry and dispatch

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| A1 | an old root that IS the new root, or nil, frees nothing (retire.js:86-88; collect :627-629) | `rt_diff` :766-767 | **SAME** | B `a-shared-root-frees-nothing` (0, and `(dissoc m :absent)` answers `m` itself); N `collect-frees-nothing` |
| A2 | an unreadable root is skipped (:91-95, the type read in try/catch) | `rt_root_tag` :365-366 — below the header or past memory → not a root → value arm, nothing walked | **SAME** | by reading |
| A3 | classifies by the eve type byte @+0 (:97-117, :799, :816-817); the knc arm reads the tag @+256 of ANY old block (:674-676, :831-837) and the new root's child slot without checking its kind (:789-790); the eve arms guard a new root of another kind by freeing nodes only (:264-271, :802-809) | classifies by the CID word @+0 AND the tag @+256 (`rt_root_tag` :357-378; header :107-109), pairs the new root only when it is the same kind (:772), else the old tree is dead whole | **DELIBERATELY DIFFERENT** — the twin never reads +256 of a block not known to be a root: +256 lies past a 32-B box, in a neighbour — the hazard the JS's own value arm documented (retire.js:713-719) and fixed for values only. Node counts agree. | B `single-node-map-edits` ("a new value of another kind": 2 = JS's node count) |
| A4 | a node of unknown type under a collection slot is freed anyway (:297-303: neither arm, then `_freeAddr`); the knc arm pushes it alone (:746) | `wasm/unreachable` (:593; header :166-167: "Every failure is loud … rather than freeing by guess") | **DELIBERATELY DIFFERENT** (F1-T4 discipline) | by reading |

### M. Maps and sets (HAMT)

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| M1 | a map against nil: every node and the root (knc :787-793 → :743-784; eve :261-368) | `rt_map_diff` :596-604 → `rt_node_diff` :585-594 with no new node | **SAME** (nodes; the value blocks the JS also pushed are O2) | B `a-whole-map-against-nil` (empty 1, one entry 2, three slots 2); N `collect-frees-nothing`, `the-path-against-the-tree` |
| M2 | an edited single-node map: the root and the node are path-copied, both die; the root header always dies (:279, :569, :792, :811) | :604 | **SAME** | B `single-node-map-edits` (replace / add / dissoc / last entry: 2 each) |
| M3 | children paired by bitmap bit, a shared child (same offset) skipped whole (knc :765-776, :744; eve :337-358, :288) — so a path copy frees the old root and the old path, nothing the new map shares | :495-511, `rt_new_child_for_bit` :470-475, shared :587 | **SAME** | B `a-path-copy-frees-the-path-and-skips-shared-subtrees` ({0 31 1}: 2 / 3 / 3; 300 entries: path both ways equal, node count kept, path < tree); N `the-path-against-the-tree` (all 300 keys) |
| M4 | inline entries paired by hash-slot BIT (knc :684-704, :729-740; eve :183-223, :232-257) | by the 16-B HASH in the new node (`rt_new_value_for_hash` :443-462, :536-539) | **SAME** — at one node and one shift a bit holds at most one inline entry, and an equal 128-bit hash is the same key; where the JS pairs a DIFFERENT key at the same bit, the block is either the same (shared — the twin's scan keeps it, K3) or another (both nominate). The 09-03 differential read equal dead sets "including the value blocks". | by reading; the differential at `a4c38a698` |
| M5 | SPLIT: an old inline entry whose bit is a CHILD in the new node moved down — its value is skipped (knc :737; eve :244, :871) | :536 | **SAME** | B `the-split-guard` (2 candidates: the moved blob is not even nominated) |
| M6 | SHAPE CHANGE at a node (a bitmap node replaced by a collision node): the eve arms free nodes only, values preserved (:326-334, :899-907). The knc arm had no such guard: a non-bitmap new node pairs as null (:754-763) and every old value block is pushed (:780-782 → :733-739, :724) | `new_is_bm` / `shape_changed` :488-493, values skipped :524-525 | **SAME** (as the eve arms; the knc arm's missing guard was a JS defect the twin does not carry). retire.vs:514-516 credits both guards to the knc arm — it carried SPLIT only. | by reading — a collision node needs a full 128-bit hash collision (hamt.vs:1098-1107), not constructible in a test |
| M7 | a collision node: the eve arm frees every compound value with no look at the new side (:374-386); the knc arm pushes the node alone (:746) | each value block is nominated only when the new node is not a collision node holding the same block (`rt_coll_has_value` :555-567, :569-583), and only as an owned blob (O2); the node dies (:594) | **DELIBERATELY DIFFERENT** (VALUE OWNERSHIP, plus the new-side check) | by reading |
| M8 | sets: the map walk with `isSet` (:556-570) | a program SET is a MAP root carrying KNC_FLAG_SET at +517 (program-runtime.wat:12508-12534) — walked as a map, its element the entry's value; `rt_root_tag` also accepts a MAP-CID root tagged 0xEE (:369-371), which no writer produces (hamt.vs writes no 0xEE; a map collision node under it would trap at :593) | **SAME** (nodes) | B `a-new-value-that-holds-the-old-version` ("a set holding the old map"); measured: `(set [1 2 3])` against nil 2, a conj 2 (verified here, ~3:35 PM ET) |
| M9 | eve set elements that are compound Refs are freed (:192-204, :379-381, :983-993) | a set.vs (SETK) set stores serialized SCALAR elements inline (set.vs:39-44: "collection elements are not supported as set elements here"): nothing past the node (:512-513, :570, :938) | **SAME** — no compound element exists to free | by reading |
| M10 | a dissoc that empties a child: the old child dies whole (:355-357 with no new child) | :506-508 (`rt_new_child_for_bit` → 0) | **SAME**. hamt.vs never pulls the last entry of a child up into its parent (`node_dissoc` drops only an emptied child, hamt.vs:1795-1820), so no mirror of the SPLIT guard is needed. | B `a-path-copy-…` ("dissoc 31": 3); N `the-path-against-the-tree` |

### V. Vectors

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| V1 | a vector against nil or another kind: the tail leaf, every trie node, the root — and every value block (:482-505, :512-552) | `rt_vec_diff` :661-722 with no new vector | **SAME** (nodes; values are O2/V6) | B `a-whole-vector-against-nil` (100 elements: 6 — JS 106); N `collect-names-what-free-mode-frees` |
| V2 | a vector replaced by a vector: the ROOT only — "this walker has no per-node sharing diff, so freeing the whole old tree frees live blocks" (:470-481); the knc arm nothing (:831-837) | the tail and the trie paired positionally (:714-722), each dead node a candidate the scan of the new vector settles (K3) | **DELIBERATELY DIFFERENT** — a superset: the JS leaked every path copy; the twin releases it, sound because nothing is released that the new vector or the mark reaches (retire.vs:673-697; `retire_vector_test.vs` pins the refill loop's reuse) | B `a-vector-edit-frees-the-old-path` (conj into the tail 2, assoc into the trie 3, into the tail 2; equal vectors built apart 3 — sharing is identity, never equality) |
| V3 | a SHAPE CHANGE (another height, a tail pushed into the trie, fewer elements): the root only (:477-481) | no position paired: the old root, the old tail and the old trie's RIGHT EDGE are candidates (:698-707, `rt_vec_right_edge` :635-659), the scan keeps what the new vector holds | **DELIBERATELY DIFFERENT** (retire.vs:673-691: a positional pairing after a pop released the leaf the pop moved — "an atom's popped 33-element vector read nil at index 31") | B `a-vector-shape-change` (tail push 2 of 4 candidates, new height 1 of 3 and 1 of 4, pops 2 of 3) |
| V4 | — (the root only) | a shrunk trie's LEFT part is never nominated: it stays allocated (:689-690) | **DELIBERATELY DIFFERENT** (a known leak) | B `a-vector-shape-change` ("an unrelated shorter vector": 4 of the 6 blocks) |
| V5 | an emptied vector (new is a vector): the root only | an empty vector holds no node, so it is no shape change: the old tail and trie die whole (:692-698) | **DELIBERATELY DIFFERENT** (measured: `(reset! a [])` kept 2 × 10,240 B a round) | B `an-emptied-vector` (3); N `collect-names-…` |
| V6 | each slot's value block freed (:512-530) | the positional arm nominates a replaced owned blob (:627-630 → O2); the shape-change arm nominates nodes only, so a blob popped off stays allocated | **DELIBERATELY DIFFERENT** (VALUE OWNERSHIP; a leak, never a release) | B `values-in-vector-slots` (assoc 3; pop 2, the blob intact) |
| V7 | every node walked over 32 slots — "we don't know exact count" (:536-552, :545-548) | every walk bounded by the node's allocation (`eve_vec_node_cap` :610-618, :647, :959) | **SAME** (layout: kernel tail leaves are exact-size, eve nodes were full) | by reading |
| V8 | a single-leaf trie (shift 0, cnt > 32) freed as a leaf (:498-502) | the trie root walked at `shift` itself; shift 0 is a leaf (:717-721) | **SAME** | B (`vecof 40`, `vecof 60` cases) |

### L. Lists

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| L1 | a list against nil: the header and every cell (:574-616) | `rt_list_diff` :727-754 with no new list | **SAME** | B `a-whole-list-against-nil` (4); N `collect-frees-nothing` (4) |
| L2 | list → list, free mode: walk the old cells until the NEW HEAD (:596-598) — right for its live use, a lost CAS of a conj'd list (the losing head cell dies, the current list is its tail), wrong for a committed conj (it frees every cell the new list shares); collect mode (the committed path): the root alone (:815-819) | stop at the first old node the NEW LIST holds anywhere (:739-749) — right for conj and pop alike | **DELIBERATELY DIFFERENT** (the stop rule generalized; sound both ways) | B `a-list-replaced-by-a-list` |
| L3 | (collect) the root: 1 | a list new value is a block the scan cannot read through ("its values are inline copies, which may carry root images", :786-791), so every list → list retire is INCONCLUSIVE and releases nothing (:1031) | **DELIBERATELY DIFFERENT** (leak over UAF). Consequence: L2's stop rule can no longer change a release; a list-valued atom keeps every version. | B `a-list-replaced-by-a-list` (`[0 0 1 1 0 0]`, `[0 0 2 1 0 0]`); N `collect-names-…` |
| L4 | a cell's compound value freed (:602-609) | a kernel list node holds its element inline (program-runtime.wat:6753-6761): nothing to nominate | **DELIBERATELY DIFFERENT** (VALUE OWNERSHIP: an inline copy of a root still references the root's children) | by reading |

### O. Values (VALUE OWNERSHIP)

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| O1 | an old root that is no collection: free mode "Leaf or unknown — free this block directly" (:113-116); collect mode: nothing for a kernel block (its +0 byte is no eve tag — a STRING_LEAF's is 0x32 — and the knc arm takes maps and sets only) | the value arm (:768-771 → `rt_free_value` :385-390): a candidate only if an owned blob (`rt_owned_blob` :345-355), released only if the scan does not reach it | **DELIBERATELY DIFFERENT** (retire.vs:31-54; measured: `(reset! a {:val i …})` ×3,000 trapped — a cached box freed and reused as a builder handle, :44-47) | B `a-non-collection-root` (box, short string, keyword 0; blob 1; a blob the new value holds 0); N `collect-frees-nothing` |
| O2 | a replaced or removed entry's value block is pushed whatever it is — "scalar value block, superseded leaf" (knc :710-726, :724, :734-739); eve frees compound values (:145-158, :232-257) | nominated only as an owned blob (:385-390), released only unreached (:1018-1039) | **DELIBERATELY DIFFERENT** (same reason) | B `single-node-map-edits`, `a-replaced-value-is-released-only-as-an-unreached-owned-blob` (a blob replaced 3 and dissoc'd 3 = JS; a short string 2 vs JS 3) |
| O3 | one block at two keys, one replaced: freed (a use-after-free at the other key) | a candidate the scan of the new value finds alive | **DELIBERATELY DIFFERENT** (K3) | B (`[2 0 3 0 0 2]`, the blob intact at the other key) |
| O4 | a nested collection value recursed into positionally (knc :721-722, by the CID word :713-719; eve every compound :145-158, :848-856). The JS measured this unsound itself: "blocks SHARED ACROSS CONTAINERS … 805 POST-collect re-frees" (:647-655) | never recursed: "its nodes belong to whatever else holds it" (:51-53, :380-384) | **DELIBERATELY DIFFERENT** | B `a-collection-value-is-never-recursed-into` (2 — JS 5) |
| O5 | the eve array-map (0x16) arm: key-matched value diff, data block, header (:390-458) | `RT_T_ARRAYMAP` (:217) is defined but no kernel root carries it: such a block goes to the value arm | **DELIBERATELY DIFFERENT** (no kernel array-map layout; program maps are hamt roots) | by reading |

### F. Freeing discipline

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| F1 | a refused free swallowed — "Non-fatal — block may already be freed or invalid" (:937-954) | `free_block_off` answers 0, counted in the receipt's `refused` (:280-287) | **SAME** (+ the count) | B `a-second-release-is-refused` (`[1 0 1 0 0 1]` then `[1 1 1 0 0 1]`) |
| F2 | an offsets array may name a block twice (one value at two removed keys); the second free is refused | the candidate table is sorted and compacted: each block released once (`rt_sort_unique` :973-1010) | **SAME** (one effective release) | by reading; B (blob at two keys) |
| F3 | a node is read before it is freed (:303 after its children and values) | the same in a walk with no new value (:594, :633); with a new value every node is a candidate released only after the walk and the scan (:1032-1038) | **SAME** | by reading |
| F4 | rule 12: freeing clears a bitmap bit / a descriptor, never the bytes | `free_block_off`; the out block and the table are ordinary caller-freed allocations (:22-29, :1086-1088) | **SAME** | by reading |

### C. The deferred-collect mode

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| C1 | `collectRetireOffsets` "Does NOT free — returns an array of offsets to free later. Must be called while both trees are live (epoch pinned)" (:618-632) | `retire_tree_collect` → mode 1: `rt_emit` writes, never frees (:271-279, :1100-1101) | **SAME** | N `collect-frees-nothing` (counts repeat; the trees read back) |
| C2 | its own walker (:795-932): an eve vector, list, array-map or node root answers the ROOT alone (:815-819); the knc arm maps and sets only (:831-837) | one walker for both modes (`rt_run` :1054-1089); only the sink differs | **DELIBERATELY DIFFERENT** — the deferred mode names exactly what the free mode releases | N `collect-names-what-free-mode-frees` (11 pairs, collect = free) |
| C3 | an unbounded JS array | the first `cap` offsets at the caller's `out`, the count of all (:276-279, :288) | **DELIBERATELY DIFFERENT** (a caller-owned block — rule 12, no arena) | by reading |

### K. What a kept version protects

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| K1 | TIME. A deref pins its epoch for the read only (core_host.vs:8694-8715); a top-level form pins for its whole length (`-af-with-eval-epoch` :8583-8638, closed by `-af-close-frame` :8537-8580); the flush frees an entry once `minSafe − 2` passes its stamp (:6299-6312). Nothing pins a version past the form that read it. | REACHABILITY. The escape mark — the last version handed to user code (retire.vs:56-70; program-runtime.wat `$aretire` :14750-14758) — is the kept version of every retire; whatever it reaches stays, for as long as the atom lives | **DELIBERATELY DIFFERENT** | by reading; the protocol's own tests (`retire_escape_test.vs`) |
| K2 | — no kept-version parameter | `keep` (:1097-1098, :1115-1116): every candidate its scan reaches stays (:1018-1039) | **DELIBERATELY DIFFERENT** | B `a-kept-version-keeps-what-it-reaches` (keep = old: 0 released; an unrelated keep: the path) |
| K3 | — no reachability step: a new value that holds the old version as a VALUE lost its root and path | every node is a candidate whenever a new value or a keep is named (guard :1056-1057), and the new value is scanned (:1027-1030; header :92-105) | **DELIBERATELY DIFFERENT** (measured before it: `{:x 2, :prev #object[]}`, `[[]]`) | B `a-new-value-that-holds-the-old-version` (map, vector, set: 0 released); N `collect-names-…` |
| K4 | — | a scan that meets a block it cannot read through (a list, a rope, an RB root, a builder) or spends its 8,192 visits releases NOTHING (:781-791, :1031; budget :250-259) | **DELIBERATELY DIFFERENT** (leak over UAF) | B `an-inconclusive-scan-releases-nothing` |
| K5 | — unbounded | 2,560 candidates (`RT_CAND_CAP` :246-247, `rt_cand` :290-305); the rest stay allocated | **DELIBERATELY DIFFERENT** | B `the-candidate-table-is-bounded` (90,000 elements, 2,818 nodes: `[2560 0 2560 0 1 2560]`) |
| K6 | — the JS diff knew nothing of key registries | a collection used as a map / set KEY is a 33-B `tkr` leaf over its content SHA, recovered by `keys` through the KI registry (kmap.vs:49-116); the scan reads only 256-B key slots as references (:887-906) and never the registry | **SAME** (neither follows the registry) — sound under the escape-mark protocol: a version a program can key by is a hand-out, so it is marked or covered (README §1, I3). A RAW retire row can release a registered block — §5 O-1 | verified here (§5) |

### X. A lost CAS

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| X1 | `_retireNewTree` (core_host.vs:6342-6359): `retireTreeDiff(new, old, …, 'free')` — the LOSING tree's blocks not shared with the current one, freed at once (never published) | no export releases it (:159-164; the first cut's `retire_tree_abandon` withdrawn): the attempt's path copy stays allocated | **DELIBERATELY DIFFERENT** — "`(f old …)` may be built from blocks held anywhere — `(merge defaults m)` is `defaults`' nodes plus a path copy, and the caller of `compare-and-set!` holds its `new`" | by reading |

### E. The epoch ring

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| E1 | 262,144 i32 counters, slot = epoch mod 262,144 (constants.js:143; epoch.js:165-168) | :177-178, `rt_ring_slot` :1138-1139 | **SAME**. (epoch.js:15-16 says "1M entries × 4 bytes = 4MB … up to 1M swaps behind" — stale against its own constant; the twin follows the constant.) | N `the-ring-has-262144-slots` |
| E2 | a dedicated 1 MB region made with the slab (alloc.js:337-340); `beginRead` without it answers the epoch uncounted (epoch.js:198-199), `0` without a root region (:195-196) | a region claimed on the first pin, published by CAS (`rt_ring_base` :1125-1136); `retire_begin_read` answers `-1` when the claim fails (:1145) | **DELIBERATELY DIFFERENT** (documented :115-121, :126-127: a failed claim is loud) | N `the-ring-before-the-first-pin`, `pin-and-unpin` |
| E3 | the epoch: 128 bits under a seqlock (epoch.js:29-109; constants.js:121-137); `incrementEpoch` answers the NEW value (:143-146) | an i32 at header 464; `retire_epoch_inc` an atomic add answering the new value (:1122-1123); `retire_min_safe_epoch` compares it SIGNED (:1173-1176) | increment: SAME; range: **DIFFERENT AND WRONG** — §4 D-1 | N `pin-and-unpin` (the increment) |
| E4 | `getCurrentEpoch` (:134-136) | `retire_epoch_current` :1119-1120 | **SAME** | N `pin-and-unpin` |
| E5 | `beginRead`: read the epoch, increment its slot, answer the epoch (:194-201) | `retire_begin_read` :1141-1148 | **SAME** — including the window between the read and the increment, which the JS flush covered with its `− 2` margin (core_host.vs:6307) | N `pin-and-unpin` |
| E6 | `endRead`: decrement; no ring → no-op (:206-209) | `retire_end_read` :1150-1155 (no ring → answers 0) | **SAME** | N `the-ring-before-the-first-pin`, `pin-and-unpin` |
| E7 | `loadEpochReaders` (:181-183) | `retire_readers` :1157-1160 (0 before the ring exists) | **SAME** | N `pin-and-unpin` |
| E8 | `getMinSafeEpoch`: the first epoch in [max(lastSwept, 1) .. current] with readers > 0, else the current epoch (:219-232) | `retire_min_safe_epoch` :1166-1180, "eve getMinSafeEpoch verbatim" | **SAME** | N `min-safe-is-the-lowest-pinned-epoch` |
| E9 | no ring → the current epoch (:221-222) | :1172 | **SAME** | N `the-ring-before-the-first-pin` |
| E10 | `setLastSwept` (:153-156); the scan starts at the floor (:224-225). `getLastSwept` (:149-151) | `retire_set_last_swept` :1162-1164, the floor read only by the scan (:1171-1173); no getter | **SAME** | N `the-sweep-floor` |
| E11 | the scan starts at 1 (:225), and eve's epoch starts at 0 (a fresh `WebAssembly.Memory`, alloc.js:331) — the JS consumer treated epoch 0 as "no pin" (core_host.vs:8425-8428 skips `endRead` at 0) | the same scan start (:1173); the twin's epoch starts at 0 too (fresh memory zeroes header 464; the core's data segments initialize header offsets 0, 508 and 65508 only — verified here, ~3:35 PM ET, `wasm-objdump -x -j Data valuescript-core.wasm`) | **SAME** — an inherited latent hazard: §4 S-1 | by reading (the tests pin at epochs ≥ 1) |
| E12 | `decEpochReaders` has no floor (:176-178) | :1154 | **SAME** — an inherited hazard: §4 S-2 | by reading |
| E13 | wraparound: an epoch a whole ring away shares the slot; the scan meets a reader at its alias when the floor is above its epoch | the same | **SAME** | N `the-ring-has-262144-slots`, `a-reader-one-ring-behind` (262,144 increments) |

### G. The gating policy

| # | JS | twin | verdict | evidence |
|---|---|---|---|---|
| G1 | the deferred queue: a committed swap stamps its retire with `incrementEpoch`'s answer and queues the collected offsets (core_host.vs:8457-8463, :8763-8774, :8398-8410); `_tryFlushRetires` frees each entry stamped below `minSafe − 2` (:6299-6312, :6284-6294) | none. A linked program retires at commit through `retire_tree_diff_keep` (program-runtime.wat:14750-14758); no program imports the ring (program-runtime.wat:307-309; FIXES-sf3-f22.md:302-304: "the retire is immediate, on one thread") | **DELIBERATELY DIFFERENT** — one thread (the memory is defined in-module, WASI only), and same-thread hand-outs are covered by the escape mark (K1). retire.vs:133-136 ("once minSafe has passed the retire epoch when readers are pinned") describes a gate no caller applies. | by reading |
| G2 | the class-15 RETIRED status: `retireBlock` / `tryFreeRetired` (frees iff `retiredEpoch < minSafe`) / `coalesceAdjacentFree` / `sweepRetiredBlocks` (epoch.js:257-450) | none: `free_block_off` releases and coalesces at once | **DELIBERATELY DIFFERENT** | by reading |

## 4. Defects

### D-1 (DIFFERENT AND WRONG) — the epoch's range [E3]

`retire.vs:1119-1123` keeps the epoch in an i32 that `retire_epoch_inc` advances with a wrapping atomic add, and
`retire_min_safe_epoch` (:1166-1180) loops `e` from `max(floor, 1)` while `e > cur` is false — a SIGNED compare. eve's
epoch was 128-bit (epoch.js:29-109) and its scan a JS number loop (:226-230): it never wraps.

Repro (by reading — 2³¹ increments are out of a test's reach): pin a reader at a small epoch `p`, increment the epoch
2³¹ − p times more; `cur` reads −2,147,483,648 + …, the loop's first test `1 > cur` ends it, and the answer is the
negative current epoch although the reader is pinned. A consumer flushing entries stamped below it (the JS's rule)
would free under a live reader. Latent: no linked program increments the epoch (G1).

Proposed patch — serial-number arithmetic (the scan runs over the floor's DISTANCE behind the current epoch, so the
counter may pass 2³¹ and wrap at 2³², while the floor trails it by less than 2³¹ — which a consumer that advances the
floor, as eve's sweep did with `setLastSwept(minSafe)` at epoch.js:447, keeps). It drops the `max(…, 1)` clamp too,
which closes S-1:

```clojure
     ;; lowest epoch in [floor .. current] with a live reader, else current — eve getMinSafeEpoch over a WRAPPING
     ;; counter: the loop runs over the floor's distance behind the current epoch (read signed), so the epoch may pass
     ;; 2^31; the floor must trail it by less than 2^31 epochs. Epoch 0 is scanned like any other (S-1).
     (wasm/defn retire_min_safe_epoch {:export true} []
       (wasm/let [cur :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_EPOCH_OFF))
               base :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_RING_BASE_OFF))
               e :- :i32 (wasm/atomic-load :i32 (wasm/global-get RETIRE_LAST_SWEPT_OFF))
               n :- :i32 0]
         (wasm/when (wasm/= base 0) (wasm/return cur))
         (wasm/set! n (wasm/- cur e))
         (wasm/when (wasm/< n 0) (wasm/return cur))          ;; the floor is ahead: nothing to scan (eve's loop never runs)
         (wasm/block d
           (wasm/loop step
             (wasm/when (wasm/> (wasm/atomic-load :i32 (rt_ring_slot base e)) 0) (wasm/return e))
             (wasm/br-if d (wasm/= n 0))
             (wasm/set! e (wasm/+ e 1))
             (wasm/set! n (wasm/- n 1))
             (wasm/br step)))
         cur))
```

Every new-row deftest that reads `retire_min_safe_epoch` holds under the patch as written (they pin at epochs ≥ 1
and keep the floor at or below the readers). A `retire.vs` code change needs `scripts/kernel-rebuild` and the chain
(README §5); this slice does not edit `retire.vs`.

### S-1 (inherited, SAME) — a reader pinned at epoch 0 is invisible [E11]

Both scans start at 1 and both epochs start at 0. Repro (by reading; any program whose first pin precedes its first
increment): `(retire_begin_read)` → 0 · `(retire_epoch_inc)` → 1 · `(retire_min_safe_epoch)` → 1 although a reader is
pinned at 0 — against the twin's own contract ("the lowest epoch that still has a reader", retire.vs:130-131). An
entry stamped 1 (a retire stamps the epoch after its swap) passes `minSafe` while that reader may hold the old
version. The JS consumer dodged it by convention (epoch 0 = "no pin": core_host.vs:8425-8428 never unpins it — which,
by reading, would leave a pin taken at epoch 0 counted for good and, a ring later, read as a reader at epoch 262,144:
a stuck floor, a leak).
Fix: the D-1 patch (scan from the floor itself), or start the epoch at 1 when the ring is claimed.

### S-2 (inherited, SAME) — an unpaired unpin [E12]

`retire_end_read` (:1150-1155), like `decEpochReaders`, decrements without a floor: a second unpin drives the count to
−1, and the next reader pinned at that slot reads 0 — invisible. A hazard of the API, not of either implementation;
noted for the consumer the ring does not have yet.

## 5. Observations (no verdict changes)

- **O-1 — the KI registry is not a root of the scan [K6].** verified here, ~3:40 PM ET: with `m` a map of fresh content
  used as a KEY of `m2` (`(assoc (zipmap [:y] [1]) m 1)`), `(js/kr.retire_diff_stats m m2)` read `[2 0 2 0 0 2]` —
  `m`'s root and node released — and after ordinary allocations `(second (keys m2))` read a reused block (a list of
  numbers). The registry (kmap.vs:57-58: "Interned key blocks stay reachable from that root") names `m`'s root; the
  scan follows 256-B slots only. Unreachable through the atom protocol (a keyable version is a hand-out, I3); a test
  that drives a raw retire row must never key by a tree it then retires.
- **O-2 — leaks the twin chooses (all leak over UAF):** a list-to-list retire (L3); a shrunk trie's left part (V4); a
  blob popped off a vector (V6); a lost CAS (X1); any retire past the scan budget or the table (K4, K5).
- **O-3 — retire.vs comments.** :514-516 credits both node guards to "eve's former kernel-collections arm" — that arm
  (retire.js:729-740) carried SPLIT only; SHAPE CHANGE is the eve arms' (retire.js:326-334, :899-907). :133-136 describes
  a minSafe wait no caller applies (G1).
- **O-4 — JS-side defects with no twin counterpart:** `sweepRetiredBlocks` passed the root region where the slab was
  expected (epoch.js:431, :442 — `getMinSafeEpoch(rootRgn)` reads `rootRgn.rootAddr`, undefined, and
  `getCurrentEpoch(undefined)` throws); the free mode's list stop rule (L2) on a committed conj; the knc arm's
  missing SHAPE CHANGE guard (M6).
- **O-5 — cost shared by both scans:** with the floor never advanced, every `getMinSafeEpoch` /
  `retire_min_safe_epoch` call scans from epoch 1 to the current one — O(current) per call.

## 6. The tests

| file | deftests | rows | at BASE |
|---|---|---|---|
| `vs/test/vs/retire_parity_base_test.vs` | 20 — A1, O1, M1, M2, M3, M5, O2/O3, O4, V1, V2, V3/V4, V5, V6, L1, L2/L3, K3, K2, K4, K5, F1 | `retire_diff_stats` only | **PASS, 118 passed, 0 failed** (verified here, 3:49 PM and again 4:01 PM ET, `VS_TEST_TIMEOUT=60 vs/bin/vs test -v 'retire_parity'`, 5.6 s) |
| `vs/test/vs/retire_parity_test.vs` | 9 — E9/E7/E6 (the ring before the first pin), E3/E4/E5/E6/E7, E8, E10, E1/E13, E13 (a reader a ring behind), C1, C2, M3 (the path against the tree, all 300 keys) | the new rows (`retire_collect`, the seven epoch rows) + `retire_diff_stats` | **WALLED** at BASE as expected: `WALLED(run: form 18 js/kr.retire_epoch_current)` — the whole file compiles; its first run is the coordinator's validation |

The new-row tests assume what the existing rows do: each row answers its kernel export's i32 as a boxed integer
(`$cbox_i32`, as `rt-kstat-at` and `rt-memory-pages` do), `retire_collect` passes `old` and `new` through unchanged
(a program's `nil` is a NIL block, which the twin treats as a new value holding nothing), and nothing in a linked
program pins or increments the epoch before the file's first deftest. The epoch deftests run first (deftests run in
file order), assert only relative facts (never the absolute epoch), and unpin everything they pin.
