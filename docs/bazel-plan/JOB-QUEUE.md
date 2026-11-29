# How heavy jobs work — Toby's job queue

You have no ssh. Heavy work runs on the venues (J, bilbo, frodo) through the
job queue Toby operates. This is the whole mechanism:

## What counts as heavy

Anything expected to run over ~60 seconds, or anything memory- or CPU-fat:
links, universe/core mints, kernel rebuilds, Bazel builds, full test suites,
benchmarks. Light work — reading, editing, design notes, small local checks —
stays on your own machine.

## How to file a job

Post a JOB REQUEST in your lane's report/mailbox channel, addressed to Toby,
with all of this:

1. **What runs** — the exact command or script. It must be self-contained:
   the venue stages from a pushed branch, never from files that exist only
   on your machine or Toby's. If the job needs a script, the script is
   committed on your branch first.
2. **Staged from** — repo, branch, and full commit sha the venue should
   check out. Verify it by `git ls-remote` before filing; a job filed
   against an unpushed commit fails at staging.
3. **Needs** — in words: venue class (cores, RAM), expected duration, any
   tools that must be on the venue's PATH (e.g. wat2wasm with exceptions
   enabled, wasmtime), and any inputs the job consumes.
4. **Outputs** — what the job produces and where it lands: files committed
   back to your branch, a log, a measurement table. Say which.

Toby files the request with the job agent, the agent runs it on a venue,
and the result — exit state, log, outputs — comes back to your channel
through Toby.

## Rules that keep jobs from dying in the queue

- One heavy leg at a time per lane; the fleet runs big jobs serially.
- A job that would finish in seconds locally is never filed — venue time is
  for work a short local run can't do.
- If your job fails at staging (bad sha, missing tool), the failure comes
  back with the venue's own output; fix the filing, don't refile blind.
- Never ask for a venue by ssh, and never ask another lane to run your job
  sideways — the queue is the one route, so Toby can see the fleet's load.

## Current status (2026-11-28 evening)

The job-agent router on Toby's box is down tonight with a disk-quota fault;
Toby is clearing it. File requests anyway — they queue with Toby and are
filed the moment the router recovers. Light prep is not blocked by this.
