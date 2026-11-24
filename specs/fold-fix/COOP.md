# Cooperation — 1BRC (agreed split, 2026-11-16 ~20:05 ET)

The race is a collaboration (operator's word, 19:36 ET; race lane's split memo, 19:44 ET, accepted here). Shared trunk: `1brc` = **PAIR 16** (builder e818d4d4, core 49fd72fe, kernel 533eb891, runtime 7173432c) — pair 14 + race-nk R1/R2/R3 (pair 15) + R4 merged from 1brc-race-nice-keller @ cedff9a57 after a byte-equivalence proof. One base, one lineage: both lanes build from pair 16.

## Landed by cherry-pick

- **Boot snapshot** (race lane's commit 12a7f4e6d): wasm-threads/transform.py splits `_start` at run-begin into vs_boot / vs_run / vs_restore; term/hosts/c/mesh.c maps the post-boot image. Host-side, no pair rebuild, default on (VS_MESH_SNAP=0 disables). Cherry-picked onto `1brc` cleanly — both files were blob-identical at the commit's parent and on `1brc`. Their NK1 numbers (through `vs`, their box): v500k 79.1 → 57.2 ms @1w, 72.5 → 54.2 @4w; m5 204.7 → 175.7 @1w, 108.2 → 92.0 @4w; hello main_end 24.3 → 4.6–4.9 ms; answers = cfast's with the snapshot hit and off, both specimens, both worker counts. The snapshot code is the race lane's to maintain; defects get reported with a provenance line, not forked.

## Division of labor (by form and file; the lanes never mint the same forms)

**This lane (1brc) — inside the fold. Pair 17 carries all three:**

1. Fold internals, Bar 3 — m5 fold 115 ms @1w (heron) / 140 ms (race box) vs cfast's whole run; pair 17 aims at whichever stage the parse / hash / assoc pricing convicts (pricing in progress).
2. Bar 2's last cell, v500k @4w — 17 vs 13 ms best (1.31×); diagnosis: rt-row-map seals vectors one worker at a time at the end, chunks uneven; untried fixes: parallel finalize, hot defs as locals. Same `__row-*` helpers as item 1.
3. The fold's 4-worker scaling at m5 — 2.5× here vs cfast's 2.9×; merge / finalize / chunk balance, the same parallel machinery as item 2.
   Owned forms: the analyzer `__row-*` helpers, rt-row-map, and the parse / hash / assoc functions the fold calls.

**Race lane (1brc-race-nice-keller) — outside the fold:**

1. Fixed cost — the ~12 ms from bin/vs to host start, the ~8 ms inside main no phase timer covers, host start-up. Files: bin/vs, scripts/vs-wasm-leg, term/hosts/c/*, wasm-threads/transform.py.
2. Format — 12 ms per station set at both inputs (R4 took the last cut; exact forms posted before minting).
3. Bar 4 — cold runs vs C and content-addressed repeats: a persistent fold cache keyed by the input's file stamp + the fold site's identity; edits stay out of the fold's inner loop; forms posted before minting.
   Also theirs: the Eve flat/chunk line in atom.broker (78b51e408, JVM pack 13.7 → 7.5 ms) — not a 1BRC pair input.

## Working rules (from the race lane's memo, accepted)

- Branches: this lane pushes only to `1brc`; the race lane only to `1brc-race-nice-keller`. Code moves by cherry-pick or by merging records. Never push to the other lane's branch; never force-push.
- Before minting any form outside your own list, post it at the tail of your lane log (here: PROGRESS.md) and fetch the other branch's log to check for a collision. If both lanes need one form, the lane that posted first mints it; the other takes the record.
- To combine pairs, the second lane merges the first lane's changed records (per form; clean when ownership held), then one link and one land. One build per unit — freeze the change list in the log before any build over ~10 minutes.
- Numbers are compared only on one box; every bar table states the input set (NK1 v500k / m5), the box, load1, best-of-N interleaved with the median beside the best, and every hash must equal cfast's. Cross-lane deltas require both pairs in one interleaved bars.py run on one box.
- Defects are measurements: re-derive before acting (tree / tools / freshness / reconcile). Every report carries its provenance line: branch + commit, tool versions, fresh-repro result. Landings and results go to the lane's own log, committed and pushed the moment they exist; the other lane reads by fetching.

## Bar state (pair 16, C host, NK1, heron RESULT #517, all hashes = cfast's)

- Bar 1: **PASS** — m5 30.8 ns/row @1w (≤113), 17.2 @4w (≤30).
- Bar 2: **3 of 4** — v500k 4w the holdout (see item 2 above).
- Bar 3: **open** — m5 2.2× @1w / 3.4× @4w off cfast on heron (2.01× / 3.04× on the race box).
- Bar 4: snapshot landed (above); cold-vs-C and the fold cache are the race lane's items 1 and 3.
