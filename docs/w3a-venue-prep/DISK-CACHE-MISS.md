# Disk-cache misses on the grok-box rehearsal — root cause and fix

REHEARSAL only (John 11:32 AM ET, 2026-11-29). Not venue proof. The J job
W3-A-VENUE-INSTALL-2026-11-29 stays queued with Toby.

Setup: `/var/tmp/w3a-venue-bazel` on `/dev/vdc` (128G, 119G free at 11:33 ET;
load 4.03 / 5.28 / 3.78 on 8 cpus). Bazelisk v1.31.0, Bazel 8.9.0. Workspace
`ws-mini` with 5 `genrule` stand-ins (`//mini/...`). Disk cache was a sibling
of the output base, not under it.

Raw logs: `docs/w3a-venue-prep/rehearsal-logs/cache-miss/`.

## Method

Reproduced first, one leg at a time, with `--disk_cache` and
`--execution_log_json_file`. Compared log1 vs log2 per spawn. Then checked
the usual suspects listed below. Fixed the cause in the skeleton `.bazelrc`
and the venue policy fragment. Proved with `bazel clean` + rebuild and with
a fresh output base, deliberately dirtying client PATH between runs.

## Root cause

`--incompatible_strict_action_env` was off (Bazel default `false`). The
client `PATH` is inherited into every genrule action and is part of the
action digest.

PATH changed between invocations: this shell repeatedly did
`export PATH=/var/tmp/.../bin:$PATH`, and Bazelisk prepends its download
directory. The action key therefore changed, so disk-cache lookups missed
even though the commands, inputs, and output bytes were identical and the
cache itself was intact.

### Evidence lines (before the fix)

From `log1.json` vs `log2.json` for every one of the 5 targets (shown here
for `//mini:core`; the others differ only in digest hashes):

- `commandArgs` equal
- inputs equal (same paths and SHA-256)
- `actualOutputs` equal (same content hashes)
- `cacheable: true`, `remotable: true`, `remoteCacheable: true`, `tags: None`
- only `PATH` differed:
  - log1: 19 entries, 10 copies of `/var/tmp/w3a-venue-bazel/bazel-out/bin`
  - log2: 22 entries, 13 copies of the same dir
  - both also started with Bazelisk's
    `.../bazelisk-home/downloads/sha256/bc4b5efb…40f8fa/bin`
- action digest `e8590eb3…ba9f1` (log1) vs `c007a988…17890` (log2)

AC keys after build 2: the original 5 keys remained and 5 new keys were
added. The disk cache was not wiped and GC did not evict; Bazel just
recorded a new key.

### Before — summary lines

First build (fresh cache + fresh output base):

```
INFO: 6 processes: 1 internal, 5 linux-sandbox.
INFO: Build completed successfully, 6 total actions
```

After `bazel clean`, same output base, same disk cache (PATH had grown):

```
INFO: 6 processes: 1 internal, 5 linux-sandbox.
INFO: Build completed successfully, 6 total actions
```

(The earlier 11:29 ET rehearsal had the same summary shape after clean and
again on a fresh output base.)

## Ruled out

- **no-cache / no-remote tags:** none. Spawns report `tags: None`,
  `cacheable/remotable/remoteCacheable: True`.
- **Outputs embedding a timestamp or path:** `cp $< $@` / `cat $(SRCS) > $@`
  produced content digests identical to the sources (and identical across
  the two runs). Commands use execroot-relative paths.
- **`.bazelrc` differing between runs:** same workspace rc both times. The
  leak is the inherited *client* environment, not a rc change.
- **Stamping:** `--stamp` default is `false`; not set.
- **Disk cache under the output base, wiped by `clean`:** no. Cache is
  `/var/tmp/w3a-venue-bazel/bazel-out/disk-cache-repro`, a sibling of
  `ob-repro1`. File count 20 before and after `clean`; `diff` of AC key
  lists was empty.
- **Cache not looked up:** it was. Misses wrote new AC entries (20 → 35
  files). Once keys matched (after the fix), the summary said `disk cache hit`.
- **GC flags evicting entries:** no. `max_size=15G` vs a 172K cache;
  `max_age=14d`; `idle_delay=5m`; old AC keys still present after the miss.

`--incompatible_strict_action_env` defaulting to `false` is the cause that
remains.

## Fix

Added to the skeleton workspace `.bazelrc` (and, defensively, to
`policy/bazelrc.venue.fragment` and the rehearsal fragment):

```
common --incompatible_strict_action_env
```

This pins the action `PATH` to `/bin:/usr/bin:/usr/local/bin` and stops
inheriting the client environment. `cp` and `cat` still resolve.

## After — proof (11:36 ET)

Proof runs used a fresh `disk-cache-proof` and intentionally dirty client
PATH (`/tmp/does-not-exist-run1`, then `run2` + `/opt/also-not-real`, then
`run3`) so a PATH leak would still miss.

First build (fresh cache + `ob-proof1`):

```
INFO: 6 processes: 1 internal, 5 linux-sandbox.
INFO: Build completed successfully, 6 total actions
```

Action PATH in `proof1.json`: `/bin:/usr/bin:/usr/local/bin` (client PATH
ignored). `bazel clean` left the 20 cache files in place.

Rebuild after `bazel clean`, dirtier PATH:

```
INFO: 6 processes: 5 disk cache hit, 1 internal.
INFO: Build completed successfully, 6 total actions
```

Fresh output base `ob-proof2`, same disk cache, dirtier PATH again:

```
INFO: 6 processes: 5 disk cache hit, 1 internal.
INFO: Build completed successfully, 6 total actions
```

All 5 action digests were identical across proof 1/2/3. Each of proof 2
and proof 3 has `cacheHit: true` and `runner: disk cache hit` for
`//mini:core`, `//mini:java`, `//mini:python`, `//mini:go`, and `//mini:vs`.

This is still a rehearsal, not J venue proof. The prep gate stays not done
until the J receipt. If job W3-A-VENUE-INSTALL-2026-11-29 has not started,
stage from this tree so the venue second build can show the same hits.
