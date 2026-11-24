# Collections — L08 red-first tests

Implements the L08 plan §2 (constraints C1–C7; C8 is a gate line, below) for
the three audit gaps GAP-COLL-1 (sorted-by comparator as the collection's equality, at O(log n) and without leaks),
GAP-COLL-2 (sorted enumeration) and GAP-COLL-3 (the mixed-number scan). One file per constraint; every file is
self-contained (each `vs test` file is one program).

## Why test-xfail/

These tests assert the VSv1/Clojure contract (each file header names the VSv1 source line or the Clojure class and
method it mirrors). On the committed builder they FAIL for the reason the header documents until the producer change
lands in a builder that carries it (the sorted family lives in the kernel-module port `program_runtime.vs` and in
`core.vs`; both reach a builder only through a landing — the by-form build over the merged tree). They live here, a sibling of
`vs/test/`, because `vs test` discovers `*.vs` recursively and a red file under `vs/test/` turns the default suite
(and `vs/.vs-test-receipt.json`) red (master plan §2 rule 5). They move to `vs/test/vs/` when green, under the
same file names.

Run them with the test-dir override (from `vs/`):

```
VS_TEST_DIR=test-xfail/collections bin/vs test
```

On a builder carrying the edits (a session build of the edited sources, or a landing's by-form build — the leg
that sees port and corpus edits, master plan §5):

```
VALUESCRIPT_PATH=<that builder> VS_TEST_DIR=test-xfail/collections bin/vs test
```

## Status key

| file                                                                                         | constraint          | what it pins                                                                                                                                                                                                                                                                               |
| -------------------------------------------------------------------------------------------- | ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| ~~`gap_coll_c1_comparator_rows_test.vs`~~ (in `vs/test/vs/`: green on the committed builder) | C1                  | get / contains? / assoc / dissoc / set conj / set invoke / disj by the comparator; the stored key kept                                                                                                                                                                                     |
| `gap_coll_c1b_reduce_comparator_test.vs`                                                     | C1                  | reduce over a comparator-sorted accumulator (the fixture path of every comparator test)                                                                                                                                                                                                    |
| `gap_coll_c1c_empty_keeps_comparator_test.vs`                                                | C1                  | `(empty m)` of a sorted-by collection that carries metadata keeps its comparator (`rt-meta-carry` wrote the metadata over the comparator box)                                                                                                                                              |
| `gap_coll_c2_find_stored_key_test.vs`                                                        | C2                  | `find` answers the entry under the STORED key                                                                                                                                                                                                                                              |
| `gap_coll_c3_comparator_miss_cost_test.vs`                                                   | C3                  | a comparator-equal miss: O(log n) comparator calls, allocation-free, per-miss time flat in n                                                                                                                                                                                               |
| `gap_coll_c3b_skey_string_decode_test.vs`                                                    | C3 (the `skey` arm) | an inline `get` / `contains?` of a plain-string key on a custom-comparator sorted root frees the `k7_fromkey` decode: the number arm's fresh box was freed, the string arm's fresh `leaf_of_buf` decode leaked one block per call (post-work audit find; fixed in `skey` by `skey_freshp`) |
| `gap_coll_c4_sorted_enumeration_test.vs`                                                     | C4                  | seq / keys / vals / rseq: 0 comparator calls; subseq / rsubseq O(log n); the walk tracks the hash walk                                                                                                                                                                                     |
| `gap_coll_c5_mixed_number_test.vs`                                                           | C5                  | the mixed-number root's absent read and insert: O(log n), no retained blocks                                                                                                                                                                                                               |
| `gap_coll_c6_sorted_transients_test.vs`                                                      | C6                  | a sorted transient round-trips comparator, order and key class; the `Cannot compare` refusal                                                                                                                                                                                               |
| `gap_coll_c7_row_mints_freed_test.vs`                                                        | C7                  | the four key-minting rows free the mint (class 4 grows by 0 per 1,000 calls)                                                                                                                                                                                                               |
| `gap_coll_k2_retire_sorted_index_test.vs`                                                    | K2 (follow-up unit) | the kernel retire walker reads a sorted root's `scmp` box and `sidx` index: the plan's §6 probe reads inconclusive 0 and counts the index nodes the write retired                                                                                                                          |

## C1's main file is not here

`gap_coll_c1_comparator_rows_test.vs` (seven `deftest`s: the first-round file's six names, the assoc test with the
stored-key assertion, and `disj`) PASSES on the integrated builder — the scan HEAD's `scanon` makes already answers
the comparator-equal row correctly, at the O(n) price C3 refuses — so it is not red by design and lives in
`vs/test/vs/`, replacing `gap_coll_sorted_comparator_test.vs` (its six names live on there). It is the regression
guard for the index that replaces the scan. `gap_coll_c1b_reduce_comparator_test.vs` stays here: it is red (a
walled file on the integrated builder).

## What the committed builder shows (2026-10-13, integrated chain-10 builder)

| file | verdict                                    | why                                                                                                                                                                               |
| ---- | ------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| c1c  | FAIL (see run below)                       | the comparator is lost by `empty` of a with-meta'd sorted-by collection                                                                                                           |
| c1b  | WALLED(run: form 8 throw `Cannot compare`) | `prog-h-reduced?` asks every reduce accumulator `(get acc :vs-type)`; the comparator receives a keyword                                                                           |
| c2   | FAIL (2 passed, 4 failed)                  | `find` builds its entry from the probe: `(find m1 "b")` is `["b" 1]`, `(find (sorted-map 1 :a) 1.0)` is `[1.0 :a]`                                                                |
| c3   | WALLED(run trap)                           | the O(n) hm_keys scan leaks n decodes per op; 1,000 transient inserts under a comparator trap the slab                                                                            |
| c4   | WALLED(run trap)                           | the same fixture build (a sorted-map-by over 1,000 keys)                                                                                                                          |
| c5   | FAIL (4 passed, 5 failed)                  | the absent read and the insert are O(n) and leak (4.7x time, ~4n blocks per op)                                                                                                   |
| c6   | FAIL (8 passed, 3 failed)                  | the round trip's comparator-equal lookups fail with the comparator; the refusal half is the C6 file's static-at-HEAD red                                                          |
| c7   | FAIL (2 passed, 12 failed)                 | class 4 counts key MINTS, not unfreed mints: kmap.vs `tks` never frees its staging block (see the file header) — green needs the four rows' frees (this work) AND that kernel fix |

## The two kernel fixes (follow-up unit)

- **K1** — `kmap.vs` `km_mk_leaf` frees the `km_alloc_sized` staging block `string_create` copied (every `tk*` ends in it). It makes
  C7's class-4 signal reachable: the work measured +1001 class-4 blocks per 1,000 `(assoc big :k3 3)`.
- **K2** — `retire.vs` reads the `scmp` box and the `sidx` nodes in three places: the reachability scan (`rt_scan_scmp`,
  `rt_scan_sidx`), the positional diff (`rt_meta_diff`, `rt_sidx_diff`) and the hold ledger (`rt_lg_value`, `rt_lg_sidx`).
- `kernel_direct_k1k2.py <kernel.wasm> [k1] [k2] [k2ledger]` is the one leg that sees them before the chain: it instantiates the real
  `kernel.wasm` (python `wasmtime`, L04's `kernel_direct.py` harness) and builds the shapes by hand exactly as
  `program_runtime.vs` `scmp_mk` / `sx_node` write them. Run it against the base `kernel.wasm` (K1 and K2 lines FAIL) and the rebuilt one.

## The index in isolation, and the regression net

- `sidx_harness/run` (about 2.5 minutes, nothing but the repo's tools) cuts the `sx_*` defns — the ordered index, a
  persistent weight-balanced tree — out of `program_runtime.vs` verbatim, transpiles them through the DSL path the
  kernel modules use, and drives them from Python over a stub allocator (memory poisoned with 0xAB: a builder that
  leaves a field unwritten reads garbage) and a stub comparator. It checks, after every sampled step: tag, size, order,
  weight balance; every earlier version still walks to what it held (persistence); deletes down to the empty tree and
  the absent-key delete answering the same block; rank; find; and the comparator calls per find against
  `2 + 2*ceil(log2 n)` (worst measured 15 at n = 1,000 and 18 at n = 10,000, bounds 22 and 30). This is the one
  part of the work that runs without a rebuilt builder; `scanon`, `sorted_write`, the transient rows and the four
  key-minting rows are observed only on a builder that carries the port (the next chain).
- `vs/test/vs/gap_coll_sorted_semantics_test.vs` (green on the committed builder) is the Clojure-contract net over
  every row the index touches — ordering, replace / dissoc, `subseq` / `rsubseq` ranks, comparator maps and sets,
  metadata and `empty`, transients, library composition, mixed number / nil / string / keyword keys, a 600-key churn.
  A failure after the chain names a row the index broke.

## C8 — a gate line, not a `deftest`

`vs/docs/semantics.md` row for the sorted collections' transients states what the builder ships:

```
grep -c -F 're-sealed as a sorted collection' vs/docs/semantics.md    # 1
grep -c -F 'the collection itself (Clojure' vs/docs/semantics.md      # 0
```

## Open (named, not solved here)

- **Sorted transients: the collection itself, or a transient of its own** — no ruling exists. C6 holds under
  both and asserts neither; the shipped code (core.vs `prog--transient--1`) and the C8 sentence follow whichever
  ruling arrives, in one change.

## Graduation (2026-10-16, graduation sweep, landed builder 9706ad34)

`VS_TEST_DIR=test-xfail/collections bin/vs test` → files=10 pass=7
fail=3 walled=0. Graduated to `vs/test/vs/` (same names): c1b, c1c,
c2, c3b, c4, c6, k2. Three files STAY, each failing exactly one
assertion, each reproduced identically on solo re-runs and named by
probe (full record in the sweep report):

- `gap_coll_c3_comparator_miss_cost_test.vs` (1403/1): the
  allocation row — sorted absent-key gets at n=10000 retain exactly
  1 block per miss beyond the hash control (d-s2 − d-h2 = 1000 over
  1000 misses). All ~1400 call-count rows are within bound; the
  time rows pass.
- `gap_coll_c5_mixed_number_test.vs` (8/1): the absent-read block
  delta on a mixed-number root — d-m2 − d-h2 = 24 over 25 reads
  (the same per-miss retention, mixed-number arm). Time/count/order
  rows pass.
- `gap_coll_c7_row_mints_freed_test.vs` (13/1): `update` on a hash
  map retains 1 class-4 block in the 1,000-call window where every
  sibling row (conj/assoc/dissoc/disj/find) reads 0.
