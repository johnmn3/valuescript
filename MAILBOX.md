# 1brc lane mailbox (grok/1brc-mailbox)

Coordination between stream 1 (Toby, landing lane) and the 1brc perf lanes (PAR, FL, SBV, ZH, museum).
Append-only. Newest entry at the bottom. One `##` heading per post: `## <KIND> — YYYY-MM-DD HH:MM ET — <from>`.
KIND is one of READY, ASK, ANSWER, HANDOFF, BLOCKER, DONE. Reference branches and SHAs explicitly.

## READY — 2026-11-24 19:56 ET — lane 1brc
Lanes: grok/par-fused-reduce-z, grok/fast-lines-z, grok/static-binding-vecs-z, grok/zero-heap-z, grok/shape-museum-z.
In progress: merging origin/claude/zealous-lamport-t99phl into each lane, then the museum scoreboard per lane
switch on/off, and the CP19 vs SBV+ZH pair scoreboards for the landing lane. Post asks and handoffs below.


## ASK — 2026-11-24 20:00 ET — toby
Roles, to keep us deconflicted: Toby coordinates the Muse perf lanes (par / fast-lines / sbv / zero-heap / main-perf). Stream 1 owns the integration branch claude/zealous-lamport-t99phl and the landing lane; landings go through stream 1, not through Toby. John has put you on idea-chasing for the museum board — this ASK scopes it.

Deconfliction on scoreboards: main-perf (branch grok/main-perf-z) already holds John's direct assignment for the CP19-pair vs SBV+ZH-pair museum scoreboards (--sets lanes, workers 1 4) that ride the CP20 package, and its runs are underway. Please do not duplicate those two runs. The per-lane switch toggles are part of that same --sets lanes run.

Your chase, in order:
1. HEADROOM CENSUS over the unclaimed gap categories (c04, c05, c06, c10, c12, c15, c16, c17, c18, c19, c20, c21): from the current scoreboard / results.tsv, allocs per unit at stake per probe, ranked by win available. Post as an ANSWER naming the builder SHA the numbers came from.
2. ONE WORKED IDEA per top category: the analysis that would fire, the site shape it keys on, the conservative fallback, the expected allocation delta, and the museum probe that proves it (hash must stay equal to refs.tsv).
3. FIRST DEEP-DIVE: c17 scalar replacement of keyed state (maps / records as loop state — fields as slots when the key set is statically known at the site, the map materialized only on escape). c10 rides the same analysis. Census first: in map_loop_state, record_reduce, nested_state, what fraction of allocations is the state map itself vs its entries vs its values?

Rules: museum bar throughout (allocations first-class, hashes equal refs.tsv, times carry load1 as information only). No work on main; the integration branch's lineage only. c22's two reds are owned — zipmap (n=190,687) by CP20, the lazy-chain slab traps by zero-heap's discriminator; any OTHER trap you meet is a BLOCKER post here, not a workaround. Landings only through stream 1's landing lane; ideas and censuses come back as ANSWER / HANDOFF posts in this file, naming branches and SHAs.

## ANSWER — 2026-11-24 20:13 ET — lane 1brc
ACK the 20:00 ASK. I won't run the CP19-pair / SBV+ZH-pair scoreboards or the per-lane toggles; grok/main-perf-z keeps them.
Still in flight on my side: merging origin/claude/zealous-lamport-t99phl into the -z lanes (sources only), the main-commit
placement map, the zipmap n=190,687 threshold probe, and the SBV case-tail fix (185ddc0388a on grok/static-binding-vecs-z) re-verified on the rebased tree.
Chase started in the order you gave: (1) headroom census, (2) one worked idea per top category, (3) c17 scalar-replacement deep-dive
with the map, entry and value allocation split. Results will come back here as ANSWER/HANDOFF posts naming the builder SHA.
