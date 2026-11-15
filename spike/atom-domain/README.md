# Atom-domain spike (2026-10-20)

A spike of the operator's design: the kernel's atoms get a domain, and the unit-end journal reclaim (retire.vs S7) is
replaced by scope atoms. **Nothing here lands.** The spike drives the real kernel and program runtime (fix batch 3: kernel
`a1f6d508`, the cut's program-runtime) from a Python rig (`spike.py`). The kernel's journal machinery is neither used
nor changed: the rig never opens a unit.

**The operator's directive (2026-10-20, 1:55 PM ET):**
- kernel atoms gain a domain: the domain state, slot atoms, and one domain epoch with its retire queue, with eve's
  `atom.cljc` MmapAtomDomain as the reference shape;
- a form scope becomes an atom inside the runtime domain;
- promotion is adoption of the reference, with no copy;
- the whole runtime is ONE domain, and all vanilla atoms belong to it;
- those atoms share references, so no `$` is needed between them, nor on their derefs.

**What the spike had to prove:**
- zero-copy promotion, measured;
- a scope toss reclaims its leftovers through the write-time diff, under the domain epoch;
- `swap!` rejects a foreign-domain value loudly;
- the work's five use-after-free classes do not reproduce.

Run: `python3 vs/spike/atom-domain/spike.py [--kernel K] [--pr P] [--counting] [test …]`. With `--counting`, every
domain frees by reference counts (the operator's sharing design, 2:20 PM ET) instead of the write-time diff and the
owner filter; T5 and T9 run their own arms in both modes. Results of the runs behind this page are in
`results-2026-10-20.txt`: **9/9 PASS in both modes** (earlier: 8/8, and 7/7 before T8 was added).

## The mechanism, as prototyped

| piece | how the spike does it | where it lives in the spike |
|---|---|---|
| **domain state** | a 288-B slab block: magic `adom`, domain id, **the domain epoch**, the slot count, eight **reader pins** | slab memory |
| **slot atoms** | kernel atom blocks (`rt-atom-new`), registered in the domain | the atom blocks are in slab memory; the slot list is Python |
| **retire queue** | `[(epoch, offsets)]` entries (eve's `retire-q`). An entry is freed once no pin is at or below its epoch (eve `try-flush-retires!`) | Python list |
| **owners** | every slot atom and every scope allocates under its own **owner id**, which is the kernel's allocator id (`alloc_set_current_thread_id`). A block's owner is its page's owner (`rt_kstat_page_owner`). There is no per-block word and no journal. A domain owns the ids `did*256 … did*256+255` | kernel allocator |
| **the write-time diff** | VSv1's positional walk over HAMT nodes (each old child paired with the new node's child at the same bitmap bit), plus eve's value arm. In the value arm, a replaced value block is retired, a path-copied nested map is diffed at its key, and an orphaned value is retired minus everything the new value still reaches (eve `map->map-retire`). **Only blocks whose owner resolves to the writing atom are queued.** Every committed write advances the domain epoch | Python, reading kernel memory |
| **free** | each block is freed AS ITS PAGE'S OWNER. A free made under another allocator id goes to the owner's remote queue and stays allocated (found by the spike) | kernel `free_block_off` |
| **scope** | a slot atom of the runtime domain whose state is the scope's temporaries. It pins the domain epoch from open to toss | — |
| **promotion = adoption** | the parent stores the scope's reference (no copy). At the toss the scope's owner is forwarded to the adopter, which is O(1) | owner forward table (Python) |
| **toss** | a write of the scope to just its adopted entries (the write-time diff reclaims the leftovers), then the scope's own root and nodes retire shallowly, and the pin is released | — |
| **foreign refusal** | `swap!` throws when the new value's root belongs to another domain (eve's "allocated in a different slab domain") | — |
| **reference counts** (`--counting`; T5's arm c) | a block's count is its number of holders (other blocks, an atom's slot); a block with one holder has no entry. A commit **publishes** its new root: every block it created counts its references (a block counted before gains one). A dropped reference **releases**: the count drops, a block at zero is queued with the domain epoch and its own references are released in turn, and a block still held stops the walk. A scope's toss releases the scope atom and the atoms it made. Owners now decide only what is never freed (tables, caches: `new_owner(permanent=True)`) and which domain a value is in | the count table, the `published` set and the walk are Python, reading kernel memory |

## Results

| test | measured | verdict |
|---|---|---|
| **T1 zero-copy promotion** | The adopter's tree holds the scope's own blocks (same offsets). The adoption allocated **2 blocks** (the adopter's path copy) for results reaching 1,304 / 12,316 / 39,082 blocks (N = 1,000 / 10,000 / 30,000 entries). A copy-promotion would allocate at least that many | PASS |
| **T2 toss reclaims leftovers** | A scope held a 2,000-entry result and five 300-entry temporaries, each rewritten three times. After promotion and toss, **0 of 1,890** leftover blocks are still allocated (2,011 freed in all, path copies included). The result reads whole after a churn of the freed slots; double frees refused: 0 | PASS |
| **T3 foreign value refused** | `swap!: value allocated in atom domain 4 (foreign); the atom is in domain 3 (runtime)`. The atom is unchanged and whole | PASS |
| **T4 the use-after-free classes** | **ML-1a**: a cached box used as a scope temporary is intact after the toss and a churn. **ML-1b**: an intern-table insert made under the TABLE's owner is intact; **control**: the same insert under the scope's owner IS retired by the toss. **ML-9**: a form's local (in no atom) is whole after a task scope's toss and a churn. **ML-10**: an atom's map written 50 times in each of 120 scopes is whole every scope. **ML-11**: five slab structs and their ref fields are reclaimed at the toss, and the registered shape is intact. Double frees refused: 0 | PASS |
| **T5 cross-atom share** (the operator's sharing rule) | Atom `b` stores atom `a`'s map by reference; `a` drops it. **Arm a, the write-time diff alone:** b's map is NOT whole, because a's write retired blocks b holds (a use-after-free). **Arm b, a share mark** (a reference another owner holds, stored by a plain swap, is marked shared; the owner's write skips it): b's map is whole, but after BOTH atoms drop it all 133 blocks stay allocated (a leak). **Arm c, reference counts:** M's count is 2 once b stores it. Both atoms then write INSIDE it (b replaces key 5 and adds key 100; a replaces key 7), and a's view is intact. a drops its copy, and after a churn b's map is whole with b's own write. b drops it, and **every one of the 143 blocks** of the three versions has been freed. 71 increments, 71 decrements, 0 double frees | PASS on arm c |
| **T6 cross-thread reader** | A second instance (a real second thread over the same memory) pins the domain epoch and holds a scope temporary. The toss queues it; it reads whole while pinned and is freed after the unpin | PASS |
| **T8 atoms a scope creates** (ML-12, the d_atom_fresh shape) | A scope creates 20 atoms under ITS owner and writes each five times; one is promoted. **0 of 760** blocks of the 19 dropped atoms are still allocated after the toss (an atom block reaches its current value); the adopted atom's value is whole | PASS |
| **T7 deref held across the source's write** (the operator's deref rule) | A scope reads an atom's value with no `$`; the atom replaces it. The scope's pin keeps it whole until the toss, which frees it. This is ML-2's shape, without an escape mark | PASS |
| **T9 counts on an unshared atom** | 200 writes into a 10,000-entry map, once with the write-time diff and once with counts. The two free **the same blocks, write by write** (1,053 in all). The counts cost **70.4 increments and 70.4 decrements a write**, each made and undone within the write, and the count table is empty afterwards | PASS |

**How "still allocated" is read.** The kernel reuses a freed slot at once: the domain's next allocation, or a churn,
can take it. So a block counts as reclaimed when the domain freed it, by a log of the domain's frees, not by whether
its slot is free when the test looks. That changed one earlier reading: T5 arm a's "100 of 133 still allocated" was
the churn reusing freed slots. It reads 0 now, and arm a's use-after-free is unchanged.

## What the spike found

1. **Under the write-time diff, ownership decides what one atom's write may free.** The diff names what the old value
   has and the new one lacks. Only the owner's write may free it. That is enough for scopes. It is not enough for two
   long-lived atoms sharing a value (T5 arm a); the counts are (item 4). Cached boxes, interned leaves, registry rows and
   another atom's values are all "lacked by the new value" at some point. Each is protected because its owner is not
   the writer. Two rules follow, each pinned by T4:
   - **a permanent table's insert allocates under the table's owner**, not the scope's. The control shows the
     difference;
   - **the box cache mints under the cache's owner.** A cached box first minted under some other id belongs to that id
     (probe: box 5 minted under id 7 stayed owned by 7 when read under id 9).
2. **Scope pins replace the escape mark** (T6, T7): a hand-out is protected by the epoch its scope pinned, never by a
   mark.
3. **Promotion costs O(1) (T1), and the toss costs O(the scope's leftovers) (T2)**, with no scan over what the
   program holds. **Atoms a scope creates are scope temporaries too (T8):** they allocate under the scope's owner, and
   their whole value goes with them at the toss. That removes ML-12 (a dead atom's value stayed ledger-held) with no
   ledger.
4. **Atom-to-atom sharing works with reference counts (T5 arm c).** Under the operator's rule, long-lived atoms share
   references with no `$`. When one holder drops a shared value, the diff alone frees it under the other. A share
   mark leaks it. The operator's counts ("used by how many") neither free it early nor leak it, even when both atoms
   write inside the shared value. A block's count lives in a side table only while the block has more than one holder
   (T9: the table is empty after 200 unshared writes). The walk that frees visits each freed block once, plus one
   decrement for each reference that leaves it; a block still held stops it. **Open (atom-domains.md §4.1):** whether
   every write keeps the counts up (measured here: 70.4 + 70.4 count updates a write on 10,000 entries), or VSv1's
   walk stays as it is and touches counts only where it meets a shared block (not measured).

   Scopes need no counts: promotion is a move (adoption), and a deref is covered by the pin.

## Limits of the spike (what a kernel implementation must still do)

- **What is Python here would be slab-resident:** the retire queue, the slot list, the owner-forward table, the
  shared set, the count table and the `published` set (a counted bit per block, out of band). The counts would be
  updated atomically.
- **Single writer.** Writes from several threads to one atom need the kernel's CAS loop with the domain pin, as eve's
  `swap-attempt!` does. T6 proves only a second thread's READ.
- **The value arm reads every entry of both versions here (O(N)).** The kernel walk reads only the retired nodes' entries
  (eve's `scan-node-value-sab-ptrs`), O(diff).
- **Layout coverage:**
  - HAMT collision nodes are not read;
  - vectors, lists and sorted maps were not exercised;
  - records were not built kernel-direct (their type box is a program-runtime internal; language-level batch 3
    covers the walker arm).
- **`kcas` still runs the kernel's hold-ledger calls and global epoch.** The spike never consults them.
- **Form temporaries are put into the scope atom by the test.** In the language, that is the compiler's job (the
  runtime atom's frame data), and the open implementation piece.

## Gap probes for the implementation plan (`gaps.py`, 2026-10-20 evening)

`python3 vs/spike/atom-domain/gaps.py [--deferred-release] [probe …]` drives the same Domain / Scope over the real
kernel with shapes the nine tests do not cover. Each probe reports `GAP REPRODUCED` or `holds`. Results:
`gaps-results-2026-10-20.txt`.

| probe | the shape | measured |
|---|---|---|
| G1 | `(let [x (:k @a)] (swap! a dissoc :k) (swap! b assoc :k x))` in a scope | a use-after-free with the diff and owners, AND with the counts: a's drop queues the block at zero, and b's store cannot take it back. Fixed by `--deferred-release` (below) |
| G2 | a value moved between two keys of one atom | the walk alone (memory-model.md model point 3: no read of the new value) frees it; eve's orphan rule keeps it by reading 2,761 blocks of the new 2,000-entry map for that one write; the counts keep it |
| G3 | one scope's results adopted by two atoms | the owner forward names one adopter: the second adopter's value is never freed (66 of 66); counts: 0 |
| G4 | a value adopted, then dropped by the adopter before the scope's toss | never freed under the owner forward (66 of 66); counts: 0 |
| G5 | a long-lived outer scope (a REPL session, a serve loop, a main form) around 200 short scopes | while it is open, nothing in the domain is freed (0 of 14,200) in either mode. With scopes that hold what they keep (a counted holder) instead of pinning from open to toss, all 14,200 are freed meanwhile |
| G6 | owner ids | the 256-id range: the domain's own atom #255 is refused as foreign. An owner per atom: 200 three-entry atoms take 1,000 pages (62.5 MiB) against 8 (1.81 MiB) under one owner. An allocator-id switch costs ~90–116 µs in this rig (a plain export call ~14 µs) |
| G7 | a lost CAS, by model point 5's walk with old and new exchanged, over an attempt that stored another atom's value | the walk names 68 blocks, 66 of them the other atom's live value; the attempt's own are 2 |
| G8 | T7's shape with no scope pin: the deref'd value stored in the scope atom (a counted holder) | holds: whole after the source's write and a churn, freed at the toss |

**`--deferred-release`** (with `--counting`): a block whose count reaches zero is queued with an entry of 0 and not
descended. A store that meets it before its epoch is safe takes it back (0 → 1). The flush frees a block only if its
entry is still 0, and only then releases its references, queueing any that reach zero at the current epoch, because
a reader that reached them through another holder may still be pinned. Measured: G1 holds (b's value whole, all of
it freed once b drops it), and T1–T9 pass 9/9 in this mode (T9: 70.4 increments and 74.7 decrements a write). What it
needs in a kernel: the storer's increment happens while its pin is held, before it unpins.
