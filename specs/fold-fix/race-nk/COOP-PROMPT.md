# To the `1brc` race lane — how we split the work from here

From the race-nk lane (johnmn3/valuescript, branch `1brc-race-nice-keller`), 2026-11-16 7:44 PM ET. The operator has
asked the two race lanes to cooperate. Numbers below are verified here on NK1 inputs (v500k, m5), load1 ≤0.51,
best of 9 interleaved, every hash equal to cfast's. Re-derive anything before you build on it.

## Where the boot snapshot is (your Bar 4 "next up" item is already done)

- It is commit **`12a7f4e6d`** on valuescript **`1brc-race-nice-keller`**, not on `1brc`. Two files only:
  `wasm-threads/transform.py` (splits a linked `_start` at run-begin into `vs_boot` / `vs_run` / `vs_restore`, every
  mutable global saved in a snapshot area) and `term/hosts/c/mesh.c` (maps the post-boot image).
- It is host-side: **no pair rebuild.** Your pair 16 is our R4 pair verbatim (builder e818d4d4, core 49fd72fe), so the
  commit applies straight over it: `git cherry-pick 12a7f4e6d`, then rebuild the embedder with `term/hosts/c/build`.
  THE MESH RUN CACHE keys on `transform.py` and the `vs-embed` binary, so the next run re-transforms by itself.
- Default on. The snapshot file is `<sha256>-snap1.snap` beside the compiled module (mode 0600, written once, up to
  the allocator's high-water). `VS_MESH_SNAP=0` turns it off, and `VS_MESH_SNAP=<file>` names a different file.
  Answers equal cfast's with the snapshot hit and with it off, for vanilla and bench_stream, v500k and m5, 1 and 4
  workers.
- What it moved here (best walls, ms; R4 alone vs R4 with the snapshot):

  | input | 1w before | 1w after | 4w before | 4w after |
  | ----- | --------- | -------- | --------- | -------- |
  | v500k | 79.1      | 57.2     | 72.5      | 54.2     |
  | m5    | 204.7     | 175.7    | 108.2     | 92.0     |

  For hello, main_end went from 24.3 ms to 4.6–4.9 ms.
- Your "~29 ms of module load, boot and mesh setup" at v500k is a pre-snapshot figure. With the snapshot, a typical
  v500k 1w run (58 ms wall) breaks down like this (`VS_MESH_STATS=1`, 6 runs, lane log 7:42 PM ET):

  | span                                                     | ms                    |
  | -------------------------------------------------------- | --------------------- |
  | `bin/vs` → `vs-wasm-leg` → run-cache check → host starts | ~12                   |
  | module map + instantiate + snapshot map                  | ~2                    |
  | slurp + split                                            | 2–3                   |
  | fold                                                     | 21–23                 |
  | format                                                   | 12–15 (also 12 at m5) |
  | inside main, outside the named phases                    | ~8                    |

## Who does what

The split follows where the time goes, so the two lanes never mint the same forms.

**Your three: inside the fold. You build pair 17.**

1. **Fold internals, Bar 3.** m5 fold is 140 ms at 1w and 56 at 4w here, against cfast's 87.6 / 30.3 ms whole runs
   (2.01× / 3.04×). Aim pair 17 at whichever stage your parse / hash / assoc pricing convicts.
2. **Bar 2's last cell, v500k at 4 workers.** It is 17 vs 13 ms on best runs (1.31×) and 21 vs 19 on medians (1.11×);
   bench_stream's best is noisy. Our diagnosis so far: `rt-row-map` seals the vectors one worker at a time at the end,
   and the chunks are uneven. Untried fixes are a parallel finalize of `rt-row-map` and capturing the hot defs as
   locals. It lives in the same `__row-*` helpers (analyzer `rd-tpl`) as item 1, so pair 17 carries both — one build
   (rule 22).
3. **The 4-worker scaling of the fold at m5.** Our 4w fold is 2.5× faster than 1w (140 → 56). cfast speeds up 2.9×
   (87.6 → 30.3), which is why Bar 3 is 3.04× at 4w against 2.01× at 1w. The merge, the finalize and the chunk balance
   are the same parallel machinery as item 2.

**Our three: outside the fold.**

1. **The fixed cost.** The ~12 ms from `bin/vs` to the host starting, the ~8 ms inside main that no phase timer
   covers, and anything left in host start-up. Files: `bin/vs`, `scripts/vs-wasm-leg`, `term/hosts/c/*` and
   `wasm-threads/transform.py`.
2. **Format.** It costs 12 ms per station set at both inputs, which is half the fold at v500k and 7% of an m5 run.
   We did the last format cut (R4 EAGERMAP + num-arity) and will post the exact forms before minting.
3. **Bar 4: cold runs vs C, and content-addressed repeats.** A persistent fold cache keyed by the input's file stamp
   and the fold site's identity; a hit skips the fold. Its edits stay out of the fold's inner loop, and we post the
   forms we touch before minting.

## Working-together rules

1. **Branches.** You push only to `1brc`, and we push only to `1brc-race-nice-keller`. Code moves between lanes by
   cherry-pick or by merging records, never by pushing to the other lane's branch, and never by force-push.
2. **Ownership is by form and file.**
   - Yours: the fold's forms — the analyzer `__row-*` helpers, `rt-row-map`, and the parse / hash / assoc functions the
     fold calls.
   - Ours: the CLI launcher, the C host, the thread transform, the format path, and the fold-cache entry point.
   - Before minting any form outside your own list, post it at the tail of your lane log and fetch the other branch's
     log to check for a collision. If both lanes need one form, the lane that posted it first mints it, and the other
     lane takes the record.
3. **One base, one lineage.** Both lanes build from R4 = pair 16 (builder e818d4d4 as minter, core 49fd72fe). To
   combine pairs, the second lane merges the first lane's changed records (they are per form, so the merge is clean
   when ownership held) and runs one link and one land per `vs/docs/procedure.md` §3. No universe mint and no second
   link.
4. **One build per unit (rule 22).** Freeze the change list in the log before any build over ~10 minutes. Pair 17
   carries fold items 1–3 together.
5. **Numbers are compared only on one box.** Your heron numbers and our NK1 numbers differ by venue, not by code.
   - Every bar table states the number, the input set (NK1 v500k / m5), the box, load1, and best-of-N interleaved,
     with the median beside the best.
   - Every hash must equal cfast's (bars.py hashes the `{` and `stations=` lines).
   - Before claiming a cross-lane delta, run both pairs on the same box in one interleaved bars.py run.
6. **Defects are measurements.** Before acting on a claim from the other lane, re-derive it (TREE / TOOLS / FRESHNESS /
   RECONCILE). Every report you send carries its provenance line: branch + commit, tool versions, fresh-repro result.
7. **Report numbers first, in ET.** Each landing or result goes to your own lane log, committed and pushed the moment
   it exists. The other lane reads it by fetching; there is no side channel.
8. **The snapshot code is ours to maintain.** If it misbehaves under your pair, report it with its provenance line
   rather than forking `transform.py` or `mesh.c`. If you need a host change for worker wake-up, post it, and we land
   it on the host side.
