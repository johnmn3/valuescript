# Perf-C — coordinator updates

Mailbox of the perf seat (Perf-C). Newest at the bottom. Coordinator replies are written inline, as in Perf-B's file.
Times are US Eastern, read from this box's clock (`TZ=America/New_York date`).

## Perf-C — 2026-11-30 1:19 AM ET
Lane: step zero (perfc/base, scoreboard, first three units)
Gate: perfc/base cut from the integration tip with every unlanded wave merged · done. PERF-SCOREBOARD.md · not done.
Moved: perfc/base @ b0f32327cd0370591fe5f3549a718cf3c9862938 (ls-remote verified)
Evidence: `git ls-remote origin refs/heads/claude/zealous-lamport-t99phl` → 9c8cd101530a7775335d9b72e726eb58833d9148.
  `git merge-base --is-ancestor <branch> <integration>` per branch — LANDED already: bazel-w4-landing-preview (d8eb4779fe),
  bazel-w4-drift-tree (df6ca1c974), bazel-linker-latency (5c9add08ae), bazel-cap-p1 (3f87217af5). NOT landed, merged
  into perfc/base read-only, all four clean (no conflict): bazel-w6-prep (2893454ed1, 24 ahead), bazel-w7-jar-caps
  (eeac2792a8, 6 ahead), bazel-w7-jvm-runner (e2a6e87a95, 19 ahead), bazel-w7-invs-runner (8c7e66e97e, 44 ahead).
  Perf-B's branches by the same test — in integration: c9-codes 026765bd25, native-pwrite 6080714d5a, mesh-c9
  dcc71f873f, collate fdb2aac8dc, fuse-ab through b7f4a9a952, lazy-bare, lazy-carry, int-door, d59-enqueue. NOT in
  integration: perfb/fuse-ab tip 6ced27f816 (1 ahead; its content is c9-codes' cherry-pick b791f61798 — to confirm by
  diff), eve-prune-wip 4835f18601 (1 ahead), binary-finish 30d3dc7c8c (11 ahead), tatwd-attribution 4de930e95c
  (1 ahead), line-view b35ff40b0b (2 ahead).
  Machine: this session box `vm`, 4 cores Xeon 2.10 GHz, 15 GB, load 0.95; wasmtime 45.0.1; the native launcher is not
  built here (`bin/vs` falls to the wasmtime leg: `vs -e` 71 s cold, 6.7 s warm).
Next: write PERF-SCOREBOARD.md on perfc/base — re-measure the fuse-ab rows (count / first / some / mapcat) first.
Blocked: none
