# Fixture REHEARSAL after the /vs1-cwd fix — 2026-11-29 13:22–13:24 ET

Box rehearsal only (John's earlier OK for box rehearsals). Not a J venue
re-run. W3C-2 on J is Toby's.

## Inputs

- Fixture: `claude/bazel-w3-fixture` @
  `737114bf789cb1cb2cf43949a2f4d1b0928c8034`, workspace root
  `test-fixtures/build/mini`. `mini.unused` exists as
  `//bazel/gen/src/mini:mini.unused` and was built.
- rules_vs: detached read-only checkout of
  `bazel-grok/compiled-hosts-rules-vs` @
  `5f82487218bfe4dd3436dd8524050fe3a8237477` (13:06 ET fix). Package path
  is still `bazel/rules_vs` (`vs/defs.bzl` is there; no top-level
  `rules_vs/`). `local_path_override` pointed at that path. The worktree
  was not modified and was not pushed; `git status` stayed clean and
  `term/hosts/c/vs-embed` was not built in it. A throwaway copy of the
  same tree, used only as `vs.tree` / `VS_TREE`, received a prebuilt
  `vs-embed` whose `vs-embed.c` sha256 matched
  `534ae32b035434b5b0cfad39079fc3f5090135691d792ecb1a4911d62299fe28`.
- Skeleton: `docs/w3a-venue-prep/fixture-skeleton/` with
  `--incompatible_strict_action_env`, pinned `PATH`/`HOME`/`TMPDIR`, and
  `--disk_cache` on the vdc rehearsal area
  (`/var/tmp/w3a-venue-bazel/bazel-out/disk-cache-fx2`, output bases
  `ob-fx2` / `ob-fx3`).
- Disk / load at start (13:22 ET): `/dev/vdc` 128G, 117G free; load
  0.83 / 1.12 / 1.50 on 8 cpus. Pins: Bazelisk v1.31.0, Bazel 8.9.0.

Logs and key files: `docs/w3a-venue-prep/rehearsal-logs/fixture-5f824872/`.

## Summary lines

Build 1 (fresh cache + `ob-fx2`, 11.896s, critical path 8.71s):

```
INFO: 13 processes: 10 internal, 3 worker.
INFO: Build completed successfully, 13 total actions
```

Worker reuse: one multiplex worker `vs-worker@157752154` served
req#1 `mini.core`, req#2 `mini.unused`, req#3 `mini.app`. No restart.

Build 2 (`bazel clean`, same output base, same disk cache; cache left
intact at 27 files / 3 AC / 228K; 0.563s, critical path 0.06s):

```
INFO: 13 processes: 3 disk cache hit, 10 internal.
INFO: Build completed successfully, 13 total actions
```

The 10 internal processes are Bazel-internal (the execution log contains
exactly 3 VsLibrary spawns). All three spawns have `cacheHit=true` and
`runner=disk cache hit`. Spawn digests were unchanged from build 1.

Build 3 (fresh output base `ob-fx3`, same disk cache; 3.405s, critical
path 0.34s; `bazel info output_base` confirmed `ob-fx3`):

```
INFO: 13 processes: 3 disk cache hit, 10 internal.
INFO: Build completed successfully, 13 total actions
```

Same three spawns, `cacheHit=true`, identical digests. Servers shut
down; `pgrep` of Bazel servers was 0.

## Key match table (vs-leg action keys from `*.vs.key.edn`)

| unit        | expected (engine B)                                              | got from bazel-bin                                               | match |
| ----------- | ---------------------------------------------------------------- | ---------------------------------------------------------------- | ----- |
| mini.core   | 685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379 | 685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379 | yes   |
| mini.app    | 4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970 | 4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970 | yes   |
| mini.unused | afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b | afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b | yes   |

These are the apples-to-apples vs-leg-1 keys (`{:label :leg :key}` in
`mini.{core,app,unused}.vs.key.edn`). All three match.

## Spawn digests (execution log `digest.hash` — a different column)

Unchanged across builds 1–3:

| unit        | spawn digest                                                     |
| ----------- | ---------------------------------------------------------------- |
| mini.core   | 1c21fc3522a289e8173a70c3403c58179719b8883a81ffc4ce174d0c1abf4ef9 |
| mini.app    | 14024bd532d180279c4202e0b939075ab3687d8da413c331c3d1e2e2d2a41ecb |
| mini.unused | d003af94caa93b75453932c8409b64b2639685d2edd21d29cae33c208671a9f1 |

These are host Bazel's action digests, not the vs-leg keys, and are not
expected to equal 685f3ee9… / 4df24fa7… / afce5592….

## Cache size vs granularity rule

Coordinator 12:31 PM ET: a build that generates gigabytes of cache is a
granularity defect; the default action unit is the namespace, not the
record; do not add cache infrastructure.

After build 1 the disk cache was **228K**, with **3 AC entries** and 24
CAS files. That is one action-cache entry per namespace target
(`mini.core`, `mini.app`, `mini.unused`), which is the action unit the
skeleton/`vs_library` already uses (`unit = "ns"`). The artifacts are
stub VS-leg records, not per-record outputs and not gigabytes. No cache
infra was added.

Servers are shut down. rules_vs was not modified or pushed.
