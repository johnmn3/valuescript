# Venue Bazel output-base budget + GC policy — W3-A

Status: **numbers revised 2026-11-29 13:55 ET from box rehearsal `du` measurements, approved by John 2026-11-29 14:00 ET.** Shape from IMPL-PLAN.md §3.5. §3.5 still does not name figures. The earlier PROPOSED placeholders (20G/14d disk cache, 40G output base, 10G/60d repo cache, 80G ceiling) are superseded by `docs/w3a-venue-prep/BUDGET-TABLE.md`. Figures locked in (John in chat, 2026-11-29 14:00 ET: "OK, lock them in") on the table at 39aa9923; leave the numbers unchanged.
Plan pin: johnmn3/valuescript `toby/bazel-plan` @ 5334ddf6b910b45c29213bf23860690287ab87de, file `docs/bazel-plan/IMPL-PLAN.md`.
Venue = J (`j.slaa.us`) preferred, or whichever venue JOB-QUEUE.md routes (bilbo/frodo). Output base on the big disk behind `/home/john/j`. Never hatch, never the grok box. Reached only through Toby's job queue.

Companion config: `bazelrc.venue.fragment` and `bazelisk-env.fragment` (same directory). A Wave 3 lane adopts them verbatim after John OKs or replaces the pending figures.

The already-filed job **W3-A-VENUE-INSTALL-2026-11-29** (WHAT-RUNS.md) creates `/home/john/j/bazel-out/` (including `ob-vs-mini`) and copies this `POLICY.md` beside the output base at `/home/john/j/bazel-out/POLICY.md`. No second job is filed for that step.

## What §3.5 actually specifies (verbatim sense)

- Bazel 8.x via Bazelisk, Bzlmod only (WORKSPACE is gone in 9; nothing here may depend on it).
- Warm server on the build venue.
- Generated Starlark lives under `bazel/gen/` (W3-B; not this lane's files).
- **Output-base discipline (fleet lesson, J disk):** one output base per venue, `--output_base` pinned to the big disk, a size budget + GC policy (bazel `gc` cron + max-age) from Wave 3 day one — not after the first 100% page.

No max size, max age, cron schedule, or heap size appears in §3.5, §4.4, or the W3-A brief.

## Layout — big disk behind `/home/john/j` (mount UNVERIFIED on the venue; first job step is `df -h / /home/john/j`)

One output base per venue, all of it under `/home/john/j/bazel-out/` so nothing lands on J root (84% / ~15.6 GB free, 2026-11-28).

| path | what |
| --- | --- |
| `/home/john/j/bazel-out/ob-vs-mini` | `--output_base` (the one output base) |
| `/home/john/j/bazel-out/user-root` | `--output_user_root` (install base + any other trees) |
| `/home/john/j/bazel-out/disk-cache` | `--disk_cache` (Bazel GCs it; see below) |
| `/home/john/j/bazel-out/repo-cache` | `--repository_cache` (layout `content_addressable/sha256/<hash>/file`) |
| `/home/john/j/bazel-out/bazelisk-home` | `BAZELISK_HOME` (downloaded Bazel binaries) |
| `/home/john/j/bazel-out/ws-vs-mini` | working copy of the skeleton |
| `/home/john/j/bazel-out/POLICY.md` | this file, copied beside the output base |

Protected on J (never delete or move): `/home/john/j/docker`, `rescued`, `load-bb`, `cohost-jank-aot`, `atom.broker`, `tatwd-*`, `d15/d23/d24`, `collation-*`, `clje-tally-verify`, `job-agent-runs`, `j-queue`, `/home/john/.local`, `~/bn`. `bazel-out/` is a new sibling; nothing on the protected list lives inside it.

## Budget — PROPOSED, approved by John 2026-11-29 14:00 ET (not named in §3.5)

Scaled from box rehearsal measurements (see `docs/w3a-venue-prep/BUDGET-TABLE.md`): every output base was 107M–108M; fixture disk cache 228K (3 AC / 3 namespaces); repo cache 14M; user-root 196M; bazelisk-home 125M (8.9.0 + leftover 9.3.3). Coordinator 12:31 PM ET granularity rule: a gigabyte-scale cache is a defect (action unit = namespace); do not add cache infra. These caps are tripwires, not a target to fill.

| thing | max size | max age | enforced by |
| --- | --- | --- | --- |
| disk cache | 2 GB | 14 days | Bazel 8 flags `--experimental_disk_cache_gc_max_size=2G`, `--experimental_disk_cache_gc_max_age=14d`, idle delay 5m (default). Both criteria apply; GC runs after the server is idle. |
| output base `ob-vs-mini` | 2 GB | n/a | cron-shaped line below (Bazel has no output-base GC) |
| repository cache | 1 GB | 60 days | cron-shaped line below (Bazel has no repo-cache GC) |
| install base `user-root` | 0.5 GB | n/a | counted toward the ceiling |
| whole `/home/john/j/bazel-out/` | 10 GB hard ceiling | n/a | cron logs `du`; over the ceiling = stop the wave and report |

Warm-server settings (PROPOSED, approved by John 2026-11-29 14:00 ET, implementing "warm server on the build venue"): `--max_idle_secs=10800` (Bazel default 3 h), `--host_jvm_args=-Xmx2g`, `--jobs=4`. Check `uptime` before a heavy leg; one heavy leg at a time (§4.4).

## GC cron shape (§3.5: "bazel gc cron + max-age")

The venue fragment also sets `--incompatible_strict_action_env` so client PATH cannot leak into action keys. Without it, a disk-cache miss is guaranteed whenever PATH changes between invocations (bazelisk prepends its download dir). Box rehearsal, 2026-11-29: docs/w3a-venue-prep/DISK-CACHE-MISS.md.

Disk-cache GC is continuous inside a warm Bazel server (flags above). The lines below cover output-base size and repo-cache age, which those flags do not. Install by hand with `crontab -e` as user john on the venue after the first successful hello build; the box that drafts this has no venue cron. These are prose operator commands, not pipeline tooling, and stay out of the valuescript tree.

```
# weekly, Sunday 04:15 ET: age out repo-cache entries (PROPOSED, approved by John 2026-11-29 14:00 ET, 60d)
# Layout content_addressable/sha256/<hash>/file was observed on Bazel 8.9.0 (voided box run, 21:10 ET); re-check on the venue before installing.
15 4 * * 0  find /home/john/j/bazel-out/repo-cache/content_addressable/sha256 -mindepth 1 -maxdepth 1 -type d -mtime +60 -exec rm -rf {} +

# daily 04:30 ET: if the output base is over budget (PROPOSED, approved by John 2026-11-29 14:00 ET, 2G = 2147483648 B), expunge it (disk cache survives)
30 4 * * *  [ "$(du -sb /home/john/j/bazel-out/ob-vs-mini | cut -f1)" -gt 2147483648 ] && cd /home/john/j/bazel-out/ws-vs-mini && bazel shutdown && bazel clean --expunge

# daily 04:45 ET: log total size for the 10G ceiling check
45 4 * * *  du -sb /home/john/j/bazel-out >> /home/john/j/bazel-out/du.log
```

Caveats: (a) `clean --expunge` removes the output base only; a rebuild is mostly cache hits. (b) the `cd` target is the Wave 3 checkout and does not exist until the venue job creates it. (c) the repo-cache `find` assumes Bazel refreshes mtime on a cache hit (UNVERIFIED on the venue). (d) do not install this cron until the venue job has confirmed the disk layout and headroom.

## Headroom precondition (first command of the venue job)

`df -h / /home/john/j && df -i /home/john/j && uptime`. Proceed only if `/home/john/j` is a separate mount with at least the 10 GB ceiling free. If it is on root, STOP and report: J root was previously cited as 84% / ~15.6 GB free (2026-11-28); that figure is not re-measured here.
