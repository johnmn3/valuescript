# W3-A box REHEARSAL note — 2026-11-29

This run is a **rehearsal on the grok box**, not venue proof.

- John, 11:26 AM ET: "Ignore that. Do your own jobs on your box."
- John, 11:28 AM ET: finish the box run, but label it a rehearsal, not venue proof. Do **not** mark job W3-A-VENUE-INSTALL-2026-11-29 superseded — it stays queued with Toby to run on J, the real venue.

Official policy paths remain J's: `/home/john/j/bazel-out/ob-vs-mini` (see `POLICY.md` in `docs/w3a-venue-prep/policy/`). Box-specific paths are only in this note and `bazelrc.rehearsal.fragment`.

## Box paths used for this rehearsal only

Biggest disk is `/dev/vdc` (128G, 120G free at 11:26 ET). `/` is not writable; `/workspace` and `/home/box` are on `/dev/vdb` (30G free). Writable path on vdc: `/var/tmp/w3a-venue-bazel/bazel-out`. Half of 120G free = 60G rehearsal ceiling.

- output base: `/var/tmp/w3a-venue-bazel/bazel-out/ob-vs-mini`
- output_user_root: `/var/tmp/w3a-venue-bazel/bazel-out/user-root`
- disk_cache / repo-cache / BAZELISK_HOME / bin: under the same tree
- `POLICY.md` (J paths) was copied beside the output base; this note holds the box paths

Rehearsal flags (not the J policy figures): disk cache 15G / 14d, `--jobs=2`, `-Xmx2g`. Load at start was high (load1 ~9–11 on 8 cpus); builds were tiny and used `--jobs=2`.

## Pins (verified on this box 11:27 ET)

- Bazelisk v1.31.0 linux-amd64 sha256 `37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1` (`sha256sum -c` OK)
- Bazel 8.9.0 linux-x86_64 sha256 `bc4b5efbaf8b1d85913fb0e6873e40e4d9b33244d30cbbbbcd1b7835d940f8fa`

## Commands and key output (11:29 ET)

### `bazel version` (scratch-hello, output_base `ob-hello`)

```
bazel --output_user_root=/var/tmp/w3a-venue-bazel/bazel-out/user-root \
      --output_base=/var/tmp/w3a-venue-bazel/bazel-out/ob-hello \
      --host_jvm_args=-Xmx2g --max_idle_secs=10800 version
```

Key lines: `Bazelisk version: v1.31.0` / `Build label: 8.9.0` / `Build time: Thu Nov 19 16:28:51 2026`

### Hello build

```
bazel … build --jobs=2 --repository_cache=…/repo-cache --disk_cache=…/disk-cache //:hello
cat bazel-bin/hello.txt
```

Key lines: `INFO: Build completed successfully, 2 total actions` / `Elapsed time: 3.167s` / `2 processes: 1 internal, 1 linux-sandbox.` / `hello.txt` contents: `hello`

### Miniature first build (`//mini/...`, 5 genrule stand-ins over §4.2 sources)

```
cd /var/tmp/w3a-venue-bazel/bazel-out/ws-mini   # .bazelrc.venue has rehearsal paths
bazel build //mini/...
```

Key lines: `INFO: Analyzed 5 targets (11 packages loaded, 18 targets configured).` / `INFO: Found 5 targets...` / `INFO: Elapsed time: 5.540s, Critical Path: 0.12s` / `INFO: 6 processes: 1 internal, 5 linux-sandbox.` / `INFO: Build completed successfully, 6 total actions`

These targets are genrule copies of the fixture sources (core.cljc, TimeFiles.java, mini_paths.py, minihttp.go, app.vs+unused.vs). They are stand-ins until rules_vs exists — not the three-way key-equality proof (W3-C).

### Miniature second build (same output base, no clean)

```
bazel build //mini/...
```

Key lines: `INFO: Analyzed 5 targets (0 packages loaded, 0 targets configured).` / `INFO: Elapsed time: 0.683s, Critical Path: 0.01s` / `INFO: 1 process: 1 internal.` / `INFO: Build completed successfully, 1 total action`

Nothing re-executed (local action cache / incremental). This is a second-build no-op, not a reported `disk cache hit` line.

### Disk-cache follow-up (not claimed as venue proof)

After `bazel clean` (disk_cache directory kept), a rebuild again reported `6 processes: 1 internal, 5 linux-sandbox` (1.554s), not disk-cache hits. A second attempt with a fresh output base and the same `--disk_cache` (confirmed on by `--announce_rc`) again reported `5 linux-sandbox`. The disk-cache dir had 39 files / 312K, so the flag wrote entries, but hits were not reported. Stopped after two misses of the same shape. Server shut down; `pgrep -fc A-server|BazelServer` → 0.

## Gate

Prep gate and Wave-3 gate remain **not done** until J's receipt for W3-A-VENUE-INSTALL-2026-11-29. This rehearsal does not replace that job. The J job is still pending with Toby.

## Disk-cache miss — root cause and fix (11:36 ET, still a rehearsal)

John 11:32 AM ET asked for the root cause of the misses above. Full write-up:
`DISK-CACHE-MISS.md`, logs under `rehearsal-logs/cache-miss/`.

Root cause: `--incompatible_strict_action_env` was off, so client `PATH`
leaked into every genrule action key. PATH changed between runs (repeated
`export PATH=.../bin:$PATH` plus Bazelisk's download-dir prepend). Execution
logs: commands, inputs, and output bytes were equal; only PATH and therefore
the action digest differed. `bazel clean` did not wipe the disk cache (sibling
of the output base, 20 files unchanged); GC did not evict (old AC keys stayed,
new keys were added). Genrules had no `no-cache`/`no-remote` tags; no stamp;
no timestamps in outputs.

Fix: `common --incompatible_strict_action_env` in the skeleton `.bazelrc` and
in `bazelrc.venue.fragment`. Action PATH pins to `/bin:/usr/bin:/usr/local/bin`.

Proof (fresh `disk-cache-proof`, client PATH deliberately dirtied between runs):

- first build: `INFO: 6 processes: 1 internal, 5 linux-sandbox.`
- after `bazel clean`: `INFO: 6 processes: 5 disk cache hit, 1 internal.`
- fresh output base, same cache: `INFO: 6 processes: 5 disk cache hit, 1 internal.`

Still not venue proof. Job W3-A-VENUE-INSTALL-2026-11-29 remains queued with Toby.
