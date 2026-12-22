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
| **The per-thread arena for non-escaping temporaries** | John 2026-11-24 3:16 PM ET, the zero-heap project: "We can allow it under this project — the arena must be built according to these semantics. Fully thread local unless made thread safe explicitly." (`specs/fold-fix/zeroheap/PROGRESS-zh.md:127`). **Widened 2026-12-06 7:13 PM ET**: a per-thread data stack for temporaries ESC proves local, freed at scope close; anything that escapes keeps the counted path (`wave8-perf/PLAN.md:35`; `perf-research/GEOMEAN-LEVERS.md:186`) | **never built** (no arena or data stack in the kernel or the emitter, grep). Its design is written (`PROGRESS-zh.md:361-426`). The ruling never reached `memory-model.md`. The 12-11 type-system plan (§7 :415, §9.1 :446) and U3 (:1125) still call it forbidden |
| **Persistent scratch** (eve-shaped throwaway memory, copied in on escape) | John 2026-11-05 Q1 (`bench/runs-2026-11-05/fastpath/RULINGS-2026-11-05.md`) | built only as the F5 stats table (`vs.ThreadUnsafePscr`) |
| **Per-thread memos** | 2026-10-29 Q3: "cool with memoing stuff in threads to push perf up" | per-thread EH1 memos; EH1 also holds the owned-page directories (`alloc.vs:453`) |
| **"We want C level speed"**, **"every trick in the book"** | 2026-11-05 Q3, Q4 | the standing priority |
| **Full unboxing for all types; zero boxing for numbers** | 2026-11-30 10:40 and 11:32 AM ET | type-system units U1, U2 and N in progress |
| **A whole-program type system that allocates only at the sink** | 2026-12-11 (`type-system/PLAN.md` §0) | units U1–U8 in progress; ownership as Perceus is recommended and **not decided** (§9.1) |
| **In-place assoc for a sole holder** | APPROVED 2026-12-02 | built as a compile-time transient rewrite for loop accumulators (P9, `analyzer.vs:15390`). A runtime reuse of a block with one holder (audit rank 4: an exact count plus Lean's thread-mode bit) is **not built** |
| raw long past a run-time guard (P2); a def's value read without a hold (T8) | APPROVED 2026-12-02 | per OPTIMIZATION-IMPL-PLAN's order |

## 3. Proposed, unruled and unbuilt, aimed at the write itself

- the write-clock gate (`scaling-solutions-design.md` §4.4);
- the audit's rank 4: counts without atomics while a block has one thread (Lean), and in-place reuse at count 1 (`model-migration-audit-2026-10-29.md` §3.2);
- the audit's rank 11: reclaim at the write, without the two-epoch wait, where no reader can exist;
- T3 (descriptor derived once, the scope log) and T6 (one straight-line allocate and free): GEOMEAN-LEVERS §4.1, with no owner.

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
