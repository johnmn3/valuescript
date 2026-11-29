# W3-A close-out item 6 — output-base budget table (for John's OK)

Measured 2026-11-29 13:55 ET on the grok box (REHEARSAL venue, `/dev/vdc`,
`/var/tmp/w3a-venue-bazel/bazel-out`, Bazel 8.9.0), with `du -sb` per directory.
These numbers come from the box rehearsals, not from J. J's own sizes are in
J-FIXTURE-REPORT.md on the coordinator's seat, which is not in git.

| Build (rehearsal) | Output base | Measured size | Disk cache measured | Proposed budget | Where measured | Commit (evidence) |
|---|---|---|---|---|---|---|
| hello build | ob-hello | 95,618,877 B (108M on disk) | — | output base 2 GB | box /var/tmp/w3a-venue-bazel/bazel-out | 9c72739289 |
| skeleton miniature, build 1 + no-op rebuild | ob-vs-mini | 95,754,587 B (108M) | disk-cache 18,964 B (424K) | output base 2 GB | same | 9c72739289 |
| skeleton miniature, fresh output base | ob-vs-mini-cold | 95,620,590 B (108M) | (same cache) | output base 2 GB | same | d4f489cb6e |
| fixture @737114bf, rules_vs 5f824872, build 1 + clean rebuild | ob-fx2 | 95,720,882 B (108M) | disk-cache-fx2 9,306 B (228K, 3 AC) | output base 2 GB; disk cache 2 GB / 14 d | same | 130ab85c3c |
| fixture, fresh output base | ob-fx3 | 95,671,757 B (108M) | (same cache) | output base 2 GB | same | 130ab85c3c |
| shared install base (all builds) | user-root/install | 202,840,904 B (196M) | — | 0.5 GB | same | 130ab85c3c |
| repository cache (all builds) | repo-cache | 12,636,371 B (14M) | — | 1 GB | same | 130ab85c3c |

PROPOSED replacement for POLICY.md's earlier PLACEHOLDER figures (20G disk cache / 40G output base / 10G repo cache / 80G ceiling), sized from the measurements above (≈108 MB per output base, almost all of it Bazel's own embedded tools; the action outputs are KB-scale, which fits the 12:31 ET granularity rule):

- output base, per workspace: **2 GB** (≈18× measured)
- disk cache: **2 GB, max age 14 d**
- repository cache: **1 GB**
- install base: **0.5 GB**
- total ceiling under `bazel-out/`: **10 GB**

A build that pushes an output base past 2 GB on the miniature is a granularity defect to report, not a reason to raise the budget. The figures stay PROPOSED until John says OK.
