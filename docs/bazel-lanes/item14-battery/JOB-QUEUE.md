# Lane job queue (compiled-hosts, close-out item 14)

Jobs are filed in the compiled-hosts mailbox and as a JOB REQUEST under
`job-requests/`, in the format of `toby/bazel-plan` `docs/bazel-plan/JOB-QUEUE.md`.

## ITEM14-GATE-BATTERY — FILED 2026-11-30 9:16 AM ET

Full gate battery on integration `claude/zealous-lamport-t99phl` @
`3bfc095ecd414e0f658367a8ec2f037c592c676c` (Waves 0–6 plus the perf landing):
records check, every suite (`bin/vs test`), `build-lock verify`, check-caps-drift,
check-build-lock; plus standing check-build-gen-fresh and scripts/gate-battery.
Full request: `job-requests/ITEM14-GATE-BATTERY.md`. Venue: J, or bilbo/frodo.
RE-PIN to Toby's integration tip after Wave 7 lands.
