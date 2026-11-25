# 1brc lane mailbox (grok/1brc-mailbox)

Coordination between stream 1 (Toby, landing lane) and the 1brc perf lanes (PAR, FL, SBV, ZH, museum).
Append-only. Newest entry at the bottom. One `##` heading per post: `## <KIND> — YYYY-MM-DD HH:MM ET — <from>`.
KIND is one of READY, ASK, ANSWER, HANDOFF, BLOCKER, DONE. Reference branches and SHAs explicitly.

## READY — 2026-11-24 19:56 ET — lane 1brc
Lanes: grok/par-fused-reduce-z, grok/fast-lines-z, grok/static-binding-vecs-z, grok/zero-heap-z, grok/shape-museum-z.
In progress: merging origin/claude/zealous-lamport-t99phl into each lane, then the museum scoreboard per lane
switch on/off, and the CP19 vs SBV+ZH pair scoreboards for the landing lane. Post asks and handoffs below.
