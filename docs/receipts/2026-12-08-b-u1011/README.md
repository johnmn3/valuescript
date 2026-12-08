# Units 10 and 11 (image-runner-REPORT §11) — the bars, measured

Branch `disp-1207/b-u1011` over main `0bb9c5dbd42`; the box's engine built from this tree's sources
(`cc -O2 -o out/build build.c && VS_HOST_CC=1 out/build`, 21 s); `VS_HOST_CC=1` (no wasmtime on this box). 2026-12-08, ET.

## Unit 11 — CRC caching in the packer

Bar: two packs byte-identical to an uncached pack (sha256 equal), full-set pack ≤ 10 s.

Full set: `git ls-files -s records` — 112,020 records; the jar 112,021 entries, 87,019,032 B.
Command: `vs run docs/image-runner/image_jar.vs pack-tree <tree> <list> <out.jar> <crc-cache>`, from an empty cache.

| run | tree | crc | total | sha256 |
|---|---|---|---|---|
| uncached (unit 11 as first committed, 7c0b135a434) | before the speed fix | 39,126 ms | 75,182 ms | `2757a97c…` |
| cached ×2, same | | 279 / 296 ms | 47,329 / 46,207 ms | `2757a97c…` |
| uncached, 87864246b01 | after | 36,766 ms | 44,892 ms | `2757a97c…` |
| cached ×3, 87864246b01 | | 0 ms (112,020 cached) | **9,196 / 9,394 / 9,346 ms** (process 9.76–9.82 s) | `2757a97c…` |

Byte identity: PASS (every jar `2757a97c9eae159c3fb7b9ec4b1967b6b1ca2db446ed4d90963b58dbccba81b4`, the first one written by
the zip64-store body before this change). The cache file the new `crc-lines` writes is byte-equal to the old writer's
(`cmp`). Time: PASS, margin ~0.6 s at load1 1.3–1.9; what is left is read (6.0–6.2 s: 112k file reads 1.8 s, the list
parse ~1.5 s, the sort, the cache walk) and the zip (3.1–3.2 s).

The first cut met the identity bar and missed the time (46–47 s): the CRC step fell 39 s → 0.3 s and left the rest.
A profile over the same set (scratch program, every new body compared equal to the current one in the same run) named
the producers — `read-crc-lines` 25.7 s, `zip64-store` 19.9 s, `crc-lines` 3.4 s, `list-row` 3.0 s — and the fix is
c34539ea0fc + 87864246b01 (one-leaf zip64-store, the cache walked beside the sorted entries, the cache rewritten only
when a line would change). `test/vs/build_jar_test.vs`: 90 passed, 0 failed.

## Unit 10 — a killed host kills its tree

Bar: `timeout 60 vs-aot … build … --link` leaves no `toolchain/byform-link` process and the lock is free after exit.

Probe (scratch, `probe_tree.vs`): one `host/proc-run` of `timeout -k 30 300 sleep 4711` — coreutils `timeout` makes its
own process group, as price-guard's around byform-link does — then `flock L timeout 15 vs-aot --host … probe.wasm`.

| engine | rc | `sleep 4711` left (at exit / +3 s) | lock L |
|---|---|---|---|
| this branch (THE TREE) | 124 | 0 / 0 | FREE |
| control: vs-k1's engine, no THE TREE | 124 | 1 / 1 | HELD |

The real path: `flock L timeout 60 bin/vs build --link <scratch>` with the build program warm (a `--plan` run first:
stale set 0). At 50 s the tree was the front's `vs-load --host` → vs-build's `vs-load --host`; after the kill: 0
byform-link, 0 vs-build, 0 vs-aot/vs-load, lock FREE (and the same 5 s later); `git status` clean.

NOT reached here: a kill while byform-link itself runs — the records check alone takes ~3.5 min of the build on this
box, so `timeout 60` lands before it; the orphaned-group case is the probe's, and the control shows it is the change.
Linux only (PR_SET_CHILD_SUBREAPER); a no-op elsewhere. Unit 10 is an ENGINE edit: it reaches users through the engine
pack.
