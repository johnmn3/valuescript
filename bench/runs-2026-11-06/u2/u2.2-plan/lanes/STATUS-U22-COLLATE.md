# STATUS — U2.2 COLLATION lane (Lane M)

Branch: `claude/vs-1brc-u22-collate`, worktree `~/workspace/wt/u22-collate`.
Base: `claude/vs-1brc-o4c` tip `80a5efb02b55` (fetched remote ref, 2026-11-07 13:00 ET).
Mission (operator order, Nov 7 2026 ~1:21 PM ET): collate all U2.2 lanes into one
tree aimed at the release line eventually (do NOT merge into release/main),
finish the insert problem by byte-splice in this tree only, then test under
contention on J.

## Inventory (firsthand, from fetched remote refs, 2026-11-07 ~13:25 ET)

Common fork point of the o4c line: `5869fd311e49` = "PLAN FINAL (11 lanes)".
o4c tip is 6 commits past it (incl. PORT-MINT status + READER-DEFECT lane
dispatch). lemit/lseqport forked later, at `9bae89c2ef79` (o4c STATUS 08:3x).

| Lane                 | Branch tip (fetched)                             | Banked               | Contents                                                                                                                                                                                                                                 | Verdict                                                                                                                                                       |
| -------------------- | ------------------------------------------------ | -------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| L-PORTPASS           | `47fd94bae9c8` (13:22 ET, ACTIVE — still moving) | 42 commits past fork | `.lane/pass-f2.vs`, `pass-f3e.vs`, `pass-f4.vs` (+f4a/f4b) insert-ready drafts; batch machinery (`.lane/batch-defs.json`, 31 defs + wiring); tests `vs/test/vs/{bytewin,sra_tuple,rung_demote_split}_test.vs`. NO source inserts landed. | Drafts + tests, UNPROVEN. insert-in! route proven broken at scale (vsfmt whole-def reformat traps rc=134, 2 sites). Byte-splice (route c) is this lane's job. |
| L-WALK               | `4d837e6abe67` (13:21 ET)                        | 10 commits           | Tap-response STATUS banked 13:21 ET: feed batch 1, 6/7 steps saved (v1–v6), f1-kind-num insert PARKED. Drafts only (`lwalk-probes/draft-*.txt`, `probe1.vs`) + `vs/test/vs/canonical_form_test.vs`. analyzer.vs NOT modified.            | Drafts + test, UNPROVEN. Nothing landed in source.                                                                                                            |
| L-TOOL               | `b2086474ac2a` (08:30 ET, dormant)               | 5 commits            | Lane drivers (u2.2/drivers/*.sh), `vs/scripts/vs-wasm-leg`, wasm-threads transform + tests, docs.                                                                                                                                        | Tooling landed on its branch; no U2.2 source change. Merge as-is.                                                                                             |
| L-CORE               | `a9ddb0cf8454` (11:26 ET)                        | 8 commits            | 1,373 files under `vs/records/` (content-keyed build records) + 5 misc. NOT an empty shell.                                                                                                                                              | Build records, not source. Merge decision pending records/ check vs base.                                                                                     |
| L-EMIT               | `990f2c881de3` (09:21 ET)                        | 4 commits            | REPORT/STATUS + probe logs only (`lemit-logs/probe-split*.vs`). No source edits.                                                                                                                                                         | Docs/probes only. Merge as-is.                                                                                                                                |
| L-SEQPORT            | `1b58188c960c` (12:57 ET)                        | 11 commits           | Drafts/reports + ONE landed source edit: `vs/src/vs/kernel/wasm/program_runtime.vs` — 3 hunks adding line-view (`lvp`) handling in class-of/count/key-canonicalization.                                                                  | The only landed U2.2 kernel-source edit across all lanes. Merge; watch program_runtime.vs conflicts vs the splice step.                                       |
| L-AGG                | —                                                | —                    | No branch exists.                                                                                                                                                                                                                        | NEVER STAFFED. (Reading-phase map exists in ~/workspace/wt/u22-readers only.)                                                                                 |
| L-PSCR               | —                                                | —                    | No branch exists.                                                                                                                                                                                                                        | NEVER STAFFED.                                                                                                                                                |
| L-HINT               | —                                                | —                    | No branch exists.                                                                                                                                                                                                                        | NEVER STAFFED.                                                                                                                                                |
| L-ENGINE             | —                                                | —                    | No branch exists.                                                                                                                                                                                                                        | NEVER STAFFED.                                                                                                                                                |
| L-HOOKFWD            | —                                                | —                    | No branch exists.                                                                                                                                                                                                                        | NEVER STAFFED.                                                                                                                                                |
| (side) READER-DEFECT | `975e8d911926` (13:23 ET, ACTIVE)                | 2 commits            | Not one of the 11 lanes; the o4c tip commit dispatched it.                                                                                                                                                                               | OUT OF SCOPE for this collation unless it lands a fix the splice needs; noted, not merged.                                                                    |

Worktrees lcore/lemit/lseqport exist and match their branches (not shells).

## Collation plan

Snapshot pins for the two ACTIVE lanes are re-read immediately before each
merge and recorded in the merge commit. Merge order (disjoint file sets first,
program_runtime.vs last): ltool → lemit → lwalk → lcore (after records check)
→ lportpass → lseqport. Before EVERY merge commit: whole-tree conflict-marker
sweep on the COMMITTED tree (git grep for the seven-lt marker on the
committed tree, no extension
filter), def sweep, load smoke. Then byte-splice step; then build + contention
on J per prices.tsv + heavy-queue protocol.

## Collation outcome (2026-11-07 ~14:15 ET)

All six staffed lane branches merged onto the base; collate tip after splice
`f5c559e7aeda`. Merge pins (re-read at merge time): ltool b2086474 (dormant),
lemit 990f2c88, lwalk 4d837e6a (its 13:21 ET tap-response bank), lcore
a9ddb0cf, lportpass b56d1823 (moved from 47fd94ba during collation),
lseqport 1b58188c.

- Only conflict: add/add on vs/test/vs/rung_demote_split_test.vs (L-EMIT
  authored it 09:21 ET; L-PORTPASS rewrote it 13:22 ET). Resolved to the
  L-PORTPASS version, named in the merge commit; L-EMIT's baselines ride in
  its REPORT.
- Marker sweep (procedure §2 shape, `<{6}|>{6}` unfiltered, committed tree):
  collated tree count 12 == base o4c count 12, file sets IDENTICAL (the 12
  are pre-existing coordination-report prose). Zero new markers.
- Byte-splice DONE (commit f5c559e7): 31 defs + clobox wiring from
  .lane/batch-defs.json spliced into program_runtime.vs at anchors verified
  BY NAME (clobox/f1103l/f1330 — the lane's cached member indices had
  drifted by one def). Post-splice positions exactly as the lane's batch
  predicted (block 1498..1526, clobox 1527 wired, f1103p after f1103l,
  rt_text_ascii_base last). Byte-identity outside splice regions VERIFIED
  (strip-and-compare roundtrip). File sha 3a855c260f50 -> a60fb09f45fd.
- records.py check on the spliced tree: stale 14 — all 14 are
  vs.kernel.wasm.program-runtime records (the expected kernel-port harvest
  debt: new defs have no records, shifted spans invalidate neighbours).
  Harvest = mint program_runtime.vs on J, then landing §3.

NEXT: push collate branch; set up J landing (slot.u22-collate): mint harvest, kernel-rebuild K1, linkstream, byform-link, byform-land, tests, contention.
