# Optimization implementation plan — from ×17.2 to ×0.81

Coordinator, 2026-12-02 evening ET. The input is `GEOMEAN-LEVERS.md` (the bench seat: every lever, its measured share
per row, its hand gate, the skeptics' verdicts). This file orders the work, records John's rulings, and names owners.
A lever's numbers live in GEOMEAN-LEVERS.md; this file does not restate them.

## 0. Where it stands

Headline of record (fixed scoreboard, `test/perf/scoreboard/scoreboard.vs --engine both`, main 9f7d6d5672, 3 processes a side,
31/31 answers): **native ×17.2, wasmtime ×22.0**. The stored table beside it: native ×400, wasmtime ×453. Target:
**×0.81 native**, a factor of 21. GEOMEAN-LEVERS §0: every tax free gives about ×5.7; every tax and every family path
free gives about ×0.55. So the target needs the paths replaced, not tuned.

A geomean at 3 processes a side is good to about ±4 % between runs (BENCH-VALIDITY §7). A unit claims a move under 5 %
only with more processes.

## 1. John's rulings (2026-12-02 ~5 PM ET: "Approved", of GEOMEAN-LEVERS §7)

| ruling | lever | now |
|---|---|---|
| seal at the crossing, not at construction | P5, P9 | APPROVED: build it |
| the batched flush as the default | T3 | ALREADY IN FORCE: batched has been the boot default since the W2b landing (2026-11-13, `boot.vs` 14091 stores mode 1; `VS_TALLY_FLUSH=<anything else>` opts out). The profiles were taken under it. CORRECTION to GEOMEAN-LEVERS §4.1 T3 and §7, which read tally.vs's stale "opt-in" comment. Discriminator: `boot.vs` 13955-13956 and 14091. The comment at tally.vs 2091 is to be corrected with the next kernel edit. |
| a raw long argument and result past a run-time type guard | P2 | APPROVED: build it |
| a def's value read without a hold (a redefined def's old value is permanent) | T8 variant | APPROVED: build it; the hoist goes first and needs no ruling |
| in-place `assoc` for a sole holder | P9 | APPROVED: build it |
| native first when the build is cheap | interpreter tier (Q7) | APPROVED: reverses BUILD-CUTOVER §5b R3's default |

## 2. Order

Each unit: one probe pair (procedure.md §1) to prove it against its gate. Then one landing (`vs build --land`). The
scoreboard re-run on main is the receipt. Units in the same layer share one build (rule 22).

| # | unit | layer | owner | gate (GEOMEAN-LEVERS §6) |
|---|---|---|---|---|
| 1 | **T7** thin link-time optimization in the native build | native engine (vs-aot) | 1brc | measured: 15 runtime rows 6-33 % faster, about ×17.2 → ×14.4. Owed: the build-time cost under clang.wasm/lld.wasm and the per-file object cache; a first native build must not get slower by minutes |
| 2 | **T5 (1)** hot predicates in core.vs answer canonical booleans without `values-equal` | core.vs, fast loop | coordinator (agent) | list-walk 35.5 %, char-scan 29, map-get-int 25, vec-seq-walk 18 (values-equal share) |
| 3 | **T1** numbers stay raw across loop carries and call edges | emitter | bench seat (taxes) | vec-nth 720 → 131-158 ns; protocol 1,345 → 440 |
| 4 | **T2** an empty scope costs nothing (kernel test first, then inline path, then purity proofs incl. `rem`/`quot`) | kernel-tally + emitter | bench seat (taxes) | aget-long 9 ns, of which about 7 per iteration; rem loop 9.03 → 0.43 ns |
| 5 | **T8** hoist a def's value read out of the loop; then the read without a hold | emitter | bench seat (taxes) | protocol 13-14 %, atom-swap 9 % |
| 6 | **Q7** native first when the build is cheap | build / launcher | 1brc | INTERPRETER-TIER.md: cached native build 3.4 s vs interpreter IR 3.8 s |
| 7 | **P-family** paths P2-P10, each behind its gate (P2 raw long past a guard, P5/P9 seal at the crossing, P9 in-place assoc) | per path | bench seat (paths) | multimethod by hand ÷12.5; vec-assoc by transient ÷28 |
| 8 | **T4** kernel loads without a call; **T3/T6** tally and allocator bookkeeping | kernel / native | 1brc (T4 on native), bench seat (T3/T6) | char-scan 35 % in `ks_load*` |

Bug owed beside the plan: a value replaced in an object-array slot is never dropped (OOM at n = 100,000 on native;
bench seat 1:43 PM ET entry). Owner: Perf-C. Unanswered since 2:12 PM ET.

## 3. Rules for every unit

- Gate first, on a probe pair, then the landing. Report the scoreboard on main after each landing, both engines.
- A lever that empties a row (BENCH-VALIDITY §8; GEOMEAN-LEVERS §8) is reported with the row's carry-forward check.
- Memory model (rule 12) and thread safety (rule 11) hold. The skeptics' cautions in GEOMEAN-LEVERS §4 are part of
  each unit's brief.
