# Unit 7, steps 6–9 — receipt (2026-12-14 ET)

Lane: ts-types, unit 7 (docs/type-system/U7-cost-certificates.md). Branch `ts/unit-7`. Order: C, 10:57 AM ET
2026-12-14 (ts/mailbox out/all.md, and directly). Every lane works from claude/brave-babbage-fnyrq0 `9fdefce30cc`,
builds its own pair, runs its own tests, and posts "ready for landing". Box: this session's container, 4 cores.

## The base

`ts/unit-7` was `479f946a426`, an ancestor of the base, so the merge is a fast-forward to `9fdefce30cc`. There was
no conflict and no merge commit. Step 5 is in the base as c54b324e66a. RELEASE.edn is main's.

MEASURED 11:00 AM ET: the installed pair's `valuescript.names` (427bca2a) carries 0 `vs.cost.infer/` rows. The
step 5 hook has never run as builder code before this unit's pair.

## The change list

Frozen before any edit at `ac97f876a` (U7 §3, "Steps 6–9: the change list"). Written at `ae06058d9`.

## Compile checks (each alone, in the background, with a log)

- **Gate 22 over this tree**: `bin/vs run toolchain/check-cost-certs.vs`, 11:09:26–11:19:19 AM ET, 9 m 52 s. Most of
  that time rebuilt the front, which records.vs belongs to. It also compiled records.vs, check.vs and the gate.
  - The line: `CHECK-COST-CERTS: records 22436 · certified 0 · absent 22436 · refused 0 · callee 0 · board rows
    37/37 in test/xfail/type-system/u7/u7_scoreboard_claims_test.vs · check.vs 399 lines`, then `RESULT: RED`,
    exit 1.
  - RED is the expected answer on this tree: every record was minted by 427bca2a, which has no hook.
  - The board rows are the 34 claimed rows and the 3 support definitions both files hold (f1, fd, apply-f), all
    byte-equal.
- **`scripts/corpus-emit analyzer.vs`**, 11:19:49–11:25:45 AM ET (356 s), pair 427bca2a.
  - The tool printed `DIED at form 1 (declare …)`, its known declare defect (the 2026-12-12 c2-assoc3 receipt has
    the same reading for core.vs).
  - So the reading is from `analyzer.forms.tsv`: 1902 forms, 76 declares, 0 non-declare forms without bytes, 0 trips.
  - The forms this unit touched, with their bytes: `vs-def-core` 3829 B, `ty-dump-rows` 464 B, `cost-cert-rows`
    339 B, `cost-minting?` 992 B, `cost-record-note!` 1462 B, `cost-dump-onto` 576 B.
- **`scripts/corpus-emit cost/infer.vs`**, 11:26 AM ET (16 s): `WHOLE forms=71/71`, 0 trips. `record-certificate`
  967 B, `cert-rows` 910 B.

## Lost time

- The step 6-8 commit was refused three times by the pre-commit:
  - cljfmt and clj-kondo were missing on this box;
  - prim_rows.clj had never passed the fleet lint (a namespace that did not match its path, the harness's
    indentation, two kondo warnings);
  - one maintenance row named `test/vs/u7_scoreboard_claims_test.vs` before it exists.
- Each was fixed at its producer (commit ae06058d9's message). About 12 minutes of tier-1 reruns.
- `scripts/corpus-emit src/vs/analyzer.vs` is refused at once (exit 2): the tool takes the roster's names
  (`analyzer.vs`), not paths.

## The pair

P1 is `bin/vs build --link <work> --jobs 4` over `ae06058d9`, started 11:26:32 AM ET, log on this box.
