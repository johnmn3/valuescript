# Venue Bazel output-base budget + GC policy — W3-A

Status: **shape from IMPL-PLAN.md §3.5; numeric budgets are PROPOSED-DRAFT** because §3.5 does not name them.
Plan pin: johnmn3/valuescript `toby/bazel-plan` @ 5334ddf6b910b45c29213bf23860690287ab87de, file `docs/bazel-plan/IMPL-PLAN.md`.
Written 2026-11-28 21:25 ET on the grok box as light prep (no Bazel run). Venue = J (`j.slaa.us`) or a bilbo/frodo lane, reached only through Toby's job queue (`docs/bazel-plan/JOB-QUEUE.md`). Never hatch, never this grok box.

Companion config: `bazelrc.venue.fragment` (same directory). A Wave 3 lane adopts the two verbatim after any PROPOSED-DRAFT number is confirmed or replaced.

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

## Budget — PROPOSED-DRAFT (not in §3.5)

Sized for the 400 GB disk behind `/home/john/j`. Replace if the coordinator or §3.5 later names figures.

| thing | max size | max age | enforced by |
| --- | --- | --- | --- |
| disk cache | 20 GB | 14 days | Bazel 8 flags `--experimental_disk_cache_gc_max_size=20G`, `--experimental_disk_cache_gc_max_age=14d`, idle delay 5m (default). Both criteria apply; GC runs after the server is idle. |
| output base `ob-vs-mini` | 40 GB | n/a | cron-shaped line below (Bazel has no output-base GC) |
| repository cache | 10 GB | 60 days | cron-shaped line below (Bazel has no repo-cache GC) |
| whole `/home/john/j/bazel-out/` | 80 GB hard ceiling | n/a | cron logs `du`; over the ceiling = stop the wave and report |

Warm-server settings (PROPOSED-DRAFT, implementing "warm server on the build venue"): `--max_idle_secs=10800` (Bazel default 3 h), `--host_jvm_args=-Xmx2g`, `--jobs=4`. Check `uptime` before a heavy leg; one heavy leg at a time (§4.4).

## GC cron shape (§3.5: "bazel gc cron + max-age")

Disk-cache GC is continuous inside a warm Bazel server (flags above). The lines below cover output-base size and repo-cache age, which those flags do not. Install by hand with `crontab -e` as user john on the venue after the first successful hello build; the box that drafts this has no venue cron. These are prose operator commands, not pipeline tooling, and stay out of the valuescript tree.

```
# weekly, Sunday 04:15 ET: age out repo-cache entries (PROPOSED-DRAFT 60d)
# Layout content_addressable/sha256/<hash>/file was observed on Bazel 8.9.0 (voided box run, 21:10 ET); re-check on the venue before installing.
15 4 * * 0  find /home/john/j/bazel-out/repo-cache/content_addressable/sha256 -mindepth 1 -maxdepth 1 -type d -mtime +60 -exec rm -rf {} +

# daily 04:30 ET: if the output base is over budget (PROPOSED-DRAFT 40G = 42949672960 B), expunge it (disk cache survives)
30 4 * * *  [ "$(du -sb /home/john/j/bazel-out/ob-vs-mini | cut -f1)" -gt 42949672960 ] && cd /home/john/j/bazel-out/ws-vs-mini && bazel shutdown && bazel clean --expunge

# daily 04:45 ET: log total size for the 80G ceiling check
45 4 * * *  du -sb /home/john/j/bazel-out >> /home/john/j/bazel-out/du.log
```

Caveats: (a) `clean --expunge` removes the output base only; a rebuild is mostly cache hits. (b) the `cd` target is the Wave 3 checkout and does not exist until the venue job creates it. (c) the repo-cache `find` assumes Bazel refreshes mtime on a cache hit (UNVERIFIED on the venue). (d) do not install this cron until the venue job has confirmed the disk layout and headroom.

## Headroom precondition (first command of the venue job)

`df -h / /home/john/j && df -i /home/john/j && uptime`. Proceed only if `/home/john/j` is a separate mount with at least the 80 GB ceiling free. If it is on root, STOP and report: 84% root cannot hold this budget.
