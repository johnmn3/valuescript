# C-level speed for vanilla ValueScript: design and build plan

_Written 2026-11-06 (ET) on branch `claude/vs-1brc-o4c`, worktree HEAD `70adb1a5dd`. The four designs and their eight reviews were read at `214c65acb4`. Nothing was edited, built or run for this plan. The only commands run were read-only `grep`/`sed` checks at `70adb1a5dd`, for the census in Unit 2 and the lines tagged "[V here]"._

_Tags:_

- _[M] = measured, with its receipt._
- _[V] = verified by reading the code. "Here" means I re-read that line for this plan. "Reviewer" means a design's skeptic read it. "Design X" means the design's own [V] claim, which I did not re-check._
- _[E] = estimate, given with its basis._

_Prices are rows of `vs/toolchain/prices.tsv` and nothing else. A figure with no row says "no row"._

---

## 1. Summary

1. **The architecture.**
   - The compiler turns the vanilla fold into one call-free loop per worker (F1) and removes the per-row `[name t]` tuple (F2).
   - Every row operation stays as unboxed integers. A type test runs once where each value enters, and a miss falls back to the ordinary code. This is the "door", from design B and F3.
   - Names and temperatures are read as byte windows into the input, not as new strings (F4). The input is split across workers by byte range (F6).
   - `(transient {})` becomes a per-thread aggregate table in a "persistent scratch". This is throwaway memory that the reference counter never sees (design D, on what survives of design A).
   - **What is copied as-is at `persistent!`, and what is rebuilt:**
     - Each key record is copied byte for byte into the map's nodes. It is already a HAMT node's hash entry plus kv key bytes.
     - Each value is the body of an eve struct block (a uniform or typed tuple, operator ruling Q1), copied with one `memory.copy`.
     - The HAMT nodes themselves are built once, by a counting sort over those records.
     - The probe index (ctrl bytes and slots) is a per-thread worklist. It is thrown away and never promoted.
     - The `VS_STAB_VEC=1` arm, which builds vectors, does reshape its values. It is reported as a rule-26 gap (§2.D).
2. **The speed path at 500k rows, 1 worker.**
   - **Today:** 27.39 s best and 33.23 s default [M] (`u1m/RESULT.md`).
   - **Unit 1:** the fold phase drops by up to about 14% [E].
     - Basis: Build 2's reduce+fn fusion, 2,530 → 2,183 ms per 100k (STATUS:1004 [M]). That was on an older pair, before u1m's lazy-seq frame, which already removed some of the same cost. So the figure probably overstates the gain.
     - Unit 0's fusion-only variant replaces it with a measurement on today's pair.
   - **Unit 2:** the fold phase reaches the hand-tuned bench's marginal rate, about 55 ns a row at 1 worker and 18 at 4 workers [E]. Basis: the same loop shape, written by hand ([M] `marginal.txt`). Unit 0 then adds the measured cost of the full key compare.
     - Wall time is start-up + slurp + split (main still splits while `VS_F6_FWD` is off) + fold + format. Every term except the fold comes from Unit 0's measured phases. No wall-time figure is predicted beyond that sum.
     - For comparison, C runs 500k rows in 11 ms and costs 16 ns a row at 1 worker [M] (`marginal.txt`).
3. **What is proven.**
   - The same loop costs 1 ns an iteration in unboxed code and 500 ns in boxed code [M] (perf-1brc-revive-STATUS.md:832-835, read here).
   - The hand-tuned loop runs at 55 ns a row marginal on this runtime [M]. Its own worker timer reads 44–50 ns.
   - Changing the program's shape alone bought only 1.6–2× [M] (STATUS:820-824).
4. **What is only hoped.**
   - That the compiler reaches the hand-written shape on its own.
   - That a struct-backed tuple can be made indistinguishable from a vector.
   - That LineRange can be a full seq.
   - That the table, with a full key compare, costs about what the bench's table costs.
5. **The start-up floor.**
   - The hand-tuned bench takes 174 ms at 1k rows and 201 ms at 500k [M] (`marginal.txt`). So 87% of its 500k time is start-up, while C's whole run is 11 ms. No unit in this plan can match C's wall time at 500k.
   - "C level" can therefore only mean two things here:
     - ns per row: 55 against C's 16 at 1 worker, and 18 against C's 5 at 4 workers [M];
     - wall time at large inputs.
   - Matching wall time at 500k needs a start-up unit, which has no design yet (§3, not scheduled).

---

## 2. Components

### 2.0 How the pieces fit

Each pass runs at one of three levels, in this order:

| Level              | Passes, in order                                                     | Where                                                                                        |
| ------------------ | -------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| Form               | F6 (split across workers), then F1 (fuse), then F5 (lower the table) | The whole-program hook, analyzer.vs:3803-3869; macros.vs `auto-walk-list` :2886 [V reviewer] |
| Kernel IR pre-pass | THE INLINER, then a unique-slot pass (F3e), then F2, then F4         | In `clobox`, after `(il_root root)`, program_runtime.vs:15997 [V reviewer]                   |
| Emitter            | F3, including the range proof; SWAR inside F4's scans                | jit_wasm.vs plus its twin wasm/backend.vs, kept identical form for form (backend.vs:773-778) |

**What runs where.**

- Only ordinary eve values cross threads: promoted maps, joined through the core's mesh dispatch.
- The table lives in one thread's scratch, and no value word ever names it.

**The two emitters.** A new instruction for the unboxed code (a "rung op") must land in both emitters. The designs collided on op numbers: B used 65–72, C used 65–67 and D used 65. This is the one table:

| Op  | Instruction                    | Lands in |
| --- | ------------------------------ | -------- |
| 65  | `num-min` (two arguments only) | Unit 1   |
| 66  | `num-max` (two arguments only) | Unit 1   |
| 67  | `count` (THE LENGTH READ)      | Unit 1   |
| 68  | `vs.core/rt-addr`              | Unit 2   |
| 69+ | free for later units           | —        |

- **Tuple reads and tuple construction get no op numbers in this plan.** B's ops `rt-tnth`, `rt-tnth-l`, `rt-tuple-t`, `rt-tuple-l` and `rt-tput!` are not scheduled.
  - In this plan a tuple field read is an ordinary (boxed) producer: an inline layout test, a raw load, then `mk_lng`. The LONG BINDING EDGE then unboxes that result once.
  - Construction is a kernel row call.
  - On vanilla's hot path F5 replaces both with i64 loads and stores into the table (the mmap arms 40–55). So B-1.5 (the flags operand) and B-2.0 (no exit through `rt-long-of`) apply only to those boxed paths.
- **Unit 1 also uses `rt-addr`, before op 68 exists.** It calls the existing `vs.core/rt-addr` row once at loop entry, as `(long (vs.core/rt-addr leaf))`; F3f turns that into an unboxed local. That row exists today as a boxing call (program_runtime.vs:27648, [V design D]).

### 2.A The persistent scratch: what survives of A

**Both reviews of A returned "unsound".** A's central idea does not survive. That idea had two steps:

- build ordinary eve values (vectors, maps, strings, numbers) in throwaway memory, by redirecting `alloc_block` while a "scratch target" is on;
- then copy them into the slab at every place a value word becomes durable (the "doors").

It fails for three reasons:

- **The builders bypass the slot writer.** They copy child slots with raw `memory.copy` instead of `slot_store`: 79 sites in hamt.vs alone [V reviewer].
- **Doors at callee entry come too late.** They miss words the caller has already stored (transform.py:803-806; string.vs:184, 203) [V reviewer].
- **Scratch grows without bound.** Superseded per-row values pile up at about 575–725 MB per worker per chunk [E] (A-2 reviewer's arithmetic: ~2.3–2.9 KB a row × 250,000 lines per chunk).

**What survives, and why.** One narrow mechanism, which both reviewers checked in the code:

- a per-thread bump region, claimed and marked exactly like an `mmap/reserve!` window;
- it holds an F5 table and nothing else;
- it holds no value, and no address in it ever becomes a value word. That is rule 12(b) read literally, so the Q1 reading is not needed to make it legal.

It is safe because every existing walk already treats such a region as "not ours" [V both reviewers]:

- `tl_desc` returns 0 for it, so the tally never counts it (tally.vs:353-378);
- region walks skip it whole (`foreign_skip`, alloc.vs:1522-1527);
- `free_block_off` and `rt_emit` refuse it (alloc.vs:3352-3420; retire.vs:236-251);
- `claim_region_reuse` clears the foreign bit (alloc.vs:973-975).

The mechanism is D §1's, corrected by both D reviews and by the A reviews' layout points.

**Names (rule 12, ThreadUnsafe naming).**

- The runtime rows live in the namespace `vs.ThreadUnsafePscr`.
- The table handle is a `ThreadUnsafeAggTable`.
- The per-thread globals are `ThreadUnsafe_THW_PSCR_*`.

Everything in this mechanism is backed by thread-local memory, so all of it carries the prefix.

**Design.**

- **Per-thread state.** These instance globals are appended last in thread_word.vs, so no existing global index moves (thread_word.vs:39):
  - `ThreadUnsafe_THW_PSCR_HEAD`, `_RUN`, `_TOP`, `_END`, `_FRAME`, plus the two counters behind `stats` (regions claimed, peak TOP).
  - They are per instance, so each mesh worker has its own (thread_word.vs:31-37) [V reviewer].
- **Claiming a run.**
  1. Claim the regions (`claim_regions`, one atomic add, alloc.vs:777) and mark them foreign (`region_foreign_mark`, atomic OR, alloc.vs:1011).
  2. Atomically store a non-page tombstone at **every** region base of the run, before anything else. This stops a reused region's stale page magic from being walked.
  3. Write the header:
     - +4: the run count k;
     - +8: 'PSCR';
     - +44: the owner allocator id, in the slot `read_page_owner` reads (alloc.vs:2236-2241);
     - +0: 'FRGN', stored **last** and atomically, in mm_reserve's order (program_runtime.vs:21472-21481).
  4. Tables start 64 KiB into the run, as in mm_reserve's window.
- **The chain of runs is kept out of band.** An array of up to 32 (base, size) pairs sits in the head run's first 64 KiB. No run carries a link word (rule 12: free lists are never intrusive).
- **Runs are never freed.** They are kept for the instance's life, as the `tmemo` memos are (program_runtime.vs:3265-3279). Rule 12(d) forbids adopting them into the allocator's lifetime rules. Because no run is ever freed, no walk ever visits a run's interior regions.
- **Growth.**
  - On overflow, reuse the first chained run that is large enough.
  - Claim a new run, at least twice the size, only when none fits.
  - If the claim fails (the 2 GiB ceiling), `open!` answers 0 and the site runs its original form.
- **Frames are last-in, first-out.**
  - `open!` saves the previous RUN, TOP, END and FRAME in the table header, and `close!` restores all four.
  - Every `vs.ThreadUnsafePscr/*` row traps unless the table it is given is the current FRAME, so an out-of-order close fails loudly.
  - A nested mesh task (`$vs_help` runs tasks inline, transform.py:640-691) opens and closes inside its parent's frame. So it needs no transform.py change.
- **`stats`.** A row, `vs.ThreadUnsafePscr/stats`, answers [regions claimed, peak TOP − run base] for this thread. It is a read of the two per-thread counters, which are written at claim and at bump.
- **Peak-scratch bound** [E]: one region per worker for 1BRC.
  - Basis, D's layout arithmetic for a 4,096-capacity table with no growth (413 × 2 < 4,096):
    - header 128 B;
    - ctrl 4,104 B;
    - slots 4,096 × 64 = 262,144 B;
    - log 2,048 × 8 = 16,384 B;
    - key records ≈ 413 × ~48 B ≈ 20 KB.
  - That is about 303 KB plus the 64 KiB offset, inside one 1 MiB region. Main's absorb table is the same size.
  - It is a done-bar line in Unit 2.
- **Backstops.** A scratch address reaching any of these traps:
  - `tally_hold`'s d=0 branch;
  - `tally_permanent`;
  - `eve_region_bind` (closures.vs:445-447).

  The test reads the region base's 'FRGN' and 'PSCR' words. **It is unverified** that this costs nothing on the counted path. Unit 2's done bar prices it with a microbench.
- **Rule 12's four clauses.**
  - (a) It is reached only through `ThreadUnsafe_` globals and is never published.
  - (b) It holds no value: keys are copied bytes, fields are raw numbers, and the P2 combiner spec is a byte enum (§2.D).
  - (c) Every byte is written before it is read, and nothing is zeroed.
  - (d) Its thread discards it: `close!` restores TOP. The tally, the epoch and the free lists never learn of it.
- **Ledgers move with the work.** In the same commit, memory-model.md:137-144 and rule 12 gain the Q1 ruling, quoted from RULINGS-2026-11-05.md:5-17.

**Changed or rejected by review** (verdicts A-1 and A-2, both "unsound"):

| #                       | Blocking point                                                                                                                         | What was done                                                                                                                                                                           |
| ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| A-1.0                   | FWD (the pointer to a value's slab copy) can answer a freed copy, or the pre-mutation value after an in-place write                    | **Rejected.** There is no forwarding. A table is promoted once, at its frame's end.                                                                                                     |
| A-1.1                   | A door at a callee's entry cannot change a word the caller already stored: tally_permanent callers, `pm_unit_end_hold`, `$vs_run_task` | **Rejected**, with the whole door network. No scratch address becomes a value word, and the backstops trap.                                                                             |
| A-1.2                   | The number intern, the `lng_box` / `dbl_cache` memos and `cap_store`'s region bind fill from inside the builders                       | **Rejected**, with the allocation-target mode. Only `vs.ThreadUnsafePscr` rows write scratch. `eve_region_bind` traps on a scratch region.                                              |
| A-1.3                   | Nested mesh tasks: `release-all` at task end rewinds the parent's scratch                                                              | **Rejected** `release-all`. Frames are last-in-first-out with the FRAME check, and a nested-future test covers it.                                                                      |
| A-1.4                   | `tl_scope_at` traps on unmaterialised scopes (keeping slab children alive)                                                             | **Not applicable.** The table names no slab block.                                                                                                                                      |
| A-1.5                   | The 64-entry mark stack is unbounded and leaks on a caught throw                                                                       | **Replaced.** The frame chain lives in table headers, `try`/`finally` closes the frame, and the FRAME check catches disorder.                                                           |
| A-1.6                   | In-place writes to boxed numbers: the dual-view FLOAT64 box layout, aliasing, stale digests                                            | **Rejected.** In-place writes go only to the table's raw i64 fields, which are not blocks. Blocks are made, and sealed, at promotion.                                                   |
| A-1.7                   | ScratchLog's promote race, uncounted readers, the generation check and the FILL tail                                                   | **Dropped.** It had no consumer: F6 promotes per worker.                                                                                                                                |
| A-1.8                   | Only the run's first region was tombstoned; stale page magic on reuse; owner at +12; interior regions                                  | Owner moved to +44. Every region base is tombstoned before the header is written. Runs are never freed, so their interiors are never walked. No slot is ever written into scratch.      |
| A-1.9                   | The run chain was intrusive (a link at +28)                                                                                            | **Changed** to an out-of-band array in the head run.                                                                                                                                    |
| A-2.0                   | Builders `memory.copy` child slots past `slot_store`                                                                                   | **Moot.** No eve value is built in scratch. Promotion builds in real pages through `slot_store` (§2.D).                                                                                 |
| A-2.1                   | Scratch grows linearly with superseded per-row values                                                                                  | Only the table lives in scratch; per-row values are not made at all (F2 and F5). The `stats` row, the one-region bound above, and a done-bar line measured at 500k and 5M on 4 workers. |
| A-2.2                   | The placement pass cannot see vanilla's per-row values (they are made in callees)                                                      | **Dropped.** F5 recognises the pattern after F1.                                                                                                                                        |
| A-2.3                   | Mixed placement adds a keep per row                                                                                                    | **Not applicable.**                                                                                                                                                                     |
| A-2.4                   | The HAMT probe, `(get tm name)` ~1,230 ns [M] (STATUS:826-828), stays the floor                                                        | **Replaced** by D's byte-keyed open-addressing table with a full key compare.                                                                                                           |
| A-2 missed (build cost) | A kernel proof needs a kernel-rebuild plus a probe pair, and the landing should reuse that kernel                                      | Adopted in Unit 2.                                                                                                                                                                      |
| A-2 missed 5            | Price the scratch checks against the ~1 ns budget                                                                                      | The backstop microbench in Unit 2's done bar.                                                                                                                                           |

### 2.B The type at the door

**Design**, with every amendment from both reviews folded in.

**1. A 64-bit integer field (code 5).**

- sstruct.vs: add `SS_T_I64 5`; `ss_type_size` and `ss_type_align` return 8; add `struct_get_i64` and `struct_put_i64`. Today there are codes 1–4 only (sstruct.vs:11-13) [V here].
- program_runtime.vs: a t=5 arm in `sst_read`, `sst_get` and `sst_put`. Reads use `mk_lng`; stores use a checked `num-long`.
- analyzer.vs `native-field-hints` (:2636-2652) reads `:tag long` as int64 and `:tag double` as float64.
- macros.vs: `-leg-hint-code`, `-leg-size` and `-leg-coerce` gain int64.
- The tally reads only the type-4 (reference) fields of a struct, so code 5 is invisible to it (tally.vs:1040-1052) [V both].

**2. The tuple: a struct block that behaves exactly like a vector.**

- **Two kinds:**
  - **typed**, `^T [e…]`: flags 0x40, with its own shape signature `"[qname|…"`;
  - **uniform**: n Long fields, shape `"[Ln"`, flags 0x80|n.
- **Layout:** own header +0..255; tag 0x1A at +256; flags at +257; pad; shape at +260; field i at +264+8i.
- **Which kind an unhinted program gets.**
  - The values F5 promotes are **uniform tuples** by default (`VS_TUPLE=auto`). Every field of every entry was admitted by the exact `rt-long?` door (§2.D), so each element is a Long by a run-time test, not by static class. That is the condition `rt_tuple_l` checks per value.
  - This is not B5. B5's static rule fails on `[t t t 1]` because `t` is boxed (verdict B-2.4). B5, tuples at untyped literal sites, stays unscheduled.
  - If the forced-tuple rerun of the vector deftests fails on Unit 2's probe pair, the default becomes `VS_STAB_VEC=1` before the freeze, and the reshape gap is reported.
  - A `^Stats` hint makes typed tuples.
- **The hint never coerces.** A typed tuple is built only when every element already has its field's class. Otherwise today's `with-meta` vector is built. `(nth ^Stats [1.5 2 3 4] 0)` is 1.5, as in Clojure.
- **Equality and hash are decided in the kernel.** Each site of the census in Unit 2's frozen list gets a tuple arm or a promote-to-vector first:
  - seqkind 4, with `seqn` / `seqat` answering boxed fields;
  - arms in `eqv_m`, `wide_of` / `coll_hash` and `pitems`;
  - `hc_kind` answering 0, so a tuple's hash is never memoised;
  - eve.vs `_seq_root_kind` answering 0;
  - `kvecp`.
- **On the core.vs side:**
  - `prog-h-tuple?` is the **one** reader of byte +257;
  - tuple arms go into `prog-h-pred-vec?` / `prog-h-pred-uvec?`, `rt-kvec?`, `rt-vecform?`, the `type-byte … 18` lines and the type-26 arms (all listed in Unit 2);
  - every other vector operation promotes to a vector first;
  - the arms are tested before, and independently of, the lazily installed struct hooks (core.vs:17099-17113);
  - nothing is minted through `prog-h-type-note!`, which checks and then sets, so it races (core.vs:17121-17126).
- **Content address.**
  - The problem: tuples of 288 B and more copy their own SHA into their parent's slot (`_slot_image` tier 1, eve.vs:4112-4181), and no seal ever runs on a struct. So every tuple would carry the same zero digest.
  - The fix: a T_SSTRUCT content seal, taken at the first image read, following the pending-vector-seal pattern (`vec_seal_pending`).
- **The constructor writes the flags.** `rt-struct-alloc-t` gains a flags operand. The uniform-tuple test repeats `sst_lidp`'s pre-checks (address ≥ 65536, not a handle, CID word 0) before reading +256 or +257.
- **Shape ids are constants of the emitted code.** They are interned at `_start`, with one set-once cell per uniform arity, written by CAS as `SS_REG_SLOT` is. There is no var read or registry probe per construction.

**3. The door itself: downstream shaping.**

- **THE LONG BINDING EDGE** (shipped as F3f in Unit 1). A `let` local bound from a boxed value is tested once per evaluation of its binding. If the value is a Long, it is unboxed into an i64 local; otherwise the boxed body runs.
  - Loop locals are excluded, because every `recur` rebinds them.
  - A struct-mask parameter keeps the existing rule against fn-level recur (jit_wasm.vs:3778-3782).
- **Tuple field reads are boxed producers, never unboxed ops** (§2.0).
  - The emitted read is: an inline layout test, then a raw load boxed by `mk_lng`, else the generic `nth`.
  - A miss never leaves through `rt-long-of`, which throws on a Double or nil where `nth` would answer (jit_wasm.vs:4920-4927; program_runtime.vs:85807-85812).
  - The layout test is emitted inline because `sst_lidp` is private (program_runtime.vs:85774).
- **The exact Long-class door test** is a new kernel row, `rt-long?` (§2.D).
- **How Q2's "compile the custom type at runtime" is served.** The specialised and generic bodies are compiled ahead of time from one IR. A run-time door test picks between them per value (THE PARAMETER EDGE, jit_wasm.vs:3325-3349). That is how the type at the door shapes the downstream pipeline.

**4. The interface to F5.** A table slot holds the struct body: bytes +256 onward, that is tag, flags, pad, shape and fields.

- Only scalar field codes (1, 2, 3, 5) are allowed. A shape with reference fields is never placed in scratch.
- A slot's address lives only in an i32 local and never becomes a value word.

**Not scheduled from B, with the reasons.** None of these is on the 1BRC path once F5 takes over the update and the merge:

- **B2:** the tuple binding edge and the STRUCT parameter mask.
- **B3:** THE REUSE (in-place update). F5's in-place update is its native case.
- **B4:** the cross-run door profile (R1). It needs B5 first (verdict B-2.4).
- **B5:** hint-free tuples at literal sites. F5-promoted values are covered above.
- **B6:** in-run specialisation (R2).
  - It needs the `vs.load` wiring, the session-copy image, the active-segment fix and the RUN-KEPT drop.
  - Its compile cost is 110–164 ms a defn [M] (dynamic-link-abi.md §8). 110 ÷ 201 is about 55% of the 201 ms target.
- **`vector-of :long` as a tuple:** Clojure's primitive vector stays primitive on `conj`.
- **Rung ops for tuple reads and construction:** §2.0.

**Changed or rejected by review** (B-1 and B-2, both "sound with amendments"):

| #          | Blocking point                                                                                                                                                                                          | What was done                                                                                                                                                                                                                                    |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| B-1.0      | Every tuple carries the same zero digest: lost atom updates, double drops, hmemo collisions                                                                                                             | T_SSTRUCT pending seal. Deftests: two threads `swap!` one atom holding tuples; a hash map of tuples.                                                                                                                                             |
| B-1.1      | `=` and hash are decided in kernel sites the list did not name                                                                                                                                          | The census is listed, file:line, in Unit 2's frozen list. A disposition per site is written before the freeze. The forced-tuple rerun of the vector deftests is in Unit 2's done bar.                                                            |
| B-1.2      | THE REUSE's store order, partly updated tuples, last-use frees                                                                                                                                          | B3 is not scheduled. F5 adopts the rule: every operand is computed into locals before the first store, and no drop is emitted for table fields (they are not blocks). Deftests: a permuted-operand UPD, and an overflowing operand inside `try`. |
| B-1.3      | Reference fields copied raw into scratch; a slot address used as a value; key liveness                                                                                                                  | Scalar codes only, and the slot address stays in i32 locals. A key is copied into the table's key record chain at insert. Slot +4 names that copy, never the input (§2.D).                                                                       |
| B-1.4      | A binding guard on a loop local goes stale at `recur`                                                                                                                                                   | Loop locals excluded.                                                                                                                                                                                                                            |
| B-1.5      | A tuple built in unboxed code carries flags 0                                                                                                                                                           | No tuple is built in unboxed code in this plan (§2.0). The allocation row takes a flags operand, and the uniform test repeats the pre-checks.                                                                                                    |
| B-2.0      | The slow arm through `rt-long-of` throws on Doubles and nil                                                                                                                                             | Tuple reads are boxed producers (§2.0). Deftest: Double, nil and BigInt through a destructured binding.                                                                                                                                          |
| B-2.1      | The hint truncated `1.5` to 1                                                                                                                                                                           | **Coercion removed**, test inverted.                                                                                                                                                                                                             |
| B-2.2      | `t` never reaches unboxed code in `add-row`; count the calls left                                                                                                                                       | THE LONG BINDING EDGE (fix a), in Unit 1. Unit 1's done bar counts the `num-*` calls left per row.                                                                                                                                               |
| B-2.3      | A var read or registry probe per construction                                                                                                                                                           | Shape ids are constants. Unit 2's done bar states the instruction count per construction.                                                                                                                                                        |
| B-2.4      | R1 learns nothing without B5                                                                                                                                                                            | R1 not scheduled. When it is, it depends on B5.                                                                                                                                                                                                  |
| B-2.5      | `sst_lidp` is private                                                                                                                                                                                   | Emitted inline.                                                                                                                                                                                                                                  |
| B (missed) | Hook independence; the `prog-h-type-note!` race; `^:int32` wraps silently; per-worker transients under F6; R1 merge timing; the `kvecp` census; one owner for byte +257; `bench_mmap_p` as the baseline | All adopted. Unit 0's `^:int32` microbench is valid only at 500k. F6 splits before F5 lowers.                                                                                                                                                    |

### 2.C The fused, unboxed, byte-window, parallel lowering (F1, F2, F3, F4, F6)

**F1: the fused loop** (macros.vs and analyzer.vs; records only).

- **Trigger.** `auto-walk-has?` (analyzer.vs:3824) also fires on:
  - `(reduce F INIT CHAIN)`, with CHAIN made of nested `map` / `filter` / `remove` / `keep` over one collection;
  - the same chain spelled through `transduce`.
- **Guards on the trigger.**
  - A symbol counts only when it resolves to `clojure.core` and no local binding of that name exists.
  - Fusing `map`, `filter` and `keep` requires `g` and `p` to infer as pure (macros.vs:3951). Clojure's chunked seqs realise elements ahead of `f`.
- **Emission: three arms, chosen at run time by a type test.** F, INIT, the step functions and the collection are each evaluated once, in Clojure's order.
  1. A line range.
  2. An indexed collection, with its count hoisted.
  3. The seq walk.

  A `reduced?` result exits the loop.
- **Arm 1 is emitted as its own generated top-level defn**, `<site>__line-fold [lr init]`. This does two things:
  - a user `=` left in arms 2 or 3 cannot veto unboxed code for arm 1 (jit_wasm.vs:3581-3654) [V reviewer];
  - THE INLINER, which works only in a defn's root, can inline `parse-line` and `add-row` into it.
- **The inlining budget.** 64 inlined sites per root [V reviewer, C-2]. A template may be 256 nodes for program namespaces and 64 for `vs.*` (program_runtime.vs:15930-15934) [V here]. `parse-line` is counted with `parse-tenths` already inlined.
- **LineRange** (core.vs) is a deftype with fields `[leaf lo hi lim]`. The leaf is a reference; the other three are int32. **It stores no address.**
  - **Byte layout** [V here: `-leg-layout` lays fields out in declared order from offset 8, each aligned to its size, with a reference taking a 64-B slot aligned to 8 (macros.vs:1958-1968; sstruct.vs:11-23)]:

    | Offset     | Field           |
    | ---------- | --------------- |
    | +0..255    | own header      |
    | +256       | tag             |
    | +257       | flags           |
    | +260       | shape           |
    | +264..+327 | `leaf` slot     |
    | +328       | `lo` (ak 2625)  |
    | +332       | `hi` (ak 2657)  |
    | +336       | `lim` (ak 2689) |

    The stride is 88 and the block is 344 B. The ak values are pinned by `line_range_seq_test`.
  - `base = (long (+ (vs.core/rt-addr leaf) 24))` is computed once at loop entry into an i64 local, through the existing `rt-addr` row (§2.0).
  - lo and lim are read with `(.-lo lr)` property syntax and hoisted before the loop.
  - A leaf of 2^31 bytes or more takes the fallback arm.
- **LineRange must be a full seq, and that is unverified.** No VSv2 deftest shows a deftype implementing seq for core's dispatch [V reviewer, C-2 missed 8].
  - `line_range_seq_test` (Unit 1) compares a LineRange against a vector of the same lines on `first`, `next`, `seq`, `seq?`, `sequential?`, `count`, `=` and `hash`. It also compares against `rt-cs-split` on `""`, `"\n\n"`, `"a\r\n"` and `"\n\na"`.
  - This test **gates** two things: arm 1, and F6's hand-off of LineRanges.
  - If it fails, F6 hands each worker a vector built on that worker (correct, but no zero-copy). Arm 1 is then off, and Unit 2's expected delta is restated before its freeze (§3).
  - F6 hands a LineRange only to a function whose body uses the chunk solely as a `reduce` / `map` / `filter` seed.

**F2: scalar replacement of fixed tuples** (kernel, `sr_root`, after the inliner).

- **Candidate.** A `let` bound to a vector literal of at most 8 items. Every use must be one of:
  - `nth` / `get` with a constant index;
  - `count`;
  - `first` / `second`;
  - the `rt-drop-own` / `rt-supersede` that last-use analysis inserts (analyzer.vs:10226-10236).
- **Rewrite.** The vector becomes n locals, and those drops are deleted with it.
- **Why hoisting is safe.** The analyzer reuses a slot only after its `let` ends. (The design's original argument, that il_fresh gives every slot a unique number, is false.)
- The earlier statements of an IRDo are hoisted in their original position, before the items.
- An index outside [0, n) keeps the original call, so IndexOutOfBoundsException is preserved.

**F3: rung typing** (both emitters; Unit 1, except F3e).

| Item          | What it does                                                                                                                                                                                                                                                                                                                                   |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| F3a           | A loop opens no scope per iteration when its memory loads and stores (ops 40–45, 50–55) have pure, unboxed operands. The arm itself must pass `w5-sc-rung-call?`. The decision applies only to the unboxed body. The read-modify-write arms 46 and 47 are excluded. This gives vanilla nothing until F5 removes `get` and `assoc!`.            |
| F3b           | The hold rule treats an unboxed **number** node as scalar. That is safe because number boxes are never reclaimed (program_runtime.vs:15505-15510). This retires the hand idiom `(bit-or (mmap/i64 …) 0)`.                                                                                                                                      |
| F3c           | A store whose value is unboxed but not a plain local goes through the `w5-rung-s` scratch local.                                                                                                                                                                                                                                               |
| F3d           | `num-min` and `num-max` as ops 65 and 66, for two arguments only, with the static mirror kept in agreement. A Double operand keeps the call (NaN rule).                                                                                                                                                                                        |
| F3e           | Moved into the IR (Unit 2): a pre-pass gives every `let` and `loop` binding a unique slot.                                                                                                                                                                                                                                                     |
| F3f           | THE LONG BINDING EDGE. `num-long`, or a `^long` hint over a boxed operand, produces an unboxed value. `reduced?` and `nil?` of an unboxed value fold to false.                                                                                                                                                                                 |
| F3h           | Ports THE LENGTH READ (op 67) and THE SERVED SHAPE, per form, from `claude/upbeat-dijkstra-yu8lmo`, with the backend token fix (STATUS:1007-1013). Design C counts that branch as 2,114 commits behind [V design C]. It is not re-counted here, because this clone is shallow (`git rev-parse --is-shallow-repository` → true, here).          |
| F3r           | The range proof removes an overflow test only when overflow is impossible. `count` is a source only for string and vector lengths. A loop cursor needs a lower bound on its own start and on the accumulator's start. The `(inc x)` feed needs x ≥ p, from the scan's bound. Otherwise E1's exact overflow flag stays (jit_wasm.vs:4456-4498). |
| `VS_RUNG=why` | Prints a line for each frame that falls off unboxed code, and for each loop that still opens a scope per iteration, with the reason.                                                                                                                                                                                                           |

THE BAILOUT is not ported: F4's slow paths are local (C's open question 3, recommendation applied).

**F4: byte-window strings** (kernel, `bw_root`, after F2).

- **A window** is three i64 locals over a STRING_LEAF's bytes (bytes at +24, length at +16; string.vs:10-17): base, ws (window start) and we (window end).
- **Rewrites:**
  - `count`;
  - `str/index-of` with a one-byte needle: an inline scan, 8 bytes at a time with SWAR, using the ctz op;
  - `subs`: a narrower window;
  - `(= (first w) \c)`;
  - `parse-long` whose only consumer is arithmetic;
  - `.charCodeAt`;
  - `=` against a string literal.
- **WINDOW PHI.** An `if` whose arms are windows is itself a window. Vanilla writes exactly this: `s (if neg (subs s 1) s)` (vanilla_1brc.vs:19-20) [V here].
- **The door test needs only a STRING_LEAF, not ASCII,** for index-of, subs, first= and parse-long. An index found by matching an ASCII needle, used only as `subs` bounds on the same string and moved only ±1 past that needle, is byte-exact on any UTF-8 text. `count`, and any index that reaches user arithmetic, need the ASCII proof.
- **`rt-text-ascii-base` is read-only.**
  - For a big leaf it reads the INDEX WORD with an atomic load and never writes it.
  - A leaf of 10,216 B or less is always scanned, and its word is never read (program_runtime.vs:86205-86210, 86595-86620) [V reviewer].
- **Slow paths.**
  - A nil index passes `nil` to the slow call, so the exception is an NPE.
  - The slow arm that continues the loop (for inputs like `"+5"` or leading zeros) is wrapped in an explicit scope open and close. The loop's scope elision then stays sound.
- **Every other use** (a map key, `str`, a return, a store) materialises a real STRING_LEAF.
- **F5's key reads** go through two primitives, `key-base` and `key-len`. F4 lowers them on a window; otherwise they read the leaf.

**F6: the range-split parallel fold** (records only; the port is allowed by Q4).

- **Shapes:**
  - S1: vanilla_1brc.vs:57;
  - S2: `(reduce ^{:combiner M} F INIT SEED)`;
  - S3: the same reduce at the end of a `->>` chain;
  - S4: the associative reducers.
- **When re-chunking is legal:**
  - the programmer's hint (S2, S3);
  - a built-in reducer with a range-lattice proof: `+` and `*` only when every element is a proven Long and no partial sum can overflow; Doubles refused;
  - for S1, F5's per-key monoid proof: `add-row` and `merge-stats` agree per component on min, +, max and count.
- **Identity seeding.** Each worker starts from the reducer's identity. The user's INIT is applied once, in the outer merge, which uses the declared combiner (`into` for `conj`).
- **Emission goes through the core's mesh dispatch:** `vs.core/thread-pmap-chunks` (core.vs:7335; `prog-h-par-dispatch` :7300). That dispatch:
  - holds the closure before publishing it (core.vs:19871);
  - joins in input order;
  - takes the serial branch on a worker, or below 2 units [V here, core.vs:7335-7340].
- **A defect found here, fixed in Unit 2.** `prog-h-par-dispatch` joins futures first to last with no catch [V here, core.vs:7324-7327]. When one join throws, the later futures of that batch are never joined, and their mesh slots stay taken. The reviewer reports the next spawn then fails with "every mesh slot holds a task" (thread.vs:127-129) [V reviewer].
  - Unit 2's core.vs list makes the dispatch join every future of the batch, then rethrow the first exception. This also fixes `pmap`.
  - A `fold_par_test` case pins it.
- **The seed.** W LineRanges are built on main over one leaf. Each lo is aligned forward to a line start; lim is where the trailing empty lines begin. Where the leaf comes from:
  - **`VS_F6_FWD` off (the default).**
    - F6 reads `lines`'s recorded init from `auto-walk-defs`. It needs no lookahead, because `lines` and `text` precede the site.
    - When that init is literally `(str/split-lines T)` with T a top-level def symbol, the emission uses T's value as the leaf. `lines` is still built as written, so main still splits.
    - Conditions:
      - whole-file `vs compile` only, with records edges from the site to `lines` and to T;
      - refused when either name is `^:dynamic`, is defined again later in the unit, or appears in `var` / `resolve` / `ns-resolve` / `eval` / `intern` / `alter-var-root` / `with-redefs` anywhere in the unit;
      - at run time the site checks that T's value is a STRING_LEAF, and otherwise runs the original form.
    - Because neither name is rebound, the LineRanges over T are exactly the lines of `lines`.
  - **`VS_F6_FWD=1`, seed forwarding.** `lines` is never materialised on main. It is restricted:
    - only a whole-file `vs compile`, with a pre-scan of the unit;
    - a records edge to the forwarded def and to every free var of its init;
    - refused when any of them is defined again later in the unit;
    - never in THE SESSION;
    - a dynamic read of the forwarded def throws by name.

    It stays off until §5 Q1 is answered.

**Changed or rejected by review** (C-1 and C-2, both "sound with amendments"):

| #                | Blocking point                                                                                                                                                                                                                               | What was done                                                                                                                                                                         |
| ---------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| C-1.0            | INIT applied W+1 times; the wrong merge function; regrouping changes rounding and which overflow is thrown                                                                                                                                   | Identity seeding, INIT once, the declared combiner, `+`/`*` only under a proof, Doubles refused. Deftests: a non-identity INIT; `[-1 MAX 1]` and `[1 MAX -1]`.                        |
| C-1.1            | `thread-future` without `vs.thread` frees the posted closure under the worker                                                                                                                                                                | Emission uses the core's dispatch. Deftest in a namespace that does not require `vs.thread`.                                                                                          |
| C-1.2            | The `base:i64` field cannot be built; wrong `rt-field` arity; a stored address can dangle                                                                                                                                                    | No address stored; int32 and reference fields at the offsets above; base computed at loop entry.                                                                                      |
| C-1.3            | `rt-text-ascii-base` would publish into a shared leaf; small leaves have stale words                                                                                                                                                         | Read-only spec (above). Deftest: a reused small block whose stale word is 1 over non-ASCII bytes.                                                                                     |
| C-1.4            | F4's slow arm continues under scope elision                                                                                                                                                                                                  | Explicit scope pair. Deftest: `"+5"` rows through an elided loop, counting allocator events.                                                                                          |
| C-1.5            | F3e's per-type local split breaks the slot-indexed tally readers                                                                                                                                                                             | Moved to the IR unique-slot pass.                                                                                                                                                     |
| C-1.6            | Seed forwarding needs lookahead, writes no records edge, and its throwing var was undesigned                                                                                                                                                 | Default is C-1.6's alternative (above: read T's leaf, keep `lines`). Forwarding restricted and behind a switch that is off; §5 Q1.                                                    |
| C-1.7            | F2's `il_fresh` argument is false; last-use drops; IRDo statements                                                                                                                                                                           | Argument restated; drops deleted with t; statements kept in position. Deftest where last-use analysis inserted a drop.                                                                |
| C-2.0            | A user `=` in arms 2 or 3 vetoes unboxed code for the whole frame                                                                                                                                                                            | Arm 1 is its own defn. `VS_RUNG=why` must not print `not-numeric-frame` for it once F4 lands (Unit 2). Unit 1 records the reasons it prints on a probe.                               |
| C-2.1            | A window rebound through an `if` materialises every row                                                                                                                                                                                      | WINDOW PHI. Deftest written exactly like `parse-tenths`, with 0 materialisations per row.                                                                                             |
| C-2.2            | `rt-field` misused; lim re-read every iteration; layout not stated                                                                                                                                                                           | Property syntax, int32 fields, hoisted; the byte layout is stated above.                                                                                                              |
| C-2.3            | The "≈4.8 µs floor, 11×" was overstated                                                                                                                                                                                                      | Restated from the measured table. F1+F2+F4 without F5 is about −23% (2,222 → 1,707 ms per 100k, STATUS:822). The ×W from F6 is unknown. None of it approaches 55 ns a row without F5. |
| C-2.4            | The kernel passes had no fast-path gate                                                                                                                                                                                                      | Kernel-rebuild plus probe pair before freezing (Unit 2). The WAT re-mirror is a pre-freeze check.                                                                                     |
| C-1 missed 6     | Joins left undrained after a throw                                                                                                                                                                                                           | **The plan's earlier "inherits pmap's draining" was wrong.** The dispatch does not drain [V here, core.vs:7324-7327]. Fixed in Unit 2 (above).                                        |
| C-2 missed 8     | LineRange as a seq unverified; the worker-built vector should be the default until proven                                                                                                                                                    | `line_range_seq_test` in Unit 1 gates arm 1 and the LineRange hand-off. The worker-built vector is the fallback.                                                                      |
| C (missed, rest) | Purity gate; range-lattice limits; nil not −1; F3b numbers only; F3a's call check; the per-index UTF-8 rule; the 2 GiB ceiling; symbol resolution; inline budget; two-argument min/max; F3r's feed form; F3a gives vanilla nothing before F5 | All adopted. The 2 GiB ceiling puts 1B rows out of this plan's done-bars (§3, not scheduled).                                                                                         |
| C (build line)   | L-A said "jit_wasm.vs, macros.vs and analyzer.vs are never whole-file minted"                                                                                                                                                                | **Changed.** procedure.md:45-49 governs: the harvest mints every edited file, the compiler's own files included (§3).                                                                 |

### 2.D The aggregate table (F5)

**Design**, with every amendment folded in.

**Recognition** (macros.vs `agg-walk-form`, run from a second arm of the analyzer's hook; single-threaded, guarded by an atom like `auto-walk-busy`).

- **P1, accumulate.**
  - The forms: `(persistent! (reduce STEP (transient I) COLL))`, or the bare reduce. I is `{}`, `(hash-map)` or `(array-map)`.
  - STEP's body must be one of three `if-let` / `let` / `assoc!` spellings over `(get A K)`.
  - UPD and INI must be vector or deftype literals of one arity. They are built from constant-index reads, the row's bindings, constants, arithmetic, min, max and compares.
- **P2, merge.**
  - It fires on any top-level form holding `(reduce SYM …)`, where SYM resolves to a recognised `reduce-kv` merge.
  - The lowered site is emitted as a generated top-level defn, and the `def` calls it. So no loop or `try` sits in a `def` init, which is the shape behind the bench's compile gap.
- **The var check.** The lowering copies `add-row`'s body, so:
  - it refuses a `^:dynamic` name, or one defined twice in the namespace;
  - at site entry it compares the var's root with the function value captured at compile time, and runs the original form if they differ.
- **Refusals.**
  - A windowed compile that cannot find the step's defn refuses rather than guess.
  - F6 splits first and F5 lowers per worker. The emitted loop and the deopt `reduce` are marked `no-fuse`.

**Emission: not through THE INLINER.**

- **Tier 2, the target.** Inside F1's arm-1 defn, after F2 and F4, the probe-and-update state machine is emitted **inline** in the per-row branch. `name` is a window and `t` is an unboxed local from THE LONG BINDING EDGE.
- **Tier 1, when `t` arrives boxed.** A generated helper, `add-row__agg [tab name t]`. Its parameter edge is the one door that unboxes `t`. Its key base comes from op 68.
  - **Its site spelling is the one Unit 0 measures faster:**
    - (a) a `loop` over `first` / `next`; or
    - (b) `reduce` with a generated step closure, deopting through `reduced` plus a generic continuation.
  - Unit 2's frozen list names the winner.
- **Emitted shapes stay on unboxed code:**
  - nested `if`s, never `and`, because `and` expands to a `let`, which is not a fused test (macros.vs:925-936);
  - every stored value is bound to a `let` local first (`w5-rung-simple?`);
  - op 68 (`rt-addr`) is kept outside `w5-rung-num-op?` and the memory-arm guard rule;
  - `VS_F5_TRACE` fails a test when the frame is boxed.

**The door.** A new kernel row, `rt-long?`, is an exact Long-class test. It accepts:

- a raw scalar 1..65535;
- the INT32 tag;
- a FLOAT64 box not marked Double;
- a LONG box.

It is never `int?`, which answers true for an integral Double such as 12.0 (core.vs:6595; program_runtime.vs:9048-9051). Hints choose the specialisation. The test always stays, and folds to true only where an edge has already proven it.

**Layout** (table base T).

- **Header,** 128 B:
  - 'PTAB', cap (4,096 by default), mask, count, field count nf, stride, shape, flags;
  - absolute addresses of ctrl, slots and log;
  - the key-chain pointers;
  - the saved previous RUN/TOP/END/FRAME;
  - **the P2 combiner spec:** one byte per field, an enum of the recognised per-component ops (0 min, 1 checked `+`, 2 max, 3 `unchecked-add`, 4 `bit-or`, 5 `bit-and`; D §6). It is never a value word, so rule 12(b) holds.
- **ctrl:** cap bytes plus 8; 0x80 means empty. `open!` writes all of them. That is the builder initialising the field it reads, not zeroing (memory-model.md:242-248).
- **Slots,** 64 B each, one cache line. Fields are i64. The body from +16 is byte for byte a struct block's +256 onward. Up to 5 fields fit; larger shapes use stride 128.

  | Offset | Field                                                                                     |
  | ------ | ----------------------------------------------------------------------------------------- |
  | +0     | h32                                                                                       |
  | +4     | absolute address of the key text **inside this table's key record**, never the input leaf |
  | +8     | key length                                                                                |
  | +12    | entry index                                                                               |
  | +16    | tag 0x1A                                                                                  |
  | +17    | flags (0x84 uniform, 0x40 typed)                                                          |
  | +18    | pad                                                                                       |
  | +20    | shape                                                                                     |
  | +24+8i | field i                                                                                   |

- **Log:** `[record:i32][slot:i32]`, in insertion order.
- **Key record chain:** chunks bumped from TOP within the run's bounds. This was D's "arena", renamed under rule 12.
  - Each record is: 16 B of xxh3_128 over the canonical key; i32 klen; then `0x01 [0x03] text` (the `str_key` rule, program_runtime.vs:21954-21969); padding; and 8 B of slack.
  - These are exactly a HAMT node's hash entry and kv key bytes.
  - Because +4 names the copy, the key's liveness never depends on the input or on any slab block.

**One row.**

1. A word-at-a-time multiply hash over the key text. The masked final load is **skipped when no bytes remain**.
2. The ctrl tag, then h32, then the length, then a **full word-by-word key compare** with the last word masked. This closes bench defect 3 (REPORT §3).
3. On a hit, all new field values are computed into locals, then stored. min and max are compare-and-select; `+` and `inc` stay checked.
4. On a miss, a **reserve step** runs **before any store**. It makes room in the key record chain, ctrl, slots and log, or it answers 2 (deopt).
   - It also answers 2 for a key that `str_key_long` would key by content: a text over 8,192 B, or exactly 8,192 B led by an escaped byte (program_runtime.vs:21944-21953) [V here].
   - The door already refuses texts of 8,191 B or more (D §5), so this is a second guard.
   - After the reserve step, the fields are written, the ctrl tag last, and the log entry committed.

- **Growth** re-inserts by walking the log. Reaching cap 2^20 means deopt.
- **STRING_LEAF's CID** is read from a kernel constant row, never hard-coded; string.vs:27-30 calls it a placeholder.

**Promotion** (`pscr_promote`; mode 2 builds the persistent map, and modes 0 and 1 wrap it).

- **Keys:** the key records are copied verbatim into nodes.
- **Map:** a new `hm_build_entries` builds the canonical HAMT in one pass:
  - a counting sort per 5-bit level;
  - collision buckets in key-byte order (hamt.vs:1010-1016, 2101-2108);
  - children written through `slot_store` into real pages;
  - each node sealed.

  A node past 65,535 B falls back to the generic build. The limit comes from hamt.vs:872, where `node_class` answers −1 past 65,535 [V here].
- **Array-map order** (n ≤ 8, and `{}`'s insertion order). Promotion replays `aord_tadd` over the log, as D §3 step 3 specifies:
  - each fingerprint is `kfp` (24-bit FNV-1a) over the record's canonical bytes;
  - the order turns off at the 9th key, or on a duplicate fingerprint (program_runtime.vs:19825-19834);
  - while it is still on, promotion writes +336 = n and the fingerprints at +337 + 3j.
- **Values, the default for an unhinted program** (uniform tuples, §2.B; Q1):
  1. `struct_alloc(shape)`;
  2. the type word, lid and flags;
  3. `memory.copy(b+256, slot+16, 8+8n)`;
  4. the pending seal.

  With `^Stats`, the same steps make typed tuples.
- **Values, the `VS_STAB_VEC=1` arm:** `mk_lng` per field, plus `vec_from_slots`. This is a reshaping promotion. It is reported as the rule-26 gap for untyped vectors, because invariant J forbids inline scalars in a vector (vec.vs:16-19).
- **Modes:** mode 0 and mode 1 reuse `tr_new` / `tr_persist` over a mode-2 promotion, instead of hand-replicating flag bits (program_runtime.vs:25456-25561).

**Deopt by promotion.**

- When the door refuses, the table is promoted to a live transient equal to the generic one after the same rows.
- The original STEP then runs on this row, and the generic `reduce` continues over the rest.
- Rope and keyword keys trap in the generic path today (k7tokey, program_runtime.vs:9907-9908). So their fixture can only be "traps identically".

**P2 merge.**

- `absorb!` makes two passes, read-only and then stores, so it is all-or-nothing per map.
- Each value may be a uniform or typed tuple of nf Longs, read by layout, or a vector of nf Longs.

**F6 interface.**

- Workers promote (mode 1) before their results cross threads.
- Main absorbs the P maps into its own table and promotes once.
- No scratch ever crosses a thread (rule 12(a)).

**Changed or rejected by review** (D-1 and D-2, both "sound with amendments"):

| #                | Blocking point                                                                                                                                                                                                                                                                                                                                                                                                           | What was done                                                                                                                                                                                                                                                                        |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| D-1.0            | `close!` restores only TOP, so later bumps run past the old run; runs leak on every call                                                                                                                                                                                                                                                                                                                                 | Restore RUN, TOP, END and FRAME; reuse chained runs. Deftest: claimed-region count flat over 100 calls, and no byte changed past the old run.                                                                                                                                        |
| D-1.1            | `int?` accepts integral Doubles, which are then truncated into the table                                                                                                                                                                                                                                                                                                                                                 | `rt-long?`. Fixture: `t = 12.0` takes the generic path.                                                                                                                                                                                                                              |
| D-1.2            | Hints treated as proofs                                                                                                                                                                                                                                                                                                                                                                                                  | Hints choose the specialisation; the door test stays.                                                                                                                                                                                                                                |
| D-1.3            | `add-row`'s body copied at compile time while the generic path calls the var at run time                                                                                                                                                                                                                                                                                                                                 | Refuse dynamic or redefined names; identity check at site entry. `with-redefs` fixture.                                                                                                                                                                                              |
| D-1.4            | The arena never grows; INSERT stores before it can refuse                                                                                                                                                                                                                                                                                                                                                                | A chunk chain for key records; the reserve-then-commit split.                                                                                                                                                                                                                        |
| D-1.5            | The rule-26 text overstated eve shape                                                                                                                                                                                                                                                                                                                                                                                    | Stated plainly in §1 and above: the probe index is a per-thread worklist and never promoted; key records are verbatim; tuple bodies are verbatim (Q1); the HAMT nodes are built; the vector arm is a reshape, reported as a gap.                                                     |
| D-2.0            | THE INLINER will never inline the helper                                                                                                                                                                                                                                                                                                                                                                                 | Inline emission at the site; the helper only for the boxed tier. Correction: the cap for program namespaces is 256 nodes, not 64 [V here, program_runtime.vs:15930-15934]. The helper's node count is unmeasured, and inline emission does not depend on it.                         |
| D-2.1            | The kernel proof needs a kernel-rebuild; the plan ran two rebuilds                                                                                                                                                                                                                                                                                                                                                       | One rebuild, one probe pair, and the landing reuses that kernel (§3 Unit 2). WAT re-mirror added to the list.                                                                                                                                                                        |
| D-2.2            | P2 never sees vanilla's `def stats`; a loop in a `def` init                                                                                                                                                                                                                                                                                                                                                              | Trigger on `(reduce SYM …)`; generated defn.                                                                                                                                                                                                                                         |
| D-2.3            | The ceiling was overstated: 4.8 µs ignores the 451 ns empty loop; the site's own costs were omitted; pick a site spelling                                                                                                                                                                                                                                                                                                | Restated as at most about 3.45 µs a row, minus the site's added `first` / `next` / `nth` / call costs. Tier 1 alone is single-digit percent at 500k [E] (D-2 reviewer). The gain arrives at tier 2. Unit 0 measures both spellings, and the winner is named in Unit 2's frozen list. |
| D-1 missed 5     | Deopt, then generic writes over promoted nodes                                                                                                                                                                                                                                                                                                                                                                           | Fixture: deopt after 413 keys, then 100 generic `assoc!` touching promoted nodes, a flush, and `=` against the generic map.                                                                                                                                                          |
| D (missed, rest) | `and` vs nested `if`; store values in locals; `rt-addr` outside the guard rules; cap deopt before any store; read past the leaf; the CID constant row; seal-discipline fixtures; open questions already answered (rule 24); U0 is a lower bound; windowed compile refuses; FRAME check; pass order and `no-fuse`; `tr_new` reuse; memo-cached boxes at n = 10,000; the array-map order replay; traps-identically wording | All adopted.                                                                                                                                                                                                                                                                         |

---

## 3. The build sequence

**The run recipe for every unit.** All runs use Unit 0's recipe: medians of 3, on a quiet box, with the pair id recorded. Output is checked with `check2.py`, which must classify every run as IDENTICAL to cfast. "Marginal" means (5M − 500k) ÷ 4.5M per row; it is the one metric speed is graded on.

**Cost notes that apply to every row of the table below.**

- **The probe-pair price may not still apply.** The probe-pair row (360 s, measured 2026-10-28) was taken "over an existing cut". The cut step has since been removed (U4.4 (i)), and procedure.md:77-79 now defines a probe pair as linkstream plus one `byform-link` that builds its own template. So this plan quotes 360 s as the cited figure, but whether that figure still holds is unverified until a probe pair runs.
- **Re-minting after a landing.** A landing whose pair emits code differently re-mints "the records that pair emits differently — the universe when that is not known" (procedure.md:67-70).
  - `records.py family` names memory-layout families only (records.py:178-186) [V here]. An emitter-rule change cannot be narrowed that way, so the re-mint would be the universe.
  - procedure.md:163 and root CLAUDE.md say a universe mint never runs without the operator's word.
  - So [price:mint-universe] 469 s per landing is charged only if §5 Q2 is answered yes.

| Unit                                         | Kind            | Price                                                                                                                                                                                                                                                                                                                        | Expected delta, named up front                                                                                                                                                                                                       |
| -------------------------------------------- | --------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 0: measure and fix the benches               | program only    | no row; Unit 0 banks the first receipts                                                                                                                                                                                                                                                                                      | 0 on vanilla. The hand-tuned bench gets slower by its missing key compare: unknown until measured. The only basis is an analogy from C: `memcmp` is about 20 of cfast's 127 instructions a row (REPORT §3). That is not a VS figure. |
| 1: F1 and F3                                 | records landing | [price:probe-pair] 360 + [price:landing-records] 786 + harvest mints: core.vs [price:mint-file] 234.5, plus analyzer.vs 173.9 and macros.vs 112.5 from that row's note. Subtotal **1,666.9 s**. Plus jit_wasm.vs and backend.vs mints: no row, unknown until measured. Plus 469 s only on §5 Q2                              | fold phase: up to −14% [E]. Basis: Build 2's fusion, 2,530 → 2,183 ms per 100k (STATUS:1004), on an older pair, likely overstated. Replaced by Unit 0's fusion-only measurement.                                                     |
| 2: F2, F4, F5, F6, the tuple and the scratch | kernel landing  | [price:kernel-rebuild] 1,236 + [price:probe-pair] 360 + [price:landing-records] 786 = 2,382 s for a first-time freeze. Plus mints 234.5 + 173.9 + 112.5 = 520.9, for **2,902.9 s**. Plus: jit_wasm.vs, backend.vs and kernel-port record mints, the runtime leg and the K1 census, all with no row. Plus 469 s only on §5 Q2 | fold phase marginal ≈ 55 ns a row at 1 worker and ≈ 18 at 4 [E] (the hand-tuned bench [M]), plus Unit 0's measured compare cost. Wall time = Unit 0's start-up + slurp + split + format, plus the fold.                              |

---

**Unit 0: make the target measurable and honest** (program only; no corpus change).

_Change list._ All are `.vs` bench programs, under `vs/bench/runs-2026-11-06/u0/` unless named.

1. **`bench_mmap.vs` and `bench_stream.vs`:**
   - Move the top-level `(def entries (sort (window->strings dst)))` (:290 and :280 [V here]) and its `println`s into `(defn print-out [w] …)`. This is the `bench_mmap_p.vs` diff, which ran byte-identical [M] (REPORT §3).
   - Fix the NUL names: `(recur i dst src idx 0 ntop)` becomes `(recur i dst src -1 0 ntop)` at :203 and :193 [V here]. The C-2 reviewer confirmed the fix against the `(>= cpk 0)` arm at :220-225 [V reviewer].
   - Add a **full key compare** (word by word, last word masked) to `scan-rows`' probe and to `merge-window`'s.
   - Delete the stale "no zero parameter" comment at :180.
2. **Name the compile gap's cause** with three probe programs:
   - P1: `^:redef` on `window->strings`;
   - P2: the `def` without `sort`;
   - P3: the loop in a zero-argument defn called from the `def`.

   A producer fix named before Unit 1 freezes goes on Unit 1's list (rule 22). Otherwise it waits for Unit 2.
3. **Re-create the 2026-10-25 variants** from STATUS:814-824; their sources are not in the tree.
   - `vanilla_fused_1brc.vs` (fusion plus F2);
   - `vanilla_rung_1brc.vs`;
   - `vanilla_inplace_1brc.vs`.

   Add two more:
   - **`vanilla_fuseonly_1brc.vs`:** fusion and inlining only, with `[name t]` kept. This is Unit 1's basis.
   - **`vanilla_f5_1brc.vs`:** D's emitted site written by hand on today's primitives.
     - The table sits in a `mmap/reserve!` window.
     - The key is copied with `mmap/bytes!`, so this figure is a lower bound on F5's gain.
     - **Both site spellings** are timed: a `loop` over `first`/`next`, and `reduce` with a generated step. The faster one is Unit 2's tier-1 spelling.
4. **Door microbench:**
   - constructing `(->Stats …)` against `[a b c d]`, with ns and the static instruction count per construction (the "before" figure for Unit 2);
   - reading `(.-sum s)` against `(nth v 1)`;
   - with an `^:int32` Stats. This is valid at 500k only, because `unchecked-int` wraps.
5. **The run recipe:** an A/B of `-W max-wasm-stack` against u1m's unexplained 5.3 s gap. Fix the default and best switch settings.
6. **Vanilla with `phases`** at 1k, 500k and 5M rows, on 1 and 4 workers: slurp, split, fold and format times. Start-up comes from the 1k run.
7. **A collision data file:** two station names with equal (hash, length) and different bytes, found by a Python search over the bench's hash (tooling, no JavaScript).

_Build:_ program compiles only, so there is no prices.tsv row. One compile was observed at 17.3 s [M] (`compile_mmap.log`, outside the repo). That is an observation, not a price.

_Tests:_

- bench_mmap and bench_stream: IDENTICAL at 1k, 500k and 5M on 1 and 4 workers, with 0 NUL names at 1k/4w in 3 of 3 runs.
- The collision file keeps the two stations separate.
- Every variant is IDENTICAL.

_Done-bar:_ one table, every cell measured, with each cell's log path in the table. It covers:

- vanilla: phases and start-up;
- the five variants;
- both F5 site spellings;
- the door figures;
- bench_mmap with and without the compare, at every size and worker count, as marginal ns per row.

---

**Unit 1: the fused loop and the unboxed-code rules** (records-only landing).

_Frozen change list:_

- **macros.vs:** `auto-walk-fold` (arms 1–3, with arm 1 as a generated defn; base via `(long (vs.core/rt-addr leaf))` once at loop entry).
- **analyzer.vs:** the `auto-walk-has?` shapes, the symbol-resolution check, the purity gate.
- **core.vs:**
  - LineRange `[leaf lo hi lim]` at the byte layout in §2.C;
  - `line-range?`, `rt-indexed?`, `line-range-of`, `bw-view`, `rt-text-bytes` (cold paths over existing rows).
- **jit_wasm.vs plus backend.vs twins:** F3a, b, c, d, f, h and r; `VS_RUNG=why`; ops 65–67.
- Unit 0's compile-gap producer fix, if one is named.
- **Switches** `VS_F1` and `VS_F3a` … `VS_F3r` (each set to 0 disables), so one pair measures every piece leave-one-out, as u1m did.

_Build:_

- Per-form edits in THE SESSION ([price:t-edit] 0.556 s).
- Macro and emitter rules are not on the fast loop, so the harvest mints each edited file. Prices: [price:mint-file] 234.5 s is core.vs's row; its note gives analyzer.vs 173.9 s and macros.vs 112.5 s; no row exists for jit_wasm.vs or backend.vs.
- A probe pair ([price:probe-pair] 360) runs the tests before the freeze.
- The landing ([price:landing-records] 786).
- After the landing, the re-mint follows §5 Q2.
- _The minting rules conflict._ Root CLAUDE.md's build summary says never to mint analyzer.vs, macros.vs or jit_wasm.vs. procedure.md:45-49 mints every edited file, the compiler's own files included, and CLAUDE.md says procedure.md governs. This plan follows procedure.md. That also reverses design C's L-A build line (see §2.C's table).

_Tests_ (new `.vs` deftests):

- **`rung_minmax_test`:** Long, Double and NaN operands; 1 and 3 arguments stay calls.
- **`rung_store_spill_test`:** stores whose value is not a plain local.
- **`rung_range_test`:** every unproven overflow edge still throws the numeric tower's exception; `(count (range 1e10))` is never used as a bound.
- **`rung_door_long_test`:** Long, Double, nil, BigInt and Ratio through a destructured binding in a numeric frame, with answers equal to the unguarded code.
- **`rung_scope_elide_test`:** a memory arm whose address is an allocating call keeps its scope.
- **`fold_fusion_test`:**
  - every chain shape;
  - evaluation order with a printing `g` and `F`;
  - `reduced` in a step;
  - nil, map, set, string and vector seeds;
  - a local named `map` is not rewritten.
- **`line_range_seq_test`:** LineRange against a vector of the same lines on `first`, `next`, `seq`, `seq?`, `sequential?`, `count`, `=` and `hash`; against `rt-cs-split` on the four edge cases; the three ak values. This gates arm 1 (§2.C).

Existing tests:

- the rung tests;
- `rungsem.vs` and `b2sem.vs` byte-identical;
- backend parity with UNI-GAP lines at 0.

Programs:

- vanilla IDENTICAL at 500k and 5M on 1 and 4 workers;
- `bench_mmap.vs`, and a new `bench_mmap_plain.vs` (checked arithmetic, no `bit-or 0`, no spill `let`s), IDENTICAL;
- **`line_fold_probe.vs`:** vanilla's `parse-line` / `add-row` folded over `(line-range-of text)`. This is the only way Unit 1 exercises arm 1, because F6 lands in Unit 2.

_Done-bar (measured):_

1. Vanilla 500k/1w fold ms with `VS_F1` on and off.
2. `VS_RUNG=why` on vanilla, printed and banked. For `scan-rows` it prints no RUNG-OFF and no SCOPE-OPEN.
3. `scan-rows`' loop contains 0 calls to the scope opener `leg:r.so` (static count). Its worker ms at 5M/1w is reported against Unit 0.
4. `bench_mmap_plain` worker ms ≤ 1.10× `bench_mmap`'s.
5. A static count (wasm2wat) of the `num-*` calls (`num-min`, `num-add`, `num-max`, `num-inc` and the rest) left per row in vanilla's arm-2/3 frame and in `add-row`.
6. `VS_RUNG=why` on `line_fold_probe.vs` for `<site>__line-fold`, banked. Before F4, the inlined `(= (first s) \-)` is expected to veto the frame. Each reason printed must be one that a Unit 2 pass removes (F4 window ops, F2 tuples). Any other reason is a named item added to Unit 2's frozen list.

_Expected delta:_ the fold phase drops by up to about 14% [E].

- Basis: Build 2's reduce+fn fusion, 2,530 → 2,183 ms per 100k (−13.7%, STATUS:1004), on an older pair before u1m's lazy-seq frame. It is probably overstated, because that frame already removed part of the lazy-cell cost that fusion removes.
- The hand-fused variant's −12% (STATUS:820-822) included F2, which is Unit 2 here, so it is not this unit's basis.
- Unit 0's `vanilla_fuseonly` figure replaces this estimate.
- The whole-run share comes from Unit 0's phases.
- For bench_mmap, the scope-elision gain is unmeasured. It is bounded by its 44–50 ns a row of worker time [M].

---

**Unit 2: the table, the windows, the tuple and the parallel fold** (one kernel landing). Every item is gated on the probe pair before the freeze.

> **SUPERSEDED 2026-11-06 (U2.0 item 0, rules 13 and 14):** this Unit 2 is replaced by the lane brief
> `docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md` (the transducer core merged with these pieces: F2, F4, the
> typed door, F5, F6 and the def-elision ruling ride its units U2.1–U2.4). Its change lists, build steps, tests, done bars
> and prices are the brief's; what follows is kept as the record the brief was built from. Unit 0 and Unit 1 above stand.

_Frozen change list._

Kernel sources (these need a kernel-rebuild):

| File           | Change                                                                                      |
| -------------- | ------------------------------------------------------------------------------------------- |
| sstruct.vs     | code 5                                                                                      |
| eve.vs         | T_SSTRUCT pending seal in `_slot_image`; the `_seq_root_kind` tuple answer                  |
| hamt.vs        | `hm_build_entries` and the ordered collision-bucket builder                                 |
| vec.vs         | `vec_from_slots`                                                                            |
| thread_word.vs | `ThreadUnsafe_THW_PSCR_*` (including the two stats counters), appended last, with accessors |
| tally.vs       | backstop traps on scratch addresses in `tally_hold`'s d=0 branch and in `tally_permanent`   |

Kernel ports (the WATs are re-mirrored so `dsl-port-gate` reads IDENTICAL):

- **closures.vs:** `eve_region_bind` refuses a scratch region.
- **program_runtime.vs, the tuple:** t=5 arms; tuple rows with the flags operand; per-arity shape cells; seqkind 4; and a disposition (tuple arm, or promote first) for every site of the census below.
- **program_runtime.vs, F5's runtime:**
  - `rt-long?` and the STRING_LEAF CID constant row;
  - the scratch run claim;
  - `vs.ThreadUnsafePscr/open!`, `reserve!`, `commit!`, `to-transient!`, `to-persistent!`, `finish!`, `close!`, `absorb!` and `stats`, each with the FRAME check;
  - `pscr_promote`, with the array-map order replay and the uniform/typed/vector value arms.
- **program_runtime.vs, the IR passes:**
  - `sr_root` (F2);
  - the unique-slot pass (F3e);
  - `bw_root` (F4, with WINDOW PHI, SWAR scans, the nil index and the scoped slow arm);
  - the read-only `rt-text-ascii-base`.

**The tuple census** (grep run here at `70adb1a5dd`). Before the freeze, each site's disposition is written to `vs/bench/runs-2026-11-06/u2/tuple-census.tsv`, one row per site. A site found after the freeze is a named rule-22 miss.

- **program_runtime.vs `seqkind`** (def :23336), 35 call sites: 9983, 13317, 13318, 13523, 13595, 18603, 19034, 19058, 19068, 19977, 20008, 20037, 20066, 20247, 21584, 21729, 22193, 22390, 22526, 22559, 22602, 23061, 23142, 23383, 23384, 23684, 25005, 25193, 25197, 25409, 27985, 27986, 85824, 85830, 86682.
- **`kvecp`** (def :9839), 8 call sites: 3581, 5322, 9024, 10341, 12013, 17199, 19191, 25152.
- **`k7_tag … 18` lines:** 9841, 10285, 10368, 19972, 21613, 22802, 23340, 24071.
- **The arms themselves:** `hc_kind` :13315, `wide_of` :13540, `coll_hash` :13600, `pitems` :19974, `eqv_m` :23375.
- **eve.vs `_seq_root_kind`** (def :4544) and its callers, including attest.vs:61 and :87.
- **core.vs `prog-h-pred-vec?`**, 23 lines: 6526, 6541, 6542, 6562, 6568, 6580, 7642, 9083, 9410, 10025, 10896, 11204, 11223, 13150, 13518, 13559, 13693, 13905, 13967, 14096, 15673, 17428, 17742.
- **core.vs `prog-h-pred-uvec?`**, 7 lines: 238, 6538, 6541, 6548, 6552, 6553, 6555.
- **core.vs `type-byte … 18` / `… 26`, `rt-kvec?`, `rt-vecform?`:** 276, 306, 732, 1731, 1750, 4280, 4284, 5040, 5390, 6233, 6257, 6269, 6280, 6527, 6529, 17105.

Corpus records, in the same link:

- **analyzer.vs:** the `:tag long` / `:tag double` field hints; the typed-literal arm with no coercion; the agg hook arm.
- **macros.vs:**
  - int64 in the `-leg-*` helpers;
  - `agg-walk-form` P1/P2: tier-2 inline emission, and tier-1 helper emission in **the site spelling Unit 0 measured faster**, with the var check and the `no-fuse` marks;
  - F6's S1–S4 with identity seeding, the core dispatch, the forwarding-off seed rule (§2.C), and forwarding behind `VS_F6_FWD` (off).
- **core.vs:**
  - `prog-h-tuple?`, the promotion arms, the per-shape meta constant;
  - LineRange's lo alignment and lim; `forwarded-def`;
  - **`prog-h-par-dispatch` joins every future of a batch before rethrowing the first exception.**
- **jit_wasm.vs plus backend.vs:** op 68; `int?` of a guarded parameter folds to true; `VS_F5_TRACE`.
- **Switches:** `VS_F2`, `VS_F4`, `VS_F5`, `VS_STAB_VEC`, `VS_TUPLE` (`auto` by default; `force` reruns the vector deftests with tuples), `VS_F6`, `VS_F6_FWD`.

Ledgers, in the same commit:

- eve FORMAT.md: code 5, seqkind 4, the flags at +257, the scratch run header.
- memory-model.md and rule 12: the Q1 ruling, quoted.
- L06-auto-parallel.md:60-62: superseded by Q4.

_Build:_

1. `KERNEL_KEYSTREAM=1` kernel-rebuild in a fresh directory ([price:kernel-rebuild] 1,236), then the runtime leg (no row).
2. A census of the K1 kernel: the `ks_lowered` export is present (a read; no row).
3. A probe pair ([price:probe-pair] 360) carrying Unit 2's records. The tests run on it, the census file is completed, then the change list is frozen.
4. The landing **reuses that kernel**: linkstream, link and land ([price:landing-records] 786). Total 2,382 s if the first freeze is right.
   - This is D-2.1's fix applied, and procedure.md §3 allows it. The kernel-rebuild step runs "only when a kernel source changed", and the link consumes `kernel.wasm` "as a committed input, exactly as it stands".
   - The kernel built in step 1 from the frozen sources is that input, so no second rebuild runs.
   - The cost is therefore not landing-kernel (2,022 s) plus a second rebuild.
5. Then the harvest mints, and the re-mint per §5 Q2.

Each fix to a kernel source before the freeze costs another 1,236 + 360 s. A fix to a port costs only 360 s.

_Tests_ (`.vs` deftests unless named):

- **`door_tuple_test`:**
  - `=` and hash against a vector; `vector?`; `count`; `meta`; `conj` / `assoc` / `subvec` promote; printing; destructuring;
  - a Double element gives a plain vector;
  - `Long/MAX_VALUE` and `inc` overflow throw;
  - nil and a plain vector through tuple reads;
  - a tuple made on a worker and read on main;
  - a `^long` deftype field round trip;
  - tuples as map keys and set members;
  - two threads `swap!` one atom (no lost update, balanced drops);
  - the hash of a map of tuples.

  Plus the whole vector deftest set rerun under `VS_TUPLE=force`.
- **`sra_tuple_test`:** including a drop inserted by last-use analysis.
- **`bytewin_test`:**
  - `parse-tenths` written verbatim, with 0 materialisations per row (`VS_MESH_ALLOC_TRACE`);
  - a UTF-8 leaf;
  - a stale small block;
  - `"+5"` under an elided loop, counting allocator events;
  - `subs` of a nil index throws an NPE.
- **`rung_demote_split_test`:** with a carried boxed sibling.
- **`pscr_agg_test`:**
  - **Promotion equality:**
    - promotion = generic, with equal `hash`, for n = 0, 1, 7, 8, 9, 413 and 10,000, in both the tuple and `VS_STAB_VEC` arms;
    - keys that lead with `:` or bytes 3–7;
    - 8-key insertion order with a forced duplicate fingerprint, and a 9th key (the array-map order replay);
    - `hm_check_canonical` = 0.
  - **Deopt and key fixtures:**
    - the equal-(h32, length) collision kept separate;
    - an integral Double `12.0`; a BigInt; keyword and rope keys trap identically;
    - keys of 8,191, 8,192 (with and without an escaped lead byte) and 8,193 B;
    - overflow throws the same exception and message;
    - cap reached; a `dissoc!` branch;
    - a result without `persistent!`, followed by 100 `assoc!`, a flush and `=`;
    - **deopt after 413 keys**, then 100 generic `assoc!` touching the promoted nodes, a flush, and `=` against the generic map.
  - **Store order:**
    - a permuted-operand UPD, `[(nth s 1) (nth s 0) …]`;
    - an overflowing operand inside `try`, after which the table equals its state after the previous row.
  - **Hashing:**
    - the same key with `t` alternating between 5 and 3e9 (unboxed and boxed bodies hash alike);
    - a key length that is a multiple of 8 at a block's end.
  - **Lifetime and frames:**
    - `with-redefs` of `add-row`;
    - grow, close and reopen 100 times with a flat region count;
    - `close!` after a throw;
    - an out-of-order close traps;
    - the `VS_STAB_VEC` arm at n = 10,000 with values above 4,095.
- **`fold_par_test`:**
  - S1–S4 equal the serial result;
  - a non-identity INIT; both overflow edges; Double `+` refused;
  - throws in ranges 0, 1 and W−1 surface as the serial fold's;
  - **a throw in range 0, then a second fold in the same process, which must not fail with "every mesh slot holds a task"**;
  - a nested worker and 1 thread take the original branch;
  - a namespace without `vs.thread`;
  - with `VS_F6_FWD` off, a `lines` redefined later in the unit is refused;
  - with `VS_F6_FWD=1`, a dynamic read of the forwarded def throws;
  - an empty file, 1 row, no trailing newline, `\r\n`.
- **Thread safety under vs-mesh** (`wasm-threads/tests/run.py`, Python):
  - 4 workers × 50 tasks with tables open at once, results equal to serial;
  - `@(future @(future <table fold>))` on one worker;
  - per-worker claimed regions flat after 200 tasks.
- **Gates:** `dsl-port-gate` IDENTICAL; `check-import-dag`; `check-wasm-ratchet` 0.

_Done-bar (measured on the landed pair):_

- Vanilla, with no hint, at 1k, 500k and 5M on 1 and 4 workers: all IDENTICAL, in both the `VS_TUPLE=auto` and `VS_STAB_VEC=1` arms.
- A table of wall time, phases and marginal ns per row.
- `VS_RUNG=why`: 0 RUNG-OFF in the arm-1 frame, and no `not-numeric-frame`. `VS_F5_TRACE`: tier 2 taken.
- `VS_TALLY_STATS`: 0 tally operations per row on the table path; totals reported against u1m's 13.73 M holds and 31.87 M drops.
- maxrss against 874 MiB.
- **Peak scratch** from `vs.ThreadUnsafePscr/stats` at 500k and 5M on 4 workers: 1 region claimed per worker, flat across chunks (the §2.A bound). A higher count is reported as a gap.
- **Per-construction cost:** the instruction count and ns of one `^Stats` tuple construction (one constant shape id, no var read), against Unit 0's door microbench.
- **Backstop cost:** a `tally_hold` / `tally_permanent`-heavy microbench stays within ±2% of the pre-landing pair (median of 3).
- Leave-one-out per switch.
- **Grading:** marginal ns per row, against Unit 0's hand-tuned figure **with** its key compare. A result above 2× is reported first, as a gap with its `VS_RUNG=why` reason, not as done.

_Expected delta_ [E]:

- **Fold phase.** From Unit 0's measured vanilla fold-phase marginal ns per row, down to about 55 ns per row at 1 worker and about 18 at 4 workers, plus Unit 0's measured compare cost.
  - Basis: the hand-tuned loop of the same shape ([M] `marginal.txt`).
  - The fix4 precedent also supports it: 10.70 s → 0.17 s with bytes, unboxed code and an uncounted table (perf-1brc-revive-2026-10-24.md:16-17).
- **Wall time.** Unit 0's start-up, slurp, split (still paid while `VS_F6_FWD` is off) and format phases, plus rows × the fold marginal. This applies equally to 500k/1w and to 5M/4w. No separate wall figure is claimed.
- **If `line_range_seq_test` fails in Unit 1:** F6 hands vectors, arm 1, F4 and tier 2 do not run on vanilla, and the gain falls to at most about the in-place variant's 13.5 µs per row (1,354 ms per 100k, STATUS:822). The expected delta is restated before the freeze.
- **If the arm-1 frame stays boxed:** the same 13.5 µs bound applies, with the reason in `VS_RUNG=why`'s output.

**Why two units and not one.** Unit 2's tier-2 emission targets the arm-1 frame that Unit 1 produces. Its frozen list depends on two Unit 1 measurements:

- `line_fold_probe.vs`'s `VS_RUNG=why` reasons;
- the `line_range_seq_test` result.

So Unit 2 is a separate unit, not a tweak.

**Not scheduled, named:**

- **A start-up unit.** Start-up is 174 of the hand-tuned 201 ms [M]. No design exists; it is the next thing to plan.
- **1B rows.** Program memory is imported at 2 GiB (`256 32768 :shared`, program_runtime.vs:79 [V here]), so a slurped 13 GB input cannot fit. It needs §5 Q1's answer, then an F6 seed made of ranged reads (`pread!` or MAP-RANGE into windows reserved on main).
- **R1 and R2,** and B2, B3 and B5 (§2.B).
- **The batched-flush default.** u1m's unexplained 1.9 M fewer frees must be explained first.
- **The 55 → 16 ns tail.** Its levers are scope elision (Unit 1 measures it) and instruction count: 136.7 against C's 127.3 a row, on an old builder [M] (`cachegrind-per-row.txt`).

---

## 4. Risks and correctness guards

| Risk                                                        | Guard                                                                                                                                                                                                          |
| ----------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| A scratch address becomes a value word                      | Only a boxed-Long table handle leaves a `vs.ThreadUnsafePscr` row. Backstop traps in `tally_hold` (d=0), `tally_permanent` and `eve_region_bind`. FRAME checks on every row. The combiner spec is a byte enum. |
| Scratch corrupts neighbouring regions                       | Bumps are bounded by the run TOP sits in; `close!` restores RUN/TOP/END/FRAME; a deftest checks that no byte past the old run changes.                                                                         |
| A tuple is observably not a vector                          | The census file with a disposition per site; the `VS_TUPLE=force` rerun of every vector deftest; the `VS_STAB_VEC` arm, which is always correct and becomes the default if the rerun fails.                    |
| Equal digests across tuples                                 | The pending seal; the two-thread `swap!` deftest; the hash-of-map deftest.                                                                                                                                     |
| A frame falls off unboxed code silently                     | `VS_RUNG=why` and `VS_F5_TRACE` are done-bar lines in Units 1 and 2.                                                                                                                                           |
| The two emitters diverge                                    | Backend parity with UNI-GAP 0; `dsl-port-gate` IDENTICAL.                                                                                                                                                      |
| A throw leaves a row half-written                           | All results computed before any store; reserve-then-commit; `finally close!`; the overflow and permuted-operand fixtures.                                                                                      |
| Map order or shape differs from vanilla                     | Promotion in insertion order from the log; the canonical one-pass builder; `hm_check_canonical`; the array-map order replay with its 9th-key and duplicate-fingerprint fixtures.                               |
| F6 changes results                                          | Re-chunking only under a proof or a hint; identity seeding; INIT once; ordered joins; the throw-position deftests.                                                                                             |
| A throw strands mesh slots                                  | `prog-h-par-dispatch` joins all futures before rethrowing; the second-fold deftest.                                                                                                                            |
| LineRange is not a faithful seq                             | `line_range_seq_test` gates arm 1 and the hand-off; the worker-built vector is the fallback.                                                                                                                   |
| Unboxed and boxed bodies hash a key differently             | The alternating 5 / 3e9 fixture.                                                                                                                                                                               |
| A redefined step function                                   | The var identity check; refusal for dynamic or redefined names.                                                                                                                                                |
| A key outlives its source, or is keyed by content           | Keys are copied into the key record chain (+4 names the copy); long keys deopt at the door and at reserve.                                                                                                     |
| Real 1BRC data is UTF-8                                     | The per-index rule keeps index-of, subs and parse-long windows; ASCII-only operations fall back; a UTF-8 test file.                                                                                            |
| Scope elision drops a scope that logged a real allocation   | F3a is strict; the allocating-address deftest; the explicit scope pair on F4's slow arm.                                                                                                                       |
| Code growth (u1m: 6.6 → 19.4 MB with wasmtime inlining)     | Arm 1 only for eligible seeds; template and site caps unchanged.                                                                                                                                               |
| Scratch memory kept for the run                             | Chained runs are reused; peak regions per worker is a done-bar line with a stated bound.                                                                                                                       |
| Adversarial keys                                            | Linear probing degrades to O(n) a row; the full compare keeps the answers correct.                                                                                                                             |
| The port from a branch design C counts 2,114 commits behind | Per form, with its known backend token fix.                                                                                                                                                                    |
| Noisy baselines (an unexplained 5.3 s gap)                  | Unit 0 fixes the recipe before any delta is credited.                                                                                                                                                          |
| The honest target is slower than 2026-11-05's figure        | The hand-tuned bench gains its key compare in Unit 0, and every later grade uses that figure.                                                                                                                  |
| JavaScript creep (rule 16)                                  | Every piece is `.vs` or wasm DSL. Python only in tooling. No `__vs_*` bridge, no `-js` seam. `check-wasm-ratchet` stays at 0.                                                                                  |

---

## 5. Open questions for the operator

**Checked against the rulings first.** These are answered by standing rulings or rules, and the answers are applied, not asked:

| Question                                    | Answered by                                                                                                 |
| ------------------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| Where the table lives                       | Q1 (the persistent scratch)                                                                                 |
| Whether a hint may coerce                   | No: Q2's standard hints do not change answers                                                               |
| Typed literal vectors and `^{:combiner}`    | Q2                                                                                                          |
| Which value shape an unhinted program gets  | Q1 ("already in the eve shape"): uniform tuples, with the vector arm as the reported gap                    |
| Porting the fold emitter                    | Q4                                                                                                          |
| Priority                                    | Q3, plus rule 18's scoreboard                                                                               |
| Handing a worker's scratch to main at join  | Rule 12(a), "never shared": promote first. The measured hand-tuned merge is 0 ms [M], so the cost is small. |
| Whether numeric fields count as eve shape   | Q1 + Q2: the tuple body                                                                                     |
| Whether writing ctrl bytes is zeroing       | No. memory-model.md:242-248: it is the builder initialising the field it reads.                             |
| Whether to return runs to the free list     | Rule 12(d): keep them                                                                                       |
| R2                                          | Off the path by its measured cost; named                                                                    |
| Where F2 and F4 live                        | The kernel                                                                                                  |
| Porting THE BAILOUT                         | Not needed                                                                                                  |
| The start-up gap                            | Work, named in §3                                                                                           |
| Recording the Q1 reading in rule 12         | A ledger move in Unit 2's commit (rules 13 and 14)                                                          |
| Minting the compiler's own files at harvest | procedure.md:45-49, which CLAUDE.md says governs                                                            |

**Two questions remain.** No ruling covers either.

1. **May the compiler change what a single-use top-level def holds?**
   - In vanilla, `(def lines (str/split-lines text))` (vanilla_1brc.vs:55) is read once, by the fold. F6 would skip building it and leave `lines` as a value that throws, by name, on any dynamic read.
   - For inputs larger than memory, `(def text (slurp file))` would likewise become per-worker ranged reads of the file.
   - **What depends on the answer:** removing main's serial split (its size comes from Unit 0's phases), and any run at 1B rows (the 2 GiB ceiling).
   - **Recommendation:** yes, for whole-file `vs compile` of static program units, with records edges and the loud named throw.
   - **Until answered:** `VS_F6_FWD` ships off. F6 reads `text`'s leaf while `lines` is still built, so main still splits.

2. **May a universe re-mint follow a landing whose emitter rules changed?**
   - procedure.md:67-70 requires re-minting "the universe when that is not known". `records.py family` names memory-layout families only (records.py:178-186), and an emitter-rule change is not one.
   - procedure.md:163 and root CLAUDE.md say a universe mint never runs without the operator's word.
   - **What depends on the answer:** whether `records.py check` reads clean after Units 1 and 2 without leaving records that a different pair emitted.
   - **Recommendation:** yes, one [price:mint-universe] 469 s re-mint after each of the two landings.
   - **Until answered:** the harvest mints only the edited files, and `records.py check` decides whether the tree reads clean.
