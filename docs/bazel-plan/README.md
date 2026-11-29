# Bazel build-out in VS — plan and lane briefs

Published by Toby on 2026-11-28 at the operator's direction, because until now
the plan and briefs lived only on Toby's machine. This branch
(`toby/bazel-plan`, johnmn3/valuescript) is docs-only: it carries no code.

Contents:

- `IMPL-PLAN.md` — the plan of record for the whole campaign.
- `wasi-capability-mapping-IMPL-PLAN.md` — the capability plan: the WASI
  capability-mapping implementation plan the briefs and item 9 cite.
- `COORDINATOR-PROMPT.md` — the coordinator's standing instructions.
- `briefs/` — the lane briefs: W0-C, W0-D, W1-A…W1-D, W2-A…W2-C, W3-A…W3-D
  (the W2/W3 briefs are the dispatch prompts exactly as issued).
- `JOB-QUEUE.md` — how heavy jobs reach the venues (read it before you plan
  any build, link, mint, or Bazel run).
- Wave 4 briefs (W4-A…W4-D) published 2026-11-29 (in `briefs/`, step zero as
  amended 2026-11-29: pull in the inputs you need from the producer branches,
  never stop for one). The close-out list — 17 items, given to the coordinator
  on 2026-11-29 — is in force for the remainder of the campaign.

## The three answers every lane asked for

1. **Start from the integration tip `db4f8f98`**
   (`claude/zealous-lamport-t99phl` @ db4f8f98266c59265d7457b0a956b46f9ab2db7c).
   The W2/W3 briefs' step zero names `f739af1e` as the expected base — that is
   SUPERSEDED. `f739af1e` was the base the Wave 1 lanes branched from; the
   integration branch has since advanced to `db4f8f98`. Verify the tip by
   `git ls-remote` before building on it, exactly as the briefs say — just
   expect `db4f8f98`.

2. **The plan and your lane brief are here**, on this branch, under
   `docs/bazel-plan/`. Paths inside the briefs that name
   `~/workspace/bazel-vs-impl/...` are on Toby's machine — read the documents
   here instead. Report paths naming Toby's `lanes/` directories likewise:
   file your report in your own mailbox/report channel and Toby mirrors it
   into the lane directory.

3. **You get no ssh.** Not to J, not to bilbo, not to frodo. Heavy jobs —
   anything over ~60 seconds: links, mints, kernel builds, Bazel, big test
   suites — go through Toby's job queue. `JOB-QUEUE.md` on this branch says
   exactly how to file one and what comes back.

## Standing holds, as of this publication (2026-11-28 ~21:20 ET)

- Wave 0 is closed. Wave 1 is still running: W1-A's code is complete and
  staged on Toby's box, blocked on a disk-quota fault there; W1-B and W1-D
  are in flight; W1-C is delivered with a records cure owed at landing.
- Until Wave 1's gate is green, Wave 2 and Wave 3 lanes do light local prep
  only: reading, design notes, fixtures, harnesses. The ds-lanes Wave 2 lane
  is explicitly held to reading and design notes until the gate is green.
- When Wave 1 lands, Toby signals it forward to the Wave 2 and Wave 3 lanes
  immediately — here, and in the coordinator mailbox.
- Bazel NEVER runs on Toby's machine (hatch). Venue Bazel is W3-A's prep,
  reached only through the job queue.
