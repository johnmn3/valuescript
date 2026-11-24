# Fold lane — handoff to the coordinator (2026-11-24)

Branch `claude/gracious-babbage-0odvl3`. Lane: "finish auto-par-fuse on VSv2" (the 1BRC recogniser deleted, the
general fold path made fast) plus F2's fix (primitive arrays hold raw values). Every figure below was measured on
this box on v500k (`fe8c15df`, 500,000 rows, 6,851,896 bytes, 407 stations), chunk 20,000, `vs mesh`, load 1.0–2.2
unless a row says otherwise; every run's answer hash is `be977f024144`, cfast's. The running record, with every
command and every mistake, is `LOG.md` beside this file.

## 1. What the branch tip is

The tip's sources are the last state a probe pair PROVED (pair R1c), not the last thing written:

- `src/vs/analyzer.vs`, `macros.vs`, `kernel/wasm/program_runtime.vs` are `991636ec9e`'s; `core.vs` is the same but
  for a six-line note at `prog-h-fold-line-chunks`.
- Three later changes were built or written and are NOT in the tip. They sit in `handoff/` as patches with their
  tests, and their commits stay in history (§4).
- Records: F2's fix is banked (`8313c9c719`); the fold lane's (analyzer, core, macros) are banked with §2's commit.
  `records.py check` reads stale 0 on the tip.

A pair linked from this branch needs the kernel leg rebuilt (`KERNEL_KEYSTREAM=1 scripts/kernel-rebuild`; the shipped
kernel lacks `hm_cur_init`), swapped in for the link only. The probe worktree's rebuilt leg is K1 `6cc7602c7d4de711`.

## 2. The tip re-proved (pair H), and its records

A rebuild from exactly the tip's sources (probe worktree commit 474b5f17a7 = the tip's `src/`), 2026-11-24
12:19–12:39 PM ET: harvest of analyzer.vs, core.vs, macros.vs 524 s, 0 E rows, stale 0 · byform-link 314 s ·
byform-land 144 s.

- Builder `cdacfd502aad9537`, core `9de0605374856676` — **byte for byte pair R1c's**. The tip reproduces the pair
  that was measured this morning.
- SPEED-GATE 4.63 s against CP18's 5.43 s: **0.85** (tolerance 1.034).
- vanilla_main, v500k, load 1.2: fold-ms **594 · 643 · 602 · 617** at 4 workers, **934** at 1; answers = cfast's.
- Tests on the pair: `fold_site`, `linear_accumulator`, `line_chunk`, `pscr_agg`, `raw_array`, `door_tuple` pass.
  **`byte_row_test` hits the 60 s wall** (63 s, no assertion read) — on the tip, so it is this lane's own and not
  the patches': since ef6a635bba the byte loop is generated wherever its tests hold (CP18 generated it only under
  `VS_BYTEROW=1`), and compiling it takes about a minute (§5). Run with `VS_TEST_TIMEOUT=600` on the same pair it
  PASSES (`VS-TEST: files=1 pass=1 fail=0 walled=0`, ~75 s): its assertions hold and only the wall is missed. I
  have not raised the test's own limit — that would hide the compile time, which is the defect.
- **Records banked in the commit that carries this section:** the worktree's `records/` mirrored into the branch
  (985 files changed, 453 added, 1,466 removed — vs.analyzer, vs.core, vs.macros and the stamps that name them).
  `python3 toolchain/records.py check records`: `definitions 15294 · stale 0 · doubled 0`. `bb lint`: rc 0.
  The kernel leg is NOT in the branch (§1): `kernel.wasm` stays the shipped one.

## 3. Scoreboard

Fold-ms of one computation in four spellings (`specs/fold-fix/probes/vanilla_main.vs`, `probes/gen/twin_*.vs`).
`4w` = three runs at 4 workers, `1w` = one run at 1.

| pair (builder · tree)                           | vanilla_main 4w       | 1w    | twin_rename 4w        | twin_let 4w     | twin_parse 4w            |
| ----------------------------------------------- | --------------------- | ----- | --------------------- | --------------- | ------------------------ |
| CP18, shipped (`a1e26109`) — the recogniser     | 16–19                 |       | 18                    | 3,910–4,359     | 14,340–17,922            |
| R1b (`d3a2aa40` · 70fe596fb4) — recogniser gone | 1,649 · 1,788 · 1,572 | 1,850 | 1,816 · 1,745 · 1,639 | 665 · 720 · 618 | 16,433 · 14,112 · 16,772 |
| **R1c (`cdacfd50` · 991636ec9e) — the tip**     | 585 · 609 · 637 · 555 | 1,072 | not run               | not run         | not run                  |
| R1d (`260b9634` · 14b2d1d6c3) — patches 1 + 2   | 1,334 · 1,386 · 1,371 | 1,475 | 1,396 · 1,379 · 1,370 | 243 · 284 · 278 | 13,000 · 14,739 · 14,313 |

JVM Clojure 1.12.0, cold, the same four programs: 468 · 554 · 701 · 538 ms. R1d's tree `14b2d1d6c3` is a local
commit of the probe worktree (749a23348a's analyzer.vs and macros.vs over R1c's core.vs); it is not on the branch.

Read plainly: with the recogniser gone the vanilla program is 30–35 times slower than the recogniser was and still
slower than a cold JVM. The assignment's bars 2 ("within reach of 20–29 ms") and 3 (reworded twins at the same
speed) are NOT met. twin_parse — rows and stats as maps, a char loop for the number — gets none of the machinery
and takes 13–16 s on every pair.

## 4. The optimisations

### In the tip (proved)

| # | what                                                                                                                                                            | where                                                                   | commit(s)                                             | measured                                                                                   |
| - | --------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------- | ----------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| A | **F2's fix: a short / int / long / float / double array holds raw 8-byte values**, no box a slot                                                                | jit_wasm.vs, wasm/backend.vs, program_runtime.vs, eve_core.vs, tally.vs | cdca119aa9 bf35293dce 23e6dc05e1 · records 8313c9c719 | speed gate 5.69 → 4.93 s, **0.87** (0.84 alone; 1.06 without) · matmul 200 21.3 s → 0.49 s |
| B | The 1BRC recogniser (THE ROW FOLD) and its host result store deleted                                                                                            | analyzer.vs (117 definitions, 1,373 lines), term/hosts/c/mesh.c         | ef6a635bba                                            | answers = cfast on all four spellings without it                                           |
| C | The fold line's chunks are byte ranges of the text (arm A', no switch); a chunk is a seq of lines that holds the text by a closure, not a struct that hashes it | analyzer.vs f6-direct-emit-a, core.vs prog-h-line-chunk                 | ef6a635bba                                            | 25 chunk carriers 0.3 ms against 827–984 ms as structs                                     |
| D | The chunk cutter's loop is raw                                                                                                                                  | core.vs prog-h-line-chunks-of, prog-h-line-skip                         | 70fe596fb4                                            | the cut 11,815 ms → 29 ms                                                                  |
| E | The let-bound-lines spelling compiles (a compiler member called `quot` by name)                                                                                 | analyzer.vs f6-apar-merge-once                                          | 70fe596fb4                                            | twin_let: did not compile → 618–720 ms                                                     |
| F | The split-lines var is not forced at the site that never reads its lines                                                                                        | analyzer.vs rd-held-index, rd-walk-held                                 | 991636ec9e                                            | ~0.7 s of the fold                                                                         |
| G | THE LINEAR ACCUMULATOR: a reduce / reduce-kv that threads its map through get / assoc writes it in place; it now reaches a `reduce-kv` defn (it never had)      | analyzer.vs f6-lin-*, f6-c9-has?; core.vs prog-h-lin-*                  | 7c386785b2 991636ec9e                                 | 25 merges 462–502 ms → 225–260 ms                                                          |
| H | The aggregation gate reads a step that takes its row apart by vector destructuring                                                                              | macros.vs                                                               | c87a7d6044                                            | (see LOG)                                                                                  |

F + G together are R1b → R1c: 1,572–1,788 ms → 555–637 ms.

### Not in the tip (`handoff/`, apply in this order on the tip)

1. **`1-inline-probe.patch`** (macros.vs; commits 8af6d38696, 749a23348a). The per-row loop looks its key up in the
   chunk's table in line — hash, table walk, byte compare as raw code — so a row whose key is already there calls
   nothing. Why: on R1c a unit is 12 % its own code and the rest a scope opened and closed every row
   (`tools/psamp.c` profile; the emitter's own `SCOPE-OPEN … first-impure=call:vs.ThreadUnsafePscr/probe`).
   - Measured on R1d: 25 units 749 → **218 ms** on one thread, 297 → **86 ms** at 4 workers
     (`probes/gen/site_cost.vs`); twin_let's fold 618–720 → **243–284 ms**. By hand before the build
     (`probes/gen/probe_inline_check.vs` + whole-loop copies): 6,047 of 6,047 key windows agree with the kernel's
     probe; 500,000 rows in 75–88 ms on one thread.
   - **Blockers:** a fold program's compile-and-run went from 1 min 55 s (R1c) to 5 min 45 s (R1d) — the generated
     loop is larger, and its one loop's why line prints 15–31 times a compile, so the frame is walked that many
     times; `byte_row_test` and `byte_loop_keys_test` hit the 60 s wall on R1d, so neither passed there. The built loop is 3x slower than the hand-written one (218 against 75 ms) — not
     examined.
   - The shape is forced by the emitter, not chosen — see §6 before touching it.
2. **`2-text-held-analyzer.patch`** (analyzer.vs; commit 196da740dd). Meant to stop the defer hook forcing the
   text at the site (one SHA-256 of the file less). **It regresses:** on R1d the compile trace shows
   `force vanilla-1brc/lines` again, and vanilla_main / twin_rename read 1,334–1,396 ms. Cause not found. Its
   core.vs half (read the file without sealing it in the cell) could not be harvested at all (§5, toolchain gap).
3. **`3-table-merge.patch`** (analyzer.vs, macros.vs, core.vs, program_runtime.vs; commit 1d364c2cf3). The fold
   site's merge through one scratch table instead of a map merge a chunk (the merges are 214–260 ms, on the
   caller). `pscr_absorb` made safe to call (it had never been called by an emitted program). **Never built, never
   run on VS.** `handoff/fold_merge_table_test.vs` is its contract (plain Clojure; JVM: 50 assertions, 0 failures).
   Hazard: its new core.vs form calls `prog-h-fold-site`, which holds closures — check the harvest log for
   `RECORDS-CHANGED clo-…` lines before the link (§5).

Expected if 1 and 3 land and 2's regression is fixed: text + cut ~100 ms, units ~30 ms at 4 workers, merges a few
ms — a fold near 150 ms. That is an estimate from R1d's pieces, not a measurement, and still not 20–29 ms: the
read, the text's hash and the cut run on the caller before any unit starts.

## 5. Open, named, not fixed

- **Generality (bar 3):** the per-row table and the table merge read a family of shapes — a map of key → vector of
  numbers, six combiners — and the byte parse reads `index-of`, `subs`, `parse-long`, `first`, `=` and Long
  arithmetic. twin_parse is outside both.
- **Compile time:** a fold program spends ~1 min compiling its generated byte loop on the tip (58 s of ~2 min on
  R1b), 5.5 min in total with patch 1.
- **Toolchain:** a harvested form that frames a closure another form holds gets a span-less `records/_/clo-*`
  record, refused only at the link (`RECORDS-LINKSTREAM-STALE … span matches no form of the current source`). It
  cost this lane two builds.
- **Not done:** the 30-minute smoke geomean against CP18 (bar 4), the landing by procedure (bar 5).
- **Tests:** an array's seq read after a store is a snapshot (`test-xfail/collections/array_seq_live_test.vs`;
  CP18 fails it too); `(aset (double-array 1) 0 5)` stores 5.0 where the JVM throws; the link's `u.m1` legs read a
  raw array as empty; `pkt_a2_numbers` 244 passed / 1 failed on CP18 and on R1 alike.
- The first eight commits of this lane carry a model-name trailer (pushed before the rule; history kept).

## 6. What the emitter requires of generated loop code (read before patch 1)

Learned by measurement on R1c (`VS_RUNG=why`; jit_wasm.vs names in parentheses):

- A loop opens a scope EVERY iteration if its body holds one call the emitter cannot prove allocation-free
  (w5-sc-open-loop?). The why line names only the first such node.
- A local stays raw only while no binding it shares a slot with has another valtype; else the slot is boxed
  (w5-demote-type) and every compare and memory read over it becomes a call.
- A `let` is a raw value only when the whole let is pure (w5-rung-let-mt). Bind loop values and arithmetic
  directly; do not bind an `if` over a `let`.
- Each construct can read clean alone and fail in one big frame. Gate the WHOLE generated function by hand
  (`probes/gen/probe_inline_check.vs` is the pattern) before a relink.
- The why line names a frame `fn/<arity>` only; give a hand-written check a unique arity.

## 7. Tools left in the tree

- `tools/psamp.c`, `ptop.py`, `psamp-run.sh` — a sampling profiler for a linked program (wasmtime's own guest
  profiler writes nothing when a program ends through `proc_exit`, as every VS program does).
- `tools/site-witness.sh` — what the compiler decided for a fold program (arm A', forced vars, LIN, F5 tier).
- `probes/gen/` — `phase_cost`, `unit_cost`, `site_cost` (the fold's pieces apart), `store_cost`,
  `probe_inline_check`, and the three twins.
- `cp8/probe-s8.sh`, `tools/reenc.sh` — the probe-pair phases used for every pair above.

## 8. Time charged to this lane today

Two relinks of R1 for defects of the array fix (LOG, 6:41–7:35 AM ET); 14 minutes for two starts of R1d that died
at the link on a change I had not gated; two profile runs lost to the guest profiler's silence. Each is in LOG.md
with its cause.
