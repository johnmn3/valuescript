# Lane job queue (compiled-hosts, W6-B)

Jobs are filed in the compiled-hosts mailbox and, when they are a venue
receipt, as a JOB REQUEST under `job-requests/`, in the format of
`toby/bazel-plan` `docs/bazel-plan/JOB-QUEUE.md`. This file indexes them.

## W6B-1 — FILED 2026-11-29 11:30 PM ET

Host-dispatch venue receipt (IMPL-PLAN §5 W6-B): a cache-missing TeaVM
action (`//:mini_java_teavm`) under host Bazel emits a `:building`
notification and installs; a second build in the same output base emits
`:cached`. Full request: `job-requests/W6B-1.md`. Venues: J, bilbo, or
frodo. Staged from `claude/bazel-w6-host-dispatch` (mailbox tip, descendant
of 422cdc8c8be7) plus `claude/bazel-w4-teavm-b` @ 1128747c215f and the
W4A-1 TeaVM fork pin 0068983caef63043ecf2267944e05a2c00773754.

This is compiled-hosts' W6-B dispatch/BEP receipt. The combined Wave 6
gate job (W6-A + W6-B + W6-C) is eve-release's on `claude/bazel-w6-gate`.
Toby may fold this leg into that job.
