# Reclamation semantics — the escape mark's soundness, the oracle, the JS parity

> **Read [`../memory-model.md`](../memory-model.md) first (2026-10-17).** The reclamation model is eve's: VSv1's exact
> `collectRetireOffsets` walk at the write, epoch-pinned readers, an epoch-gated free, a lost CAS freeing its own tree,
> a free that forgets the blob. The escape mark and the settle studied below are the VSv2 kernel's divergence from it —
> the state to reconcile, not a design to extend (2026-10-17). The frame behind that direction — and the
> Oct 18 2026 boundary rule that completes it — is
> [`../contention-domains.md`](../contention-domains.md).

Lane, base `6bb84879a` (origin/main, 2026-10-06). The atom reclamation path only: the
positional diff, the escape mark and the epoch ring (`src/vs/kernel/wasm/retire.vs`, read its header first), and the
swap protocol that feeds them (`src/vs/core.vs` family STATE, `src/vs/kernel/wasm/program_runtime.vs` /
`program-runtime.wat` `$aretire` and the mark writers). Not the allocator, not the slab, not non-atom temporaries,
not disk/network atoms, not the by-design leaks (an inconclusive scan releases nothing; a lost CAS's tree stays).

Slice documents: [oracle.md](oracle.md) (slice 2), [size-classes.md](size-classes.md) (slice 3),
[js-parity.md](js-parity.md) (slice 4).

## 1. What "one mark suffices" needs

`$aretire(a, old, new)` releases the node blocks of `old`'s own structure that the positional diff finds absent from
`new`, unless the scan of the escape mark `m` (slot @284 of the atom block) or of `new` reaches them. That is sound
for every value user code may hold iff every node such a value reaches, and the retire nominates, is reached by `m`
or by `new`. The header's argument ("versions evolve by path copy") rests on three conditions:

- **I1 — the line.** Every version written into the atom is the atom's own path copy of its current version, or is
  marked once it is the atom's value, before the next retire.
- **I2 — the mark is a version.** The mark only ever names a value the atom held when it was set (its current
  version). Moving it to a later version is sound — a node of an earlier hand-out that is still in the line is in
  every version between, the later one too. Moving it to anything else is not.
- **I3 — every hand-out is marked.** Every version handed to user code is marked (I2: it is the current version
  then), or is derived from the current version and fresh nodes and the current version is marked.

## 2. Measured at BASE (verified here, 2026-10-06 ~3:10 PM ET, the committed builder)

| probe | sequence                                                                                                      | read after churn                              |
| ----- | ------------------------------------------------------------------------------------------------------------- | --------------------------------------------- |
| P1    | FIXES-sf3-f22.md §10.6 verbatim: `s @a`, two conj, `m2 @a`, `(swap! a (fn [_] s))`, `(swap! a conj 1)`, churn | `s` whole (40) — **closed at BASE**           |
| P2    | validator installed; `s @a`; `(swap! a assoc 0 :x)`; churn                                                    | reading `s` throws (`#object[]`) — **UAF**    |
| P3    | `set-validator!` with a validator that keeps the version it is handed; churn                                  | the kept version reads as an object — **UAF** |
| P4    | `s @a`, churn, `m2 @a`, churn, `(reset! a s)`, churn                                                          | `s` whole — closed at BASE                    |
| P5    | validator rejects a `conj`; `s @a` held; `(swap! a pop)`; churn                                               | `s` reads count 0 — **UAF**                   |

§10.6 was measured on 10-04 at 2:26 and 3:29 PM ET, before the Phase 2 swap-protocol marking landed (`613a3c5`,
4:46 PM ET that day):
`prog-h-state-swap-any` now marks an unknown swap fn's result once it is the atom's value, which is the re-entry rule
I1 asks for (and `reset!` / `compare-and-set!` mark the value they install). What stays open is the same defect
class — one mark naming one hand-out — through the VALIDATOR:

- **I2 broken (P2, P5).** `prog-h-state-validate` marks the CANDIDATE before it is written (and the pair's
  `-atom-validate!` does too). A candidate is not a version: its own path copy is fresh, and it does not reach the
  current version's root and path. On an accepted write the retire of `old` keeps only what the candidate reaches —
  an earlier hand-out of `old` loses its root and path (P2). On a rejected write the mark stays on a value the atom
  never holds — the current version's root and path lose cover at the next retire (P5).
- **I3 broken (P3).** `set-validator!` hands the new validator the current version (`rt-atom-peek`, which marks
  nothing).
- **I3 broken (P6, found by reading the protocol; verified at BASE 4:59 PM ET — the kept `old` prints `#object[]`).** The watches are handed `old` and `new`;
  only `new` is marked, and `old` is covered by `$aretire` skipping the retire of a watched atom — checked when the
  retire runs. A watch that removes itself (a one-shot watch) leaves the atom unwatched by then, and the retire
  releases the `old` it kept.
- **Re-entry meets the validator.** A version that re-enters (marked, I1) is displaced as the mark by a rejected
  candidate; the next write releases the re-entered version's root while the program holds it.

## 3. The fix

**The kernel holds I2 itself (program-runtime, no kernel.wasm change).** The escape-mark slot @284 keeps the mark in
bits 0–30 (block offsets are below 2^31, alloc.vs B4 — the same fact retire.vs's own RT_MARK bit uses) and one
**PENDING** bit, bit 31: _a value derived from the atom was handed out before it was the atom's value_.

- `rt-atom-mark!` (f1173) compares the value with the atom's current value (`$katom_now`): equal — the fast path,
  the mark is set to it; different (a candidate) — the mark is set to the CURRENT version and PENDING is set. The
  current version is what the candidate was built from (a known swap fn's path copy, or anything a hand-out already
  covers), so every node the candidate shares with the line is covered from then on, forward, by I2.
- Every other mark writer (`deref`, the pair's `reset!`, a watched `compare-and-set!`) keeps PENDING as it found it;
  `atom` starts with it clear.
- `$aretire`, after a committed write, retires against the mark (bit 31 masked), and when PENDING was set marks the
  atom's value now and clears it: the written version may be the candidate the validator was handed.
- The single-mark fast path is unchanged: `deref` and the statement swaps of a known fn (the protocol's reclaiming
  path) never take the comparison; a write with no validator never sees PENDING.

**The protocol (core.vs, family STATE).** `set-validator!` hands the validator a marked version
(`prog-h-state-take`), and a validator the protocol knows — a core predicate by its value's own name
(`prog-h-state-pure?`: `map?`, `vector?`, `number?`, …), which keeps nothing it is handed — is called without a
mark, so an atom guarded by one reclaims as an unguarded one does. `prog-h-state-notify` answers whether it handed
`old` and `new` to a watch, and a write that did retires nothing (`prog-h-state-commit` / `prog-h-state-aset`),
whatever the watches did to themselves.

**Why it is sound.** After the fix every mark write leaves the mark on a value the atom held when it was written (I2),
every hand-out is marked or covered (I3: a candidate is covered by the mark on the version it derives from and, once
written, by the PENDING promotion), and every non-path-copy entry is marked at entry (I1: Phase 2's rows). Then for
any value user code holds and any node N it reaches that a retire nominates: N is in `old` (the line), the hand-out
predates the retire, and by I1 the line between the hand-out and `old` evolved by path copy or through marked
entries; by I2/I3 the mark is a line version at or after the hand-out — so N is in the mark, and the scan keeps it.

**What it costs.** A validator the protocol does not know is handed every candidate, so every version of a guarded
atom escapes and is kept (as for a swap fn the protocol does not know: `prog-h-state-swap-any` never retires).
A known predicate validator costs nothing.

## 4. Test instrumentation rows (program-runtime + core.vs)

Reachable from `.vs` tests as `js/kr.*`, beside the existing `memory_pages`, `retire_diff_stats`, `alloc_c15_audit`:

| row                                                                                    | answers                                                                                                                                                                                                                                                                                                |
| -------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `(js/kr.retire_collect old new)`                                                       | the number of blocks a retire of `old` against `new` would release (`retire_tree_collect`, mode 1: nothing is freed)                                                                                                                                                                                   |
| `(js/kr.alloc_class_audit)`                                                            | a 32-element vector: live blocks of size classes 0–14 by bitmap count (index 15 = 0, see `alloc_c15_audit`), then the regions each class 0–15 owns; the census counts one block of its own, in class 6 (the answer it writes), and the vector the row builds from it is a program value like any other |
| `(js/kr.retire_epoch_current)` · `(js/kr.retire_epoch_inc)`                            | the epoch · the epoch after an increment                                                                                                                                                                                                                                                               |
| `(js/kr.retire_begin_read)` · `(js/kr.retire_end_read e)` · `(js/kr.retire_readers e)` | pin (answers the pinned epoch) · unpin · readers pinned at `e`                                                                                                                                                                                                                                         |
| `(js/kr.retire_min_safe_epoch)` · `(js/kr.retire_set_last_swept e)`                    | the lowest pinned epoch, or the current one · the sweep floor                                                                                                                                                                                                                                          |

## 5a. What the slices found

- **Slice 2 — the oracle** ([oracle.md](oracle.md)): eight `retire_oracle_*_test.vs` files — scripts as data rows
  played by a `.vs` interpreter against a model (fixed scripts mined from the five retire/escape tests, P1–P6, seeded
  LCG scripts with and without watches, the high-water rows, 422 positional-diff checks, the new-row receipts). At
  BASE every script without a validator or a one-shot watch reads back whole; the pins file reproduces P2, P3, P5, P6,
  the validator re-entry, and one more instance the oracle found: the atom's INITIAL value released under a validator
  (`[[:churn 10] [:vset :core :map?] [:churn 3000]]` — the candidate as the mark covers none of it).
- **Slice 4 — JS parity** ([js-parity.md](js-parity.md)): 60 clauses against `retire.js` at `2cb9afe75^` and
  `epoch.js` at `2daa7e264^` — 32 SAME, 27 DELIBERATELY DIFFERENT (each with its reason: value ownership, the escape
  mark for the epoch pin, the new-value scan, the vector arms, …), 1 DIFFERENT AND WRONG: D-1, the i32 epoch compared
  signed in `retire_min_safe_epoch` — fixed here (`0c9e27e1`), with the inherited S-1 (a reader pinned at epoch 0 was
  invisible).
- **Slice 3 — size classes** ([size-classes.md](size-classes.md)): no retire defect. The retire releases classes 7–14
  (map / set / list roots, HAMT nodes of 1–32 children, vector roots, tails and trie nodes) and class 15 (owned big
  strings); classes 3–6 hold values and per-call staging, which the retire never releases by design (VALUE
  OWNERSHIP); classes 0–2 hold nothing a program allocates. The scan-budget line per shape (the first size whose
  write releases nothing — rule 12) runs from 7,935 elements (a vector of numbers) down to ~1,886 entries (a map of
  `[n n]` values); a list releases nothing at any size (the scan cannot read list nodes).
- **`epoch_large_scale_test`** stays WALLED for a reason outside the retire: its four tests need ~2.1 GiB in one
  process against the 2 GiB slab (each passes alone). Tests 1, 3 and 4 swap through fns the protocol does not know (a
  version handed to user code is kept, by design), test 2 passes its scan line at ~1,900 entries, and ~55% of a large
  swap's bytes are non-atom temporaries (the keyword intern table, entry literals). Un-walling it needs an analyzer
  that proves a user fn keeps nothing of its argument, or a scan that need not walk the whole new value — design
  changes — or a collector for non-atom temporaries (out of scope); splitting the test would weaken the gate.

## 5b. Found outside the work (named, not fixed here)

1. **Write-path staging leaks** (slice 3, measured at BASE): every map write leaves its minted key leaf and the
   leaf's staging block (`kmap.vs` `tkn` / `tks` never free their staging; `program-runtime.wat` `$passoc` and
   `rt-coll-map-dissoc` never free the key leaf) — not a one-line free: `$k7tokey` answers interned blocks on its
   keyword and collection-key arms; every vector `assoc` leaves its 288-B staging block (`$pvassoc`, the shape of
   FIXES-sf3-f22.md §4's `vec_conj_off` fix); every `pop` leaves a 32-B block (untraced). Non-atom temporaries of the
   write path — the prompt's scope keeps them out of this work.
2. **`hamt.vs` `node_collect` has no collision-node case** (slice 3, measured): `keys`, `vals`, `seq`, `=` and
   printing fault on a map holding a collision node, and such nodes are constructible (XXH3-128's long path: two
   799-byte strings differing at bytes 11 and 651 hash alike). A collections defect, not the retire's (the retire's
   collision arms are sound under churn).
3. **Lists**: a list-valued atom keeps every version (the scan cannot read list nodes: inconclusive, rule 12).
4. **KI-registry keys**: a collection used as a map key is recovered through the KI registry, which the scan does not
   consult — reachable only through a raw `retire_diff_stats`, never through the atom protocol (js-parity.md §5).
5. **An unpaired `retire_end_read`** drives a reader count negative (js-parity.md S-2) — an API hazard with no consumer.
6. **Non-atom allocation costs** (slice 2, measured at BASE — [oracle.md](oracle.md)): `pr-str` of a 10 KB string
   allocates ~77 MB (quadratic in the length), as does `(apply str (repeat 10400 "b"))` (how swap_escape_test and
   retire_class15_proof_test build their big strings); a map's seq ~19 KB an entry, `=` on two 24-entry maps ~312 KB,
   each `get` 150–260 B. Non-atom temporaries — out of this work.

## 5. Verification (backloaded; verified here, 2026-10-06, this box)

Every step was judged by its own lines; every artifact the runs used (the rebuilt `kernel.wasm`, the chains' lands)
was restored with `git checkout` afterwards and none is committed.

| step                                     | when (ET)    | result                                                                                                                                                                                                                                                                                                      |
| ---------------------------------------- | ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| gate battery, committed tree             | 4:39–4:40 PM | 10/10 PASS, `RESULT: GREEN`; freshness `STALE` (corpus drift: `core.vs` — printed, not gated)                                                                                                                                                                                                               |
| whole suite, BASE builder                | 4:41–4:58 PM | `files=223 pass=217 fail=0 walled=6`: the old files' only wall is `epoch_large_scale_test`; the work's five BASE walls are the three files needing §4's rows and the two UAF pins                                                                                                                           |
| `retire_reentry_test.vs`, BASE builder   | 4:59 PM      | the six re-entry deftests pass; `a-one-shot-watch-keeps-old` FAILS (`old` prints `#object[]`); P2's deftest trips the run reading a freed block (`count not supported on this type: object`)                                                                                                                |
| `scripts/kernel-rebuild`                 | 5:00–5:02 PM | after the tool fix (`837589c0`: it was broken on main since `822cb5f5`): 1,020 bodies, 26 windows; 156,929 B vs the committed 156,916 B — `wasm2wat` diff confined to function 868, `retire_min_safe_epoch`                                                                                                 |
| chain #1 (HEAD `837589c0`)               | 5:03–5:14 PM | `FIXED POINT: gen3 == gen2 (3,131,355 B)`, core walk `E 1512 50180 0 0`, both `SYMTAB-VERIFY … OK`                                                                                                                                                                                                          |
| work files + suite on land #1            | 5:14–5:36 PM | `files=223 pass=221 fail=1 walled=1` — two defects of this work's own, fixed in `e3bc55d6`: the class census counted its own 16-B block in class 2, and a deftest miscounted `set-validator!`'s check                                                                                                       |
| `dsl-port-gate program-runtime`          | 5:36–5:37 PM | `IDENTICAL 138531 B`                                                                                                                                                                                                                                                                                        |
| chain #2 (HEAD `e3bc55d6`)               | 5:37–5:48 PM | `FIXED POINT: gen3 == gen2 (3,131,337 B, sha d50f6aa416755ada)`, core 958,683 B (`b47441b52c691887`), walk `E 1512 50180 0 0`, both `SYMTAB-VERIFY … OK`                                                                                                                                                    |
| **whole suite, land #2**                 | 5:48–6:05 PM | **`files=223 pass=222 fail=0 walled=1`** — the wall is `epoch_large_scale_test` (as at BASE); `retire_reentry_test` 40/0, `retire_oracle_pins_test` 31/0 (trapped at BASE), `retire_oracle_rows_test` 92/0, `retire_parity_test` 67/0, `retire_size_class_test` 135/0, every retire / escape test as before |
| gate battery, land #2 in place           | 6:05–6:07 PM | 10/10 PASS, `RESULT: GREEN`                                                                                                                                                                                                                                                                                 |
| `epoch_large_scale_test`, land #2, alone | 6:08 PM      | tests 1–3 PASS; test 4 `out of memory: no memory left in the slab, building a map` — as at BASE (§5a)                                                                                                                                                                                                       |

**Landing this branch** needs the same two builds: `scripts/kernel-rebuild` + `wat2wasm` (the `retire_min_safe_epoch`
change) into `kernel.wasm`, then the chain with `CHAIN_SOURCE_COMMIT` at the landing commit, copying the eight files.
Until then the committed builder predates `core.vs`'s and program-runtime's changes: on this branch as committed the
suite reads BASE's `files=223 pass=217 fail=0 walled=6`.
