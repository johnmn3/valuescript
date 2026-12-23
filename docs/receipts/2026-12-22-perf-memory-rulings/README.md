# What the year of perf, escape, allocation and memory work decided — read before proposing any of it again

Written 2026-12-22 (ET) after John asked why a `reset!` of a fresh `[i i]` costs ×100 the JVM, and then: "we've actually
had this conversation many more times than that … understand the approvals that have potentially already been given".
Read this before proposing a lever for allocation, escape, the atom write, the tally or boxing. Every row cites where
the ruling or the measurement lives.

**Corpus read:** atom.broker `docs/` (925 files, 250,750 lines); valuescript `docs/` (221 files, 52,258 lines); the trees
valuescript deleted on 2026-12-04 (`specs/ bench/ lanes/ spike/` at `ebbdac9e7`, 1,651 files, 164,019 lines); and
atom.broker before the 2026-11-17 split (`5e57ec6d83`, its `vs/` tree). The attributed quotes were indexed by grep
(794 lines, 163 distinct quotes), then each ruling bearing on this subject was read at its source.

## 1. Why a stored (escaping) value costs what it does: the causes are known and ruled

On 2026-12-22, this box and this pair, n = 100,000: a `reset!` of a value that already exists costs 365 ns. A `reset!`
of a fresh `[i i]` costs 1,646 ns, of `{:a i :b i}` 2,137 ns, and of `(R. i 2)` 1,296 ns. A `vreset!` of a fresh
`[i i]` costs 1,986 ns.

| cause | size | where it was found | what was ruled |
|---|---|---|---|
| a persistent vector is a 401-B root (allocated as a 576-B class-7 block) plus a leaf, with a 256-B ExtCID header and 64-B child slots; a number at or above 65,536 is a block of its own | `vec.vs:76-77`; `extcid-v3-format.md` §2.4 C, D, J | 1BRC vanilla 2026-10-25 §5.1 ("a two-element literal is a 785-B root and a leaf"; the slots were 256 B then); model-migration audit rank 1 (2026-10-29) | **The persistent type keeps its layout** (John 2026-11-30 11:42 AM ET, `wave8-perf/PLAN.md` §0.1, "That's the point of the 3 types"): intermediates are FLAT values, reads are VIEWS, in flight a value is locals; nothing changes a stored byte of a persistent value. The compact RAM node (U5.5, designed 2026-10-30) is therefore not the route for persistent values |
| every reference type is an atom: a `vreset!` runs the atom's write | `program_runtime.vs` `kreset` | GEOMEAN-LEVERS P8 | **D5-62, 2026-10-31 12:24 ET** (`model-migration-act5-COORDINATOR.md:75`): "Just ephemeral atoms, hanging off the runtime atom domain … All mutations over those things are controlled by our singular atom/swap abstraction." A plain-write `vswap!` was DROPPED on that ruling |
| the write takes a hold, a CAS under WIP, an epoch advance, a drop and a gated flush; the old value goes through the count, the zero queue and the free | `kwrite` / `aretire` | `memory-model.md` §THE TALLY | **THE TALLY, 2026-10-20**: "you have to tally it". It reversed D2 of 2026-10-18 ("no counters as a mechanism", `eve-migration/DECISIONS.md:46`) |
| a shared 64-bit write-window clock bumped atomically on every write (`store_bump`) | `program_runtime.vs:21638` | `scaling-solutions-design.md` §2.5, §4.4 | none needed — it is a design ("an open-windows gate in front of `store_bump`"), **never built** |
| the per-epoch key draw | `eek_issue` | b1 PLANS (2026-11-05) | **skipped by default since 2026-11-13** (W2b, `VS_EEK`; `specs/fold-fix/handoff/IMPL-LEDGER.md:42`). The two counter adds and the ring check remain |
| the flush at every toss | `tally.vs` | GEOMEAN-LEVERS T3 | **batched by default since 2026-11-13** (W2b; OPTIMIZATION-IMPL-PLAN §1 corrects GEOMEAN-LEVERS) |
| sealing (a SHA per block) at construction | `eve.vs` `seal_block` | 1BRC vanilla U1 (SHA 26.2 % → 2.4 %) | **seal at the crossing, APPROVED 2026-12-02**, P5 landed by John's 2026-12-06 7:13 PM ET "land it" (`wave8-perf/P5-seal.md` §8); kwrite's PENDING WRITE (2026-12-08) |

## 2. Approved and not built

| approval | words and source | state on main (2026-12-22) |
|---|---|---|
| **The per-thread arena for non-escaping temporaries** | John 2026-11-24 3:16 PM ET, the zero-heap project: "We can allow it under this project — the arena must be built according to these semantics. Fully thread local unless made thread safe explicitly." (`specs/fold-fix/zeroheap/PROGRESS-zh.md:127`). **Widened 2026-12-06 7:13 PM ET**: a per-thread data stack for temporaries ESC proves local, freed at scope close; anything that escapes keeps the counted path (`wave8-perf/PLAN.md:35`; `perf-research/GEOMEAN-LEVERS.md:186`) | **not on main** (no arena or data stack in main's kernel or emitter, grep). CORRECTED the same day: this row said "never built". The kernel half and its rows were WRITTEN on 2026-12-06 on branch `disp-1207/a-p4-local` (24a9824c41 the region, e6ab4753ad the rows and their test, c7d552a658 `P4-scopes.md`), and were never built into a pair or landed; main cites `P4-scopes.md` without holding it. §6 A carries them. The design is also at `PROGRESS-zh.md:361-426`. The ruling never reached `memory-model.md`. The 12-11 type-system plan (§7 :415, §9.1 :446) and U3 (:1125) still call it forbidden |
| **Persistent scratch** (eve-shaped throwaway memory, copied in on escape) | John 2026-11-05 Q1 (`bench/runs-2026-11-05/fastpath/RULINGS-2026-11-05.md`) | built only as the F5 stats table (`vs.ThreadUnsafePscr`) |
| **Per-thread memos** | 2026-10-29 Q3: "cool with memoing stuff in threads to push perf up" | per-thread EH1 memos; EH1 also holds the owned-page directories (`alloc.vs:453`) |
| **"We want C level speed"**, **"every trick in the book"** | 2026-11-05 Q3, Q4 | the standing priority |
| **Full unboxing for all types; zero boxing for numbers** | 2026-11-30 10:40 and 11:32 AM ET | type-system units U1, U2 and N in progress |
| **A whole-program type system that allocates only at the sink** | 2026-12-11 (`type-system/PLAN.md` §0) | units U1–U8 in progress; ownership as Perceus is recommended and **not decided** (§9.1) |
| **In-place assoc for a sole holder** | APPROVED 2026-12-02 | built as a compile-time transient rewrite for loop accumulators (P9, `analyzer.vs:15390`). A straight-line chain of assocs is built the same way (12-23, §7 B). A runtime reuse of a block with one holder (audit rank 4: an exact count plus Lean's thread-mode bit) is **ruled out** (12-23, §6) |
| raw long past a run-time guard (P2); a def's value read without a hold (T8) | APPROVED 2026-12-02 (`OPTIMIZATION-IMPL-PLAN.md:23-24`) | CORRECTED the same day. **T8 is built**: a replaced root is permanent (`vars.vs:307`), a var's value is read as one word with no pin and no keep (`vars.vs:536`), a core fn's value answers from the fn-value memo (`program_runtime.vs:28965`, `:91370`), and the loop hoist is the analyzer's h8. **P2 is half built**: its protocol call-site cache is in (`rt-ptc-*`, `vars.vs:560`); the raw long argument and result past a run-time guard is not |

## 3. Proposed, unruled and unbuilt, aimed at the write itself

- the write-clock gate (`scaling-solutions-design.md` §4.4);
- the audit's rank 4: counts without atomics while a block has one thread (Lean), and in-place reuse at count 1 (`model-migration-audit-2026-10-29.md` §3.2);
- the audit's rank 11: reclaim at the write, without the two-epoch wait, where no reader can exist;
- ~~T3 and T6: GEOMEAN-LEVERS §4.1, with no owner.~~ CORRECTED the same day: **T3 is built** (2026-12-03; `tally.vs` carries it at each entry point: `tl_hold_dn`, `tally_store`'s DERIVE ONCE, `tl_keep_run_d`, the close's `vd`/`vn`, the drain's NOTHING PENDED), on the stability rule stated at `tally.vs:563`. **T6 is built in part** (2026-12-09, the notes dated so in `alloc.vs`: the queue test, the free dispatch's page, the EH1 lists and the page accessors written inline). A block's log note and its descriptor reset (`tl_log_note`, `tl_forget`) are still a call each.

## 4. Built in the same arc (so it is not proposed again)

- ESC, the form's escape and destination analysis, 2026-12-06 (`analyzer.vs:6497`). A frame-local atom becomes locals:
  atom_counter 966.9 → 1.5 ms. The 46 museum probes that hold no atom are unchanged (geomean ×0.997;
  `receipts/esc-runtime-2026-12-08.txt`).
- ZH, ownership of a linear loop or reduce accumulator → a transient (2026-11-24). P9 extends it to a seed taken from a
  local.
- The in-frame view and the view in flight (a literal or record that is only read is never built); the counted range.
- Thread-owned pages (`scaling-solutions-design.md` §4.3; `alloc.vs` PHV2_OWNER, the EH1 directories).
- The write path's CAS scratch (rule 12's per-thread scratch, 2026-11-23): five 64-B blocks a write → none.
- K1 INLINE, the keystream test inlined (2026-10-30, Act 5 BUILD 1).
- Transients fixed rather than a nursery: "Let's fix the transients and go with that for local state." (2026-10-18,
  `L22-eve-kernel.md` §11).

## 5. What this means for the stored rows

The stored rows measure the one case every built lever leaves alone: a value written to an atom other code holds.
ESC, ZH, P9 and the views remove values that do not escape. For a value that escapes, the open levers are:

- the write's own cost (§3);
- for its intermediates, the arena John approved twice (§2), which has never been built.

The persistent layout is ruled to stay, so a stored `[i i]` remains a headed root, a leaf and two boxes.

## 6. The direction of 2026-12-22

John, 2026-12-22, relayed in the perf lane's order: every item below is to be finished, and where an item had no ruling
this direction is the ruling. One condition came with it: **an item that needs a guarantee of `memory-model.md` or
`semantics.md` changed stops, and goes to John first.**

| item | ruling | state |
|---|---|---|
| A. The per-thread arena for non-escaping temporaries | stands (11-24, 12-06) | built, measured (§7), landed 12-23 (landing #22, pair `779e4339841e6054`) |
| B. In-place reuse of a sole-holder block at run time | **narrowed 12-23**: only where the compiler proves a single-owner assoc chain | built (§7), measured, landed 12-23 (landing #22, pair `779e4339841e6054`) |
| C. Persistent scratch beyond the stats table | stands (11-05) | built, measured (§7), landed 12-23 (landing #22, pair `779e4339841e6054`) |
| D. P2, T8 | stand (12-02) | T8 built; P2's raw half is the type lane's Unit 2 (§7) |
| E1. The write-clock gate | **ruled by this direction** | built, measured (§7), landed 12-23 (landing #22, pair `779e4339841e6054`); the per-epoch key's shared counters with it (12-23) |
| E2. Counts without atomics while a block has one thread | **dropped 12-23** | not built |
| E3. Reclaim at the write where no reader can exist | **dropped 12-23** | not built |
| E4. T3, T6 | **ruled by this direction** | T3 built, T6 in part (§3) |

**The ruling of 2026-12-23.** B, E2 and E3 stopped at that condition, and John answered, relayed in the perf lane's order:
"Agreed: keep all three guarantees. E2 and E3 are dropped. B proceeds only where the compiler can prove a single-owner
assoc chain." So a count of 1 is never read as proof of one reference, counts stay atomic, and the two-epoch wait
stays. Do not propose E2 or E3 again without a new ruling.

**Why the three stopped.** Each, as first framed, needs a sentence of `memory-model.md` to change:

- **B.** "The count is exactly 1" does not say one reference exists. A form's intermediates live by their scope's log,
  not by a count (`memory-model.md` §THE TALLY: "A let opens none … its temporaries are logged by the enclosing" scope),
  so a `let` name or a call's argument can name a block and add nothing to its count. Nor does a value inside a container
  no holder has taken yet, or a pinned reader. A block at count 1 can be written in place under any of the three.
- **E2.** "Counts and counted bits … update atomically." A plain count is safe only while no second thread can reach the
  block. Marking everything reachable at the moment a value is published is a walk of the value, which "no scan" rules out.
- **E3.** "Entries stamped below the minimum pinned epoch − 2 are freed." Freeing at the write drops that wait. A default
  `vs run` starts worker threads, so "no reader can exist" is not something the process can assume.

## 7. The levers' measurements

**State, 2026-12-23, ET:** a second pair carries A, C and E1 with the first pair's fault fixed (sha256
`4a3573d712377996…`, a probe, **not landed**). It meets A's bar. The first pair (`c96fffa6ac170d1f…`) did not, and why is
below.

Before, on the shipped pair (sha256 `3c962a81719309be…`, native mesh engine,
4-core Linux box, n = 10,000; allocations are `rt-kstat-at` row 11). The box is shared with nothing else, but these are
single runs, so read the allocation counts as exact and the times as rough:

| row | allocations, ns an op: numbers below 10,000 | numbers from 1,000,000 |
| --- | --- | --- |
| `(reset! a (+ i o))` | 0 · 247 | 1 · 645 |
| `(reset! a [(+ i o) (+ i o)])` | 2 · 1,691 | 4 · 2,087 |
| `(reset! a {:a (+ i o) :b (+ i o)})` | 6 · 3,320 | 8 · 3,770 |
| `(reset! a (R. (+ i o) 2))` | 2 · 1,244 | 3 · 1,399 |

**Commits.** E1 is `90e0ceb230`. A and C are both in `e41e5a8972`, whose message names only A: C is the data-stack
kernel (`thread_word.vs`, `kernel.vs`, `eve.vs`), the key's leaf (`dskey` in `program_runtime.vs`) and the two scratch
uses in `hamt.vs`; A is the rest.

### E1. The window gate

Before: every store does one atomic add on the clock. In a `perf` profile of the four rows the clock's functions are at
most 5.5 % of the long row and 0.5–1.1 % of the others, so that is the most the gate can take off one thread.
After: on one thread no row moves by more than the runs' spread, with the gate on or off (`VS_U1_OFF=wingate`). On more
than one thread it is small. Each thread storing into an atom of its own, 1,000,000 stores a thread, medians of 10:

| threads | shipped | shipped again | second pair | its gate off |
| --- | --- | --- | --- | --- |
| 1 | 395 ns | 407 ns | 393 ns | 442 ns |
| 2 | 700 ns | 637 ns | 656 ns | 713 ns |
| 3 | 1,100 ns | 1,095 ns | 1,051 ns | 1,139 ns |

**What still makes stores to separate atoms slow each other.** The hottest function of the three-thread run (13 % of its
samples) is `eek_issue`, the per-epoch key. Its draw is skipped by default (W2b), but every store still adds one to two
counters every thread shares (cells 904 and 920, read by `tally_knobs` alone). Counting per thread, or not at all when the
draw is skipped, changes no guarantee.

**Built 2026-12-23** (John, the same day: "Include the eek_issue stats-counter fix in the landing build — it changes no
guarantee"). The two adds are made while the run has one thread and not after a second one starts (cell 928,
`TALLY_MT_OFF`). The epoch, the ring's checks and its drain are untouched, and nothing but `tally_knobs` read either count.
Measured before building, by editing the translated C of the second pair's benchmark, 1,000,000 stores a thread, medians of
14, the variants in turn (the box read slower that day than in the table above):

| threads | as it was | the two adds gone | the epoch's cell moved to a line of its own | both |
| --- | --- | --- | --- | --- |
| 1 | 285 ns | 292 ns | 298 ns | 319 ns |
| 2 | 983 ns | 1,031 ns | 954 ns | 903 ns |
| 3 | 1,400 ns | 1,248 ns | 1,201 ns | 1,244 ns |

**It does not remove the slowdown.** At three threads the fix is worth 11 %; at one and two it is inside the spread. What is
left is the store's own shared state: every won store advances the one epoch and pins a slot of the one ring. The epoch
also shares its cache line with the keystream switch, which every load of a boxed number reads; moving it gained nothing
over the counters alone, so it was left where it is. Counting only while the tally's statistics are armed (cell 800) was tried and gained
nothing: that cell shares a line with the zero queue's length.

### A. The data stack

Before: `{:a i :b i}`, whose items are locals, takes 2 allocations; the same literal with computed items takes 6, because
the compiler then builds it from a vector of its items. Two things are built: a narrow literal's computed items go
straight to the one-call row in a frame with scopes, which needs no arena, and a wider literal's items go to the data
stack.

After, 100,000 a row, medians of 4, the two pairs in turn:

| row | numbers below 10,000 | numbers from 1,000,000 |
| --- | --- | --- |
| `(reset! a {:a (+ i o) :b (+ i o)})` | 5,011 → **3,086 ns**, 6 → 2 allocations | 5,610 → **3,490 ns**, 8 → 4 |
| `(reset! a [(+ i o) (+ i o)])` | 2,715 → 2,505 ns, 2 → 2 | 3,108 → 2,857 ns, 4 → 4 |
| `(reset! a (R. (+ i o) 2))` | ×1.01, 2 → 2 | ×0.98, 3 → 3 |

The map's gain is the one-call row, not the stack: `VS_U1_OFF=dstack` leaves it. What a stored row still allocates is the
value itself, which escapes, so no arena may hold it. Hits and misses are counted (a literal-heavy probe: 941 hits, 0
misses).

**The museum, 49 probes: no regression.** Outputs are equal on all 49; allocations fall 37.82 M → 35.69 M. One build of each
pair read ×1.011, with 5–10 % lost on several sequence-heavy probes, where the shipped pair against itself read
×0.995. Counted by callgrind, four of the slower probes run within 1.2 % either way of the same instructions an iteration,
so the extra time was not extra work. Each pair was then linked three times from the same objects with its hot functions in
three shuffled orders, and the museum run twice over all six modules: geomean **×0.972** (minima ×0.970; the 42 probes over 5 ms
×0.979), worst probe over 5 ms ×1.031. A single link's museum time therefore carries a few percent that is only code placement.

### B. The assoc chain

`(assoc (assoc m k1 v1) k2 v2)`, `(-> m (assoc k1 v1) (assoc k2 v2))` and `(assoc m k1 v1 k2 v2)` built one map a write. The
answers between the writes have no name, so nothing else can hold them; that is the whole proof, and it is the form's
(`analyzer.vs` ac-\*). The chain now writes one transient and seals it once (`core.vs` prog-h-ac-\*; `memory-model.md` §THE
ASSOC CHAIN). `m` is never written, an inner answer that is bound to a name is left as it was, and no count is read.

Measured on the shipped pair with the expansion written by hand, 20,000 a row, one run (`l` is the chain, `p` the calls as
they were); every answer, its print order, its metadata and its identity when nothing changes are the same:

| entries in `m` | 2 writes, p → l | 3 writes | 6 writes |
| --- | --- | --- | --- |
| 0 | 7,122 → 5,312 ns, 13.8 → 8.0 allocations | 8,183 → 7,084 ns, 19 → 11 | 17,783 → 14,412 ns, 38 → 21 |
| 2 | 5,986 → 4,337 ns, 15 → 6 | 9,383 → 6,022 ns, 21 → 9 | 18,950 → 13,120 ns, 40 → 19 |
| 8 | 6,931 → 5,016 ns, 15 → 6 | 10,665 → 7,431 ns, 21 → 9 | 22,906 → 16,412 ns, 42 → 20 |
| 32 | 10,937 → 8,716 ns, 17 → 8 | 15,434 → 12,013 ns, 23 → 11 | 32,544 → 21,676 ns, 44 → 21 |
| 400 | 16,315 → 16,296 ns, 18 → 9 | 19,534 → 16,605 ns, 25 → 12 | 38,774 → 25,076 ns, 47 → 22 |

### C. The key's leaf

Before, read from the code: the rows that need a key's canonical leaf claim it from the allocator and free it in the
same call. After, `(:a m)` and `(nth v i)` read 60.2 → 64.5 ns and 32.6 → 33.4 ns (the first pair: 144 and 101), and no row shows a
gain that is C's alone.

### D. P2 and T8

T8 is on main. P2's call-site cache is on main; its raw half (a raw long past a run-time guard) is the type lane's Unit 2
(`docs/type-system/U2-unboxing.md` §2.2 (d)), which found that an inline protocol method is an anonymous fn with no
typed entry to call. It is not built here, so as not to build it twice.

### The tests on the second pair

The 188 test files that touch atoms, maps, vectors, keys, transients, records, scopes, memory or pages were run: 177 pass
and 11 do not. **All 11 give the same verdict, with the same counts, on the shipped pair**, so the pair adds no failure. The
assertion texts were not compared, and the whole suite was not run.

| file | both pairs |
| --- | --- |
| `retire_stride`, `scope_per_form`, `pins_cb91_scratch`, `pkt_a6b_charset_url`, `record_proof_slab` | 1 check fails in each |
| `retire_parity` | runs past its 60 s |
| `fin_u5_records` | traps |
| `tl_01b_blob_roundtrip` | traps in `flen` |
| `shape_map`, `shape_vector` | throw `count not supported on this type: Bin` |
| `eve_net_atom_iatom` | 14 of 26 checks fail |

Eleven of the 188 ran past the runner's 600 s compile bound with four files at a time on this box, and were run again with
a longer one. The compile is as slow on the shipped pair: `tl_01d` compiled and ran in
1,904 s on the shipped pair and 2,262 s on the second. A full disk also leaves a module marked as one that cannot be built
(`<key>.failed`), and later launches refuse it until `VS_AOT_RETRY=1`; seen here once, not fixed.

### The first pair, and why it is not the one to land

Native mesh engine, the same box, both pairs' kept modules run in turn. `test/vs/dstack_test.vs` and
`test/vs/win_gate_test.vs` pass on it.

- **Stored rows** (100,000 a row, medians of 4): `{:a (+ i o) :b (+ i o)}` 4,380 → 2,723 ns and 4,836 → 3,072 ns from
  1,000,000, its allocations 6 → 2 and 8 → 4. The other stored rows keep their allocations and move within the runs'
  spread. But `(:b m)` 47.1 → 115 ns, and `(nth v i)` 27.9 → 78.8 ns.
- **Museum** (49 probes, medians of 3): output equal on all 49, allocations 37.82 M → 35.69 M, time geomean **1.053**: a
  regression.
- **Cause.** The data stack's region was put in the allocator's foreign-region record. The record's first mark makes its
  list region, and from then on every hold and release asks the record, and `$vnth_fast` and `$slot_fast` (the reads of
  `nth` and `get` in place) answer nothing. `VS_U1_OFF=dstack` does not show it: the region is claimed before the
  switch is read.
- **Fix.** The region is no longer recorded (`thread_word.vs`, which names each reader and why it answers the same). The two
  reads now ask about the one region they are about to read, so a region freed anywhere no longer closes them.
- **The gate, checked with its switch.** Through `rt-win-fresh?`, a store outside a window leaves the clock alone and one
  inside it does not; with `VS_U1_OFF=wingate` every store advances it.
