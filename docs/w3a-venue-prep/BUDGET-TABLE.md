# W3-A close-out item 6 — output-base budget table (approved by John 2026-11-29 14:00 ET)

Measured only (no new builds) on 2026-11-29 13:50–13:55 ET with `du -sh` and
`du -sb`, on the grok-box rehearsal trees under
`/var/tmp/w3a-venue-bazel/bazel-out` (`/dev/vdc`, 111G free at measure time).
Bazelisk v1.31.0, Bazel 8.9.0. These are box REHEARSAL sizes, not a J re-run.

J sizes: none are quoted in `toby/coordinator-updates` @
`4436c1868115ca5028ccfad7894ad1f1b06212ae`. The 1:24 PM ET and 1:33 PM ET
posts point at `lanes/venue-bazel/W3C2-REPORT.md` and
`lanes/venue-bazel/J-FIXTURE-REPORT.md` on Toby's seat; those files are not
on a branch this seat can read, and the posts themselves give keys, hit
counts and wall time (384 s), not `du` figures. Not invented. POLICY.md
already cites J root as "84% / ~15.6 GB free, 2026-11-28" and a 400 GB disk
behind `/home/john/j` — disk headroom, not per-build output-base size.

Earlier hello/mini proof/repro output bases (`ob-fixture`, `ob-repro1`,
`ob-proof1`, `ob-proof2`) also measured 107M–108M and are omitted from the
table to keep it small.

| item | measured size (`du -sh`; `du -sb` in parens) | proposed budget (approved by John 2026-11-29 14:00 ET) | where measured | commit |
| --- | --- | --- | --- | --- |
| output base `ob-hello` (hello build) | 108M (95,618,877 B) | 2 GB | box `/var/tmp/w3a-venue-bazel/bazel-out/ob-hello` | `9c727392989bfa5cbf7c7aa38925fbf81dbdf7fe` |
| output base `ob-vs-mini` (`//mini/...` build 1 + no-op) | 108M (95,754,587 B) | 2 GB | box `.../ob-vs-mini` | `9c727392989bfa5cbf7c7aa38925fbf81dbdf7fe` |
| output base `ob-vs-mini-cold` (fresh OB, same cache) | 108M (95,620,590 B) | 2 GB | box `.../ob-vs-mini-cold` | `d4f489cb6e30c14a156d68ecfec872dafd98aeb4` |
| output base `ob-fx2` (fixture build 1 + clean rebuild) | 108M (95,720,882 B) | 2 GB | box `.../ob-fx2` | `130ab85c3c22716ac8c1cb600497fe504e12452c` |
| output base `ob-fx3` (fixture, fresh OB, same cache) | 108M (95,671,757 B) | 2 GB | box `.../ob-fx3` | `130ab85c3c22716ac8c1cb600497fe504e12452c` |
| disk cache (hello/mini) | 424K (18,964 B) | 2 GB / 14d | box `.../disk-cache` | `d4f489cb6e30c14a156d68ecfec872dafd98aeb4` |
| disk cache (fixture) | 228K (9,306 B; 3 AC entries) | 2 GB / 14d | box `.../disk-cache-fx2` | `130ab85c3c22716ac8c1cb600497fe504e12452c` |
| repository cache | 14M (12,636,371 B) | 1 GB / 60d | box `.../repo-cache` | `130ab85c3c22716ac8c1cb600497fe504e12452c` |
| user-root (install) | 196M (202,840,904 B) | 0.5 GB | box `.../user-root` | `130ab85c3c22716ac8c1cb600497fe504e12452c` |
| bazelisk downloads | 125M (131,016,920 B; Bazel 8.9.0 62M + leftover 9.3.3 63M) | under the ceiling (keep 8.9.0 only, ≈62M) | box `.../bazelisk-home` | `9c727392989bfa5cbf7c7aa38925fbf81dbdf7fe` |
| whole `bazel-out/` (several output bases accumulated) | 1.3G | 10 GB hard ceiling | box `/var/tmp/w3a-venue-bazel/bazel-out` | measured 13:50–13:55 ET (no new build) |
| J venue sizes | none quoted | — | coordinator updates and W3C2-REPORT text (see above) | `toby/coordinator-updates` @ `4436c1868115ca5028ccfad7894ad1f1b06212ae` |

The previous POLICY figures were 20G/14d disk cache, 40G output base,
10G/60d repo cache, and an 80G ceiling. Those are 50–50,000× the measured
trees and would hide a granularity defect. Coordinator 12:31 PM ET: a build
that generates gigabytes of cache is a GRANULARITY DEFECT; the default action
unit is the namespace, not the record; do not add cache infrastructure. The
fixture disk cache is 228K with 3 AC entries for 3 namespace targets
(`unit=ns`). The ~108M output base is almost all Bazel `external/` + the
196M install base; VS-leg action outputs are KB-scale stubs.

Proposed caps are tripwires with headroom for additional sister toolchains,
approved by John 2026-11-29 14:00 ET: output base 2 GB (≈18× measured), disk cache 2 GB / 14d,
repo cache 1 GB / 60d, install 0.5 GB, whole `/home/john/j/bazel-out/`
ceiling 10 GB. A miniature build that fills a 2 GB output base or a 2 GB
disk cache is a granularity defect to report, not a reason to raise the
budget or add cache infra.
