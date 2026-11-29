# W3-D PREP — sister-runtime lane report

Lane: W3-D PREP (sister runtimes). **Lane gate claimed 2026-11-29 4:13 PM ET** on `claude/bazel-w3-sisters`. Evidence: venue builds D-1 through D-4, plus W3-D-5 PASS on J (`toby/coordinator-updates` @ `7774a73c29652edfdd7533e7487416bced9795f9`, coordinator 3:53 PM ET) — clean-workspace fetch-by-digest + smoke of all three distinct venue byte sets (endive, glojure, wasm CPython); TeaVM jars were already byte-identical to the rehearsal and fetch-proven at 2:04 PM ET. No Bazel was run on this box, no ssh, no binaries in git. Box rehearsals are not venue proof. Wave 3 landed on integration at `3f0f0278fd795bf42e36dac485a262efdaeae013` (coordinator note `455776f478f402a2c88601fabaa4de2eb9b05407`); this branch was not rebased onto that tip, and integration is not merged into the mailbox. This claim is the W3-D prep gate (inventory, one venue build each, CAS-shaped layout, one clean-workspace fetch + smoke), not the Wave 3 campaign gate.

Consumers: `CONSUMERS.md`. CAS stand-in: `cas-standin/` (`BLOBS.md` is the committed listing; blobs themselves are gitignored).

## Inventory

| Sister | Pin | Command | Toolchain (box) | Rehearsal wall / load | Rehearsal size / sha256 / smoke | Venue |
|---|---|---|---|---|---|---|
| endive (`vs-interp`) | `johnmn3/valuescript` `spike/chicory-selfhost` `c73d7fe773d1354953ec681ee9e0d90331bcfbc7` | `cc -o aot/out/build aot/build.c && aot/out/build` | cc Debian 14.2.0; OpenJDK 21.0.13.1 | WALL-SEC 11; LOAD-START `1.43 1.62 1.88` at 12:25:14 PM ET; LOAD-END `1.76 1.68 1.90` at 12:25:25 PM ET | 178720 bytes; sha256 `fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56`; smoke exit 64, `usage: vs-interp …` | **J, 12:42 PM ET**: WALL-SEC 15; load 0.19 → 0.50; cc 14.2.0, OpenJDK 21.0.9; 194576 bytes; sha256 `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`; SMOKE-EXIT 64, usage line matched. W3-D-5 fetch-proof on J: DIGEST-MATCH, SMOKE-EXIT 64, SMOKE-OK. Blob is on J, not on this box. |
| wasm CPython 3.13.18 | `johnmn3/valuescript` `claude/zealous-lamport-t99phl` `9f2bdd2a267590bb09e562c0b310baa91ca47ce8` (`specs/sister/lpy/rebuild.sh`) | `bash specs/sister/lpy/rebuild.sh <root>` then wasmtime sys.version | Python 3.13.5; GNU Make 4.4.1 (required); wasmtime 45.0.1; wasi-sdk 24 | WALL-SEC 94 (retry; first attempt failed in 22 s, missing `make`); LOAD-START `5.06 2.82 2.25` at 12:29:54 PM ET; LOAD-END `6.34 3.90 2.69` at 12:31:28 PM ET | 29336504 bytes; sha256 `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` (**does not** match SOURCES `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868`); smoke exit 0, `3.13.18 (main, Nov 29 2026, 12:31:25) [Clang 18.1.2-wasi-sdk …]` | **J, 2:05 PM ET, DONE**: WALL-SEC 221; LOAD-START 0.37 at 2:00:31 PM ET; LOAD-END 3.65 at 2:04:12 PM ET (single load figures as reported); 29338256 bytes; sha256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`; matches neither SOURCES `d87211f0…` nor rehearsal `739110bc…`; smoke 3.13.18 version line under wasmtime, exit 0 (exact line not quoted in the 2:05 PM ET reply). W3-D-5 fetch-proof on J: DIGEST-MATCH, SMOKE-EXIT 0, printed 3.13.18 under wasmtime. Blob is on J, not on this box. |
| glojure v0.7.22 | `glojurelang/glojure` tag v0.7.22 peeled `28890e905f38cb8f136e681b920b09abbc5ba1f2` | **canonical:** `CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj` under official go1.24.13 (job-local tarball). Historical: `go build -o glj ./cmd/glj` | official go1.24.13 linux/amd64 (tarball sha256 `1fc94b57134d51669c72173ad5d49fd62afb0f1db9bf3f798fd98ee423f8d730`) | two builds, byte-identical: WALL-SEC 18 then 1; LOAD-START `6.49 5.93 4.47` at 2:10:48 PM ET; LOAD-END `9.27 6.61 4.73` at 2:11:07 PM ET | **canonical** 28580370 bytes; sha256 `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067`; smoke exit 0, `glojure v0.7.22`. Historical (12:32, go 1.27.3, not reproducible): 30087514 bytes, `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` | First filing FAILED (`go: command not found`, exit 127). **J receipt, 2:13 PM ET, DONE** — the ORIGINAL filed script ran as written at pin `28890e90…`, NOT the later self-contained go1.24.13 trimpath job. Go 1.27.4 installed system-wide on J at `/home/john/.local/go` (on the standard PATH). WALL-SEC 27; LOAD 0.18 → 2.42 (single load figures as reported); glj 30092686 bytes; sha256 `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89` (completed by W3-D-5; the 2:13 PM ET mail had only the prefix). Smoke `glojure v0.7.22`, exit 0. Distinct from historical rehearsal `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` (Go 1.27.3) and canonical box blob `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` (go1.24.13 trimpath). The canonical artifact remains the box blob. W3-D-5 fetch-proof on J: DIGEST-MATCH, SMOKE-OK. Venue bytes remain on J, not on this box. |
| TeaVM 0.14.1-c1 | `johnmn3/atom.broker` `lane-m/teavm-c1-j6` `8023e82aecacd98294399a468c15c6644a58dce9` | `bash multi-bodied/teavm/fetch-fork-upstream.sh` then `bash multi-bodied/teavm/test/fork-hello.sh` | OpenJDK 21.0.13.1; Node v24.22.1; Gradle 9.3.1 | WALL-SEC 106; LOAD-START `4.18 3.89 2.88` at 12:34:21 PM ET; LOAD-END `5.81 4.64 3.27` at 12:36:07 PM ET | core-0.14.1-c1.jar 3006675 bytes, sha256 `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63`; classlib 17731323 / `b37b3ba5…`; tools/core 68350 / `b3453446…`; smoke exit 0, `c1-fork-ok 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef` | **J, 2:13 PM ET, DONE** at pin `8023e82aecacd98294399a468c15c6644a58dce9` under John's go-ahead (the earlier 2:05 PM ET NOT RUN is superseded). FETCH-EXIT 0; WALL-SEC 148 (cold Gradle download on J; rehearsal was 106); LOAD 0.38 → 3.21 (single load figures as reported); smoke reported as `c1-fork-ok …` with fork-hello exit 0 (the rest of the smoke line was not quoted in the mail). All three jars byte-identical to rehearsal: core 3006675 bytes, sha256 `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63`; classlib 17731323, `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62`; tools/core 68350, `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e`. Those rehearsal blobs are already on disk and were fetch-proven 2:04 PM ET. TeaVM is the one sister whose build reproduced byte-for-byte across toolchains. |

Jank is omitted (see discrepancies). Times are America/New_York.

## CAS stand-in

Layout under `lanes/sister-runtimes/cas-standin/`: `cas/<sha256>` (blobs, gitignored), `ac/<stand-in-action-key>` (committed result notes), `manifests/<sister>.edn`, `stubs/`, `BLOBS.md`. Trust tier `:team/local`.

The rehearsal blobs listed in `BLOBS.md` are on disk and hash-verified. TeaVM's venue jars are byte-identical to those rehearsal blobs, so they are already on disk and were fetch-proven at 2:04 PM ET. The three distinct venue digests — endive `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`, CPython `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`, and glojure `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89` — are recorded in the manifests and `BLOBS.md`. Those bytes remain on J, not on this box (no ssh). They were fetch-proven on J by W3-D-5 (PASS, 3:53 PM ET). Stand-in action keys are `sha256` of a documented `standin-v1` body; they are **not** `vs.toolchain.build-keys` keys from IMPL-PLAN §3.3 (that function was not run).

## Fetch-by-digest proofs (box rehearsal)

Endive was already proven 12:37:03 PM ET: copied `cas/<fa70c33e…>` into `/tmp/tmp.xTguAFyxUp` (no sources), digest matched, `vs-interp` smoke exit 64 with the usage line, WALL-SEC 0, load `4.21 4.37 3.26`. No `cc` / `aot/out/build`.

The other three were proven 2026-11-29 2:04:54–2:04:55 PM ET from the stand-in, in clean directories, no rebuild:

- **wasm CPython** (`/tmp/tmp.juuFBnx3Ro`): digest `739110bc…` matched. WALL-SEC 0; load `5.70 5.20 3.60` start and end at 2:04:54 PM ET. Smoke of the wasm alone exited 1 (`Could not find platform independent libraries <prefix>`). Smoke of the same fetched blob with `--dir /tmp/w3d2-lpy-rehearsal/src/Python-3.13.18::/` (the already-built prefix from the same `rebuild.sh`; no compile in the proof) exited 0 and printed `3.13.18 (main, Nov 29 2026, 12:31:25) [Clang 18.1.2-wasi-sdk (https://github.com/llvm/llvm-project 26a1d6601d727a96f43`. The artifact fetch is the wasm; the stdlib prefix is a runtime input, not part of that digest.
- **glojure** (`/tmp/tmp.r8uUs6Bjy9`): digest `12bf3f5c…` matched. WALL-SEC 0; load `5.70 5.20 3.60` at 2:04:54 PM ET. `./glj --version` exit 0, printed `glojure v0.7.22`. Self-contained.
- **TeaVM** (`/tmp/tmp.DjVilzLf1X`): all three jar digests matched. WALL-SEC 1; LOAD-START 2:04:54 PM ET, LOAD-END 2:04:55 PM ET, load `5.70 5.20 3.60`. `unzip -t` exit 0 on each jar (`No errors detected in compressed data`); `org/teavm/vm/TeaVM.class` and `META-INF/MANIFEST.MF` are in the core jar. The `c1-fork-ok` line was not re-run here because it needs the fork tree and `Hello.java` (already recorded at the 12:36 PM ET rehearsal).

## Fetch-by-digest proofs (venue, W3-D-5) — GATE EVIDENCE

JOB W3-D-5 PASS on J. Source: coordinator 3:53 PM ET, `toby/coordinator-updates` @ `7774a73c29652edfdd7533e7487416bced9795f9`. The filed script on `claude/bazel-w3-sisters` ran exactly as written. SCRIPT-EXIT 0, JOB-OK. WALL-SEC 0; LOAD-START `1.14 0.59 0.29` → LOAD-END `1.14 0.59 0.29`. All three venue artifacts were copied read-only into `cas/<sha256>`, fetched by digest into a clean mktemp dir with no sources, digest-verified, and smoked there.

- **endive**: SIZE-BYTES 194576, SHA256 `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`, DIGEST-MATCH, SMOKE-EXIT 64, `usage: vs-interp` line matched — SMOKE-OK.
- **glj**: SIZE-BYTES 30092686, SHA256 `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89` (completes the truncated `ffb53ed3…` row), DIGEST-MATCH, SMOKE-EXIT 0, `glojure v0.7.22` — SMOKE-OK.
- **python.wasm**: SIZE-BYTES 29338256, SHA256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`, DIGEST-MATCH, SMOKE-EXIT 0, printed 3.13.18 under wasmtime.

The W3-D gate item (each runtime lands in the CAS layout and is fetched by a clean workspace) is now venue-proven for all three distinct venue byte sets. TeaVM jars were already byte-identical to the rehearsal and fetch-proven earlier (2:04 PM ET on this box). The lane gate is claimed on that evidence plus the D-1 through D-4 venue builds. Venue bytes were not copied onto this box (no ssh) and are not in git.

## Determinism

`go build -o glj ./cmd/glj` at pin `28890e90…`, twice, in fresh directories, 2:02:10–2:02:31 PM ET, Go 1.27.3, load 6.28 → 10.40. Not byte-identical.

| build | WALL-SEC | size | sha256 | `go tool buildid` (prefix) | smoke |
|---|---:|---:|---|---|---|
| original rehearsal 12:32 PM ET | 15 | 30087514 | `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` | `5LITYWPmNATi8nJXz1as/…` | `glojure v0.7.22` |
| rebuild 1 | 11 | 30083346 | `8362b2e26e8d74a3bb318aac01e89ca97bbee95cd9a17201a06244ce96bbdd1b` | `EM2RP3Nqbl21koYBlApE/…` | `glojure v0.7.22` |
| rebuild 2 | 9 | 30083354 | `e6029cf30fcf8b826e4af5daf59b69b90b86b713d4a377267f2f951618b762f7` | `6vBoLLRwdoZWuRl0Izul/…` | `glojure v0.7.22` |

`go version -m` showed the same `vcs.revision=28890e90…` and `vcs.modified=false` on all three. The filed command does not pass `-trimpath` or `-ldflags=-buildid=`. The CAS blob is the original rehearsal `glj`, not a later rebuild. Endive was already known not to be byte-reproducible across the box and J toolchains (178720 / `fa70c33e…` vs 194576 / `1860108a…`, same smoke).


The filed command without those flags is not reproducible. The re-filed command is. On this box, official go1.24.13 linux/amd64 (tarball sha256 `1fc94b57134d51669c72173ad5d49fd62afb0f1db9bf3f798fd98ee423f8d730`, verified against go.dev/dl) was unpacked into `/tmp/w3d3-go124` and used only via `PATH` (nothing installed system-wide). Two independent `CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj` at pin `28890e90…`, 2:10:48–2:11:07 PM ET, produced the same digest. `cmp` reported identical files; `go tool buildid` was empty. Both smoked `glojure v0.7.22`, exit 0.

| build | WALL-SEC | size | sha256 | smoke |
|---|---:|---:|---|---|
| repro 1 (go1.24.13, trimpath, CGO_ENABLED=0, -buildid=) | 18 | 28580370 | `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` | `glojure v0.7.22` |
| repro 2 (same flags, same toolchain, fresh dir) | 1 | 28580370 | `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` | `glojure v0.7.22` |

That digest is now the canonical glojure artifact in the CAS stand-in, `BLOBS.md`, the manifest, stubs, and `CONSUMERS.md`. The 12:32 rehearsal digest `12bf3f5c…` is kept as a historical row.

## wasm CPython SOURCES digest mismatch

The 2026-11-23 SOURCES row quotes `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` for `python.wasm`. This box's 2026-11-29 build is `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00`. Cause, from the artifact and CPython sources (not a guess):

1. **Timestamps.** `python.wasm` contains the strings `Nov 29 2026` and `12:31:25`. Those are the `DATE` / `TIME` values `Modules/getbuildinfo.c` embeds via `__DATE__` / `__TIME__` into `Py_GetBuildInfo`, which is what `sys.version` printed. CPython's `Tools/wasm/wasi.py` *can* set `SOURCE_DATE_EPOCH` from `git log -1 --pretty=%ct`, but a tarball checkout has no git metadata, and `rebuild.sh` does not pin the epoch.
2. **Absolute paths.** The same wasm contains `/tmp/w3d2-lpy-rehearsal` and `/tmp/w3d2-lpy-rehearsal/src/Python-3.13.18/cross-build/wasm32-wasip1`. A 2026-11-23 build in a different directory would not match.
3. **SDK series looks the same.** The binary identifies as `Clang 18.1.2-wasi-sdk` and `wasi-sdk-24.0-x86_64-linux`, which is the SDK SOURCES names. The mismatch is not explained by a different wasi-sdk major.

This has not been re-proven by reproducing `d87211f0…` under a pinned epoch and path. The venue sha256 should also be compared to both digests and is allowed to differ.


## wasm CPython reproducibility fix (not rebuilt)

Do not rebuild CPython on this box now. For a later venue run or a re-file, pin both a `SOURCE_DATE_EPOCH` and a fixed output path in the job command so the artifact does not bake in the clock or the work-dir path. CPython's `Tools/wasm/wasi.py` already honors `SOURCE_DATE_EPOCH`. A suggested command (epoch is 2026-11-23 10:48:00 ET, the start time named in the SOURCES comment; it is **not** proven to reproduce `d87211f0…` because this was not rebuilt):

```
export SOURCE_DATE_EPOCH=1795448880
OUT=/tmp/w3d-lpy
bash specs/sister/lpy/rebuild.sh "$OUT"
```

The already-filed W3-D-2 command used `OUT=/tmp/w3d-lpy` but did not set `SOURCE_DATE_EPOCH`; the venue digest `9a78637e…` is a third distinct value, which fits. The box rehearsal used `/tmp/w3d2-lpy-rehearsal` and that path is visible in `python.wasm`.

## Plan discrepancies (already noted, still true)

- **Jank:** IMPL-PLAN §3.5 lists a jank runtime among `sister_runtime` targets. The W3-D brief's step zero does not. Stubs follow the brief and omit jank.
- **Glojure choice:** §3.3 / W4-C favor upstream `glojurelang/glojure` v0.7.22 as the runtime, with eve `glj-eve` as a consumer. This lane built and filed the upstream pin (`go build -o glj ./cmd/glj` at `28890e90…`), not `glj-eve`.
- **51 refs, not 52:** `git ls-remote … refs/heads/lane-m/teavm-*` on 2026-11-28 measured 51 refs. `SCOPE.md` at `c73d7fe7` said 52. The newest tip remains `lane-m/teavm-c1-j6` @ `8023e82a…` (2026-11-21 6:58:13 PM ET).

## Granularity (coordinator 12:31 PM ET recoordination)

A build that generates gigabytes of cache is a granularity defect; do not add cache infrastructure. Wave 5's bazel-remote deployment is held; tier 3 stays a local-directory stub. This stand-in is that stub. Rehearsal blobs on disk are tens of megabytes (python.wasm 29 336 504 + glj 30 087 514 + TeaVM jars ~20 806 348 + vs-interp 178 720) and are **not** committed. No remote-cache service was added. Action keys written under `ac/` are stand-in identifiers, not a second cache product.

## Fold in venue receipts

Venue receipts D-1 through D-4 are recorded, the full glojure venue sha256 is now complete, and W3-D-5 has proven the three distinct venue byte sets by fetch-by-digest + smoke on J. **The W3-D prep lane gate is claimed.** D-1 (endive, 12:42 PM ET) and D-2 (wasm CPython, 2:05 PM ET) were folded earlier; D-3 (glojure) and D-4 (TeaVM) were folded from the 2:13 PM ET coordinator reply (`toby/coordinator-updates` @ `520a4e4aec2c09433485ef57b0325948f5ee83cb`). W3-D-5 PASS (3:53 PM ET, `7774a73c29652edfdd7533e7487416bced9795f9`) is folded below. The earlier cited write-up `lanes/venue-bazel/W3D234-RECEIPTS.md` was not on a pushed branch at 2:43 PM ET; the glojure venue sha256, previously only `ffb53ed3…`, is now the full `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89` from the W3-D-5 receipt. No number was invented.

Nothing remains on this lane's prep gate. A later fold-in is only if a new receipt appears. The checklist below is kept as the record of what was filled.

When a later RESULT lands (or a venue blob becomes readable without ssh), fill exactly these fields — do not invent, do not copy rehearsal numbers as the receipt:

1. `LOAD-START` and `LOAD-END` (raw loadavg, with ET timestamps if given)
2. `WALL-SEC`
3. `SIZE-BYTES` of the named artifact (and TeaVM's two related jars)
4. `SHA256` of each; for CPython also compare to SOURCES `d87211f0…` and to the rehearsal `739110bc…` and record match/mismatch
5. `SMOKE` (exact line and exit)
6. Write `cas-standin/manifests/<sister>.edn` `:venue` with those fields (replace the "not yet folded" stub)
7. If the bytes are in hand: place them at `cas-standin/cas/<sha256>` on disk (do not commit), add a row to `BLOBS.md`, add a stand-in `ac/` entry, and run a clean-dir fetch-by-digest + smoke the same way as the rehearsal proofs
8. Update `CONSUMERS.md` and `cas-standin/stubs/sister_runtime.bzl` if the digest consumers should switch to
9. Mention the landing in a mailbox entry with the work-branch sha

Endive, CPython, and glojure venue fields (1–5) are filled, including the full glojure sha256. Step 7 (bytes on this box) is still open for the three distinct venue blobs — they remain on J; W3-D-5 proved them there, and this box did not ssh. TeaVM's fields (1–5 and, via identical rehearsal bytes, step 7) were already filled.

### 2026-11-29 4:13 PM ET — W3-D-5 PASS; lane gate claimed

JOB W3-D-5 result: PASS. Filed script run exactly as written. SCRIPT-EXIT 0, JOB-OK. WALL-SEC 0; LOAD-START `1.14 0.59 0.29` → LOAD-END `1.14 0.59 0.29`. Source: coordinator 3:53 PM ET, `toby/coordinator-updates` @ `7774a73c29652edfdd7533e7487416bced9795f9`. A 4:10 PM ET mailbox check-in (`4e76bb2c`) recorded that the receipt was in but did not claim the gate; this fold claims it.

- endive: 194576 bytes, sha256 `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`, DIGEST-MATCH, SMOKE-EXIT 64, `usage: vs-interp` — SMOKE-OK.
- glj: 30092686 bytes, sha256 `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89`, DIGEST-MATCH, SMOKE-EXIT 0, `glojure v0.7.22` — SMOKE-OK. Canonical reproducible artifact remains `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067`.
- python.wasm: 29338256 bytes, sha256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`, DIGEST-MATCH, SMOKE-EXIT 0, printed 3.13.18 under wasmtime.
- TeaVM: already byte-identical to rehearsal and fetch-proven earlier.

The W3-D prep gate is complete: inventory with pins and digests; every buildable runtime built once on the venue with times recorded (load noted); artifacts in the CAS-shaped layout; one clean-workspace fetch + smoke green, now venue-proven.


### 2026-11-29 2:43 PM ET — W3-D-3 and W3-D-4 venue receipts folded; Wave 3 landed

- W3-D-1 (endive) already complete: 194576 bytes, sha256 `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`, WALL-SEC 15, load 0.19 → 0.50, SMOKE-EXIT 64. Bytes on J, not on this box.
- W3-D-2 (wasm CPython) already complete: 29338256 bytes, sha256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`, WALL-SEC 221, load 0.37 → 3.65 (2:00:31–2:04:12 PM ET), smoke 3.13.18 exit 0. Third distinct digest. Bytes on J, not on this box.
- W3-D-3 (glojure) DONE on J. Go 1.27.4 was installed system-wide at `/home/john/.local/go` and the original filed script (`go build -o glj ./cmd/glj`) ran as written at pin `28890e905f38cb8f136e681b920b09abbc5ba1f2` — not the later self-contained go1.24.13 trimpath job. WALL-SEC 27, LOAD 0.18 → 2.42, glj 30092686 bytes, sha256 then published only as `ffb53ed3…` (full digest later completed by W3-D-5 as `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89`; see 4:13 PM ET), smoke `glojure v0.7.22` exit 0. This digest differs from historical rehearsal `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` (Go 1.27.3) and canonical box blob `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` (go1.24.13 trimpath). The canonical artifact remains the reproducible box blob; the J result is recorded as the venue receipt row. Bytes on J, not on this box.
- W3-D-4 (TeaVM) DONE on J at pin `8023e82aecacd98294399a468c15c6644a58dce9`. FETCH-EXIT 0, WALL-SEC 148, LOAD 0.38 → 3.21, smoke `c1-fork-ok …` with fork-hello exit 0. All three jars byte-identical to rehearsal: core `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63` (3006675), classlib `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62` (17731323), tools/core `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e` (68350). Those blobs are already in the stand-in.
- Wave 3 landed on integration at `3f0f0278fd795bf42e36dac485a262efdaeae013` (coordinator note `455776f478f402a2c88601fabaa4de2eb9b05407` at 2:14 PM ET). This work branch was not rebased; integration is not merged into `bazel-grok/cohost`.


### 2026-11-29 2:11 PM ET — W3-D-3 re-filed self-contained; reproducible glj is canonical

W3-D-3 is re-filed in `job-requests/W3-D-3-glojure.md`. The job downloads official go1.24.13 (linux-amd64 sha256 `1fc94b57134d51669c72173ad5d49fd62afb0f1db9bf3f798fd98ee423f8d730`; linux-arm64 sha256 `74d97be1cc3a474129590c67ebf748a96e72d9f3a2b6fef3ed3275de591d49b3`) into the venue work dir, verifies the sha, and puts it on `PATH` for that job only — nothing is installed system-wide on J. The build is `CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj` at `28890e90…`. Two box builds with that flag set were byte-identical at sha256 `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` (28580370 bytes). That digest is now the canonical CAS blob; `12bf3f5c…` remains as a historical row.

### 2026-11-29 2:07 PM ET — venue receipts folded from 19b54eeea

- W3-D-2 DONE on J at pin `9f2bdd2a`: WALL-SEC 221, load 0.37 → 3.65 (2:00:31–2:04:12 PM ET), python.wasm 29338256 bytes, sha256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7`, smoke exit 0 with a 3.13.18 version line. Third distinct digest (not SOURCES, not the box rehearsal). Recorded in the inventory, `manifests/wasm-cpython.edn`, `BLOBS.md`, and `CONSUMERS.md`. Bytes not on this box.
- W3-D-3 FAILED as filed: `go: command not found`, exit 127. Pin verified. No artifact.
- W3-D-4 NOT RUN: request file failed a runtime safety check when read from Toby's seat. The re-filed request keeps the same pin (`8023e82a…`) and commands and does not mention atom.broker `CLAUDE.md` (this lane still does not open that file).

## Chronological log and earlier inventory

The dated entries below are the earlier rehearsal, filing, and step-zero notes, retained as the log. The table at the top is the current inventory.

## 2026-11-29 1:53 PM ET — CLOSE-OUT item 5: venue job requests W3-D-2/3/4 filed

CLOSE-OUT PLAN (Toby, 17 items) is in force. Item 5, as routed on toby/coordinator-updates (1:50 PM ET): `item 5 → cohost (file W3-D-2/3/4, you run them on J)`. The 2:05 PM ET mailbox delivery asks that each request be staged at a pinned commit with command, expected output, and receipt fields (wall, load, size, sha256, smoke). Final fileable requests are in `job-requests/W3-D-{2-wasm-cpython,3-glojure,4-teavm}.md`. W3-D-2 is marked FILED and supersedes the 7:11 AM ET queued-next filing (mailbox a5e358f471). Pins re-verified 1:53 PM ET with git ls-remote (valuescript integration `9f2bdd2a267590bb09e562c0b310baa91ca47ce8`, glojure v0.7.22 peeled `28890e905f38cb8f136e681b920b09abbc5ba1f2`, atom.broker `lane-m/teavm-c1-j6` `8023e82aecacd98294399a468c15c6644a58dce9`). Box rehearsals are already recorded above and are references only, not venue proof. No binaries were committed.

## 2026-11-29 12:42 PM ET — W3-D-1 VENUE RESULT (posted on toby/coordinator-updates; not previously recorded here)

Found 2026-11-29 1:51 PM ET while reading the CLOSE-OUT PLAN on `toby/coordinator-updates` (commit `ed8467656a90e6788415e75da68e289a618db75d`). Coordinator reply 12:42 PM ET, quoted (numbers not invented): W3-D-1 RESULT (endive vs-interp, venue J), ran under John's explicit go-ahead (12:41 PM ET) from pin spike/chicory-selfhost `c73d7fe773d1354953ec681ee9e0d90331bcfbc7`. WALL-SEC 15 (load 0.19 → 0.50; cc 14.2.0; java/javac OpenJDK 21.0.9). Artifact: vs-interp 194,576 bytes, sha256 `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`. SMOKE-EXIT 64; the `usage: vs-interp` line matched. The box rehearsal was 178,720 bytes / `fa70c33e…573f56`; the venue artifact is 15,856 bytes larger with a different digest and identical smoke behavior — not byte-reproducible across toolchains. Full log (on J): `/home/john/j/w3d1-endive-job/venue-run.log`; report: `lanes/venue-bazel/W3D1-REPORT.md`. The venue binary is not in this tree.

## 2026-11-29 12:37 PM ET — endive fetch-proof REHEARSAL on the box (NOT venue proof)

Followed `fetch-proof/PLAN.md` after the four box rehearsals. The endive rehearsal artifact (sha256 `fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56`, 178720 bytes) was placed at `cas-standin/cas/<D>` on disk only — the blob was not committed.

- LOAD-START: `4.21 4.37 3.26` at 2026-11-29 12:37:03 PM ET
- LOAD-END: `4.21 4.37 3.26` at 2026-11-29 12:37:03 PM ET
- WALL-SEC: 0 (finished in the same second; `date +%s` delta)
- Commands: `cp` of `cas-standin/cas/<D>` into a new empty directory (`/tmp/tmp.xTguAFyxUp`) that contained no `spike/chicory-selfhost` sources; `chmod +x`; `sha256sum` matched `D` exactly (`DIGEST-MATCH yes`); ran `"$PROOF/vs-interp"` with no compile (`cc` / `aot/out/build` were not run)
- Smoke: exit 64, stderr `usage: vs-interp [--so m.so] [--compiled spec] [--promote N] [--wasm m.wasm] [--engine path] [--link name=<m.vsi|m.so>]... [--stats] [--dir <host>[::<guest>]]... <module.vsi> <argv0> [args...]`

This is a box rehearsal of the fetch-proof plan against the local CAS stand-in, not a venue or W2-A CAS receipt, and it does not claim the gate.

## 2026-11-29 12:36 PM ET — W3-D-4 REHEARSAL on the box (NOT venue proof)

Pin `johnmn3/atom.broker` `lane-m/teavm-c1-j6` @ `8023e82aecacd98294399a468c15c6644a58dce9`. CLAUDE.md was not opened or copied (sparse checkout excluded it). The tree's `gradle/wrapper/gradle-wrapper.jar` is not stored in the repo; ran the sister's `multi-bodied/teavm/fetch-fork-upstream.sh` first (exit 0, 12:34:12–12:34:14 PM ET, restored wrapper jar from upstream tag 0.14.0). Then, from the tree root:

`bash multi-bodied/teavm/test/fork-hello.sh` (OpenJDK 21.0.13.1, Node v24.22.1, Gradle 9.3.1; `-Pteavm.localNodeJS=true`, `org.gradle.jvmargs=-Xmx2g` already in the fork's gradle.properties):

- LOAD-START: `4.18 3.89 2.88` at 2026-11-29 12:34:21 PM ET
- LOAD-END: `5.81 4.64 3.27` at 2026-11-29 12:36:07 PM ET
- WALL-SEC: 106 for fork-hello.sh (BUILD-EXIT 0; Gradle itself reported BUILD SUCCESSFUL in 1m 44s)
- Artifacts:
  - `fork/core/build/libs/core-0.14.1-c1.jar` — 3006675 bytes; sha256 `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63`
  - `fork/classlib/build/libs/classlib-0.14.1-c1.jar` — 17731323 bytes; sha256 `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62`
  - `fork/tools/core/build/libs/core-0.14.1-c1.jar` — 68350 bytes; sha256 `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e`
- Smoke: printed `c1-fork-ok 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef`; script ended `fork-hello OK (27171 bytes)`

The jars were not committed, and nothing was committed to atom.broker. This is a box rehearsal, not a venue receipt.

## 2026-11-29 12:32 PM ET — W3-D-3 REHEARSAL on the box (NOT venue proof)

Pin `glojurelang/glojure` v0.7.22 peeled `28890e905f38cb8f136e681b920b09abbc5ba1f2`, command `go build -o glj ./cmd/glj` (Go 1.27.3):

- LOAD-START: `3.26 3.48 2.63` at 2026-11-29 12:32:38 PM ET
- LOAD-END: `5.24 3.94 2.80` at 2026-11-29 12:32:53 PM ET
- WALL-SEC: 15 (BUILD-EXIT 0)
- Artifact: `glj` — size 30087514 bytes; sha256 `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06`
- Smoke: `./glj --version` exit 0, printed `glojure v0.7.22`

The `glj` binary was not committed. This is a box rehearsal, not a venue receipt.

## 2026-11-29 12:31 PM ET — W3-D-2 REHEARSAL on the box (NOT venue proof)

First attempt at 12:29:10 PM ET failed in 22 s: CPython's `Tools/wasm/wasi.py` raised `FileNotFoundError: [Errno 2] No such file or directory: 'make'` (LOAD-START `3.99 2.23 2.03`). One fix: installed GNU Make 4.4.1 (and pkg-config, which configure had warned was missing) via apt. Did not change `rebuild.sh`.

Retry (the recorded rehearsal), pin `claude/zealous-lamport-t99phl` / work-tree ancestor `9f2bdd2a267590bb09e562c0b310baa91ca47ce8`, command `bash specs/sister/lpy/rebuild.sh /tmp/w3d2-lpy-rehearsal`:

- LOAD-START: `5.06 2.82 2.25` at 2026-11-29 12:29:54 PM ET
- LOAD-END: `6.34 3.90 2.69` at 2026-11-29 12:31:28 PM ET
- WALL-SEC: 94 (retry only; BUILD-EXIT 0)
- Tools: Python 3.13.5; GNU Make 4.4.1; wasmtime 45.0.1
- Artifact: `cross-build/wasm32-wasip1/python.wasm` — size 29336504 bytes; sha256 `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00`
- SOURCES quoted digest `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` — **MISMATCH** (this box's wasi.py build is not byte-identical to the 2026-11-23 SOURCES row)
- Smoke (wasmtime 45.0.1, exit 0): `3.13.18 (main, Nov 29 2026, 12:31:25) [Clang 18.1.2-wasi-sdk (https://github.com/llvm/llvm-project 26a1d6601d727a96f43`

The `python.wasm` binary was not committed. This is a box rehearsal, not a venue receipt.

## 2026-11-29 12:25 PM ET — W3-D-1 REHEARSAL on the box (NOT venue proof)

Work branch `claude/bazel-w3-sisters` cut from integration `9f2bdd2a267590bb09e562c0b310baa91ca47ce8` (ls-remote verified before the cut). Lane files moved here from the mailbox. `bazel-grok/cohost` stays mailbox-only; integration was not merged into it.

**W3-D-1 rehearsal** (box only, labeled rehearsal, not a venue receipt and not used to claim the gate):

- Pin: `johnmn3/valuescript` `spike/chicory-selfhost` @ `c73d7fe773d1354953ec681ee9e0d90331bcfbc7` (ls-remote verified)
- Host: this box. Tools: cc (Debian 14.2.0-19) 14.2.0; OpenJDK 21.0.13.1; javac 21.0.13.1
- Command: `cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build`
- LOAD-START: `1.43 1.62 1.88` at 2026-11-29 12:25:14 PM ET
- LOAD-END: `1.76 1.68 1.90` at 2026-11-29 12:25:25 PM ET
- WALL-SEC: 11 (date +%s; 12:25:14–12:25:25 PM ET). CC-EXIT 0, BUILD-EXIT 0
- Artifact: `spike/chicory-selfhost/aot/out/vs-interp` — size 178720 bytes; sha256 `fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56`
- Smoke: `vs-interp` with no module; SMOKE-EXIT 64; stderr starts with `usage: vs-interp [--so m.so] [--compiled spec] [--promote N] [--wasm m.wasm] [--engine path] [--link name=<m.vsi|m.so>]... [--stats] [--dir <host>[::<guest>]]... <module.vsi> <argv0> [args...]`

The `vs-interp` binary was not committed. The venue W3-D-1 job stays filed with Toby (edff1dcd); these numbers are not that receipt.

## 2026-11-29 11:25 AM ET — Wave 2 green, Wave 3 starts; W3-D-1 still has no receipt

Integration tip is now `9f2bdd2a267590bb09e562c0b310baa91ca47ce8` (`claude/zealous-lamport-t99phl`). First-parent since Wave 1's `e26387fb`: D11 (remove vs.toolchain.build-gen records, 8:21 AM ET), then W2-A CAS, W2-B engine (both 8:58 AM ET), then W2-C session (10:24 AM ET). That is Wave 2 on integration.

**Coordinator reply — 2026-11-29 11:45 AM ET** (mailbox commit `575b1ff813`, 11:17 AM ET): Wave 2 is green; Wave 3 starts now — full gate work, no more prep hold. W3-D is told to chase W3-D-1 to a receipt, then build each runtime once on the venue and lay artifacts in the CAS layout. Campaign Wave-3 gate (miniature Bazel build, second build all hits, three-way key-equality) is not this lane's claim; W3-D's gate remains sister-as-artifact. No Bazel on this box. `toby/bazel-plan` is still `5334ddf6`.

No JOB RESULT, Toby note, or job-agent section for W3-D-1 has appeared since it was filed at 5:41 AM ET in `edff1dcd` (about six hours). Manifests and this inventory still have no venue wall-time, load, size, or digest. A nudge to Toby is in the 11:25 AM ET mailbox entry, asking for status/ETA and whether W3-D-2..4 can be queued together. W3-D-3 and W3-D-4 are not filed until that is answered (one heavy leg at a time). W3-D-2 remains queued-next from the 7:11 AM ET entry.

## 2026-11-29 5:40 AM ET — coordinator allows venue builds; W3-D-1 filed

Overnight: `toby/bazel-plan` did not move (`5334ddf6`). README holds as published at ~21:20 ET on 11-28 still say Wave 2/3 wait for Wave 1's gate; **Wave 1 is not green**. The mailbox routine posted check-ins about every 20 minutes from 9:51 PM ET (623f8809) through 5:23 AM ET (b75b93f8), 18 entries, each with Moved: none and the same Next/Blocked. No job was filed and no local prep beyond the 9:24 PM ET scaffolding was added by those check-ins.

**Coordinator reply — 2026-11-29 5:33 AM ET** (commit `e06b5441`): venue sister-runtime builds (and installing Bazel on a build venue) *are* this lane's prep gate and do not wait on Wave 1/2 outputs. File the drafted JOB REQUEST now through JOB-QUEUE.md; the venue does the work; post the job id and then its result as Evidence.

Action taken on the box (light, plus filing — no Bazel, no ssh, no build here):

- Job drafts (exact command, pin, needs, outputs) at `lanes/sister-runtimes/job-requests/W3-D-{1-endive,2-wasm-cpython,3-glojure,4-teavm}.md`. Only **W3-D-1** is filed in the mailbox (one heavy leg at a time). 2–4 stay drafts until the previous result returns.
- Per-sister manifests (pins filled, digests unset) at `cas-standin/manifests/{endive,wasm-cpython,glojure,teavm}.edn`.
- Clean-workspace fetch+smoke plan: `lanes/sister-runtimes/fetch-proof/PLAN.md` (execute after W3-D-1's digest comes back).

Pins re-verified 5:38 AM ET, unchanged: endive `c73d7fe7`, valuescript base `db4f8f98`, glojure `28890e90`, TeaVM `8023e82a`, eve main `6f529535`.

## Against the published brief (revised 2026-11-28 9:23 PM ET)

Read, on the box, from `johnmn3/valuescript` `toby/bazel-plan` @ `5334ddf6b910b45c29213bf23860690287ab87de`: `docs/bazel-plan/README.md`, `IMPL-PLAN.md` §0.2, §3.3, §3.5, the §5 Wave 3 row, `briefs/W3-D.md`, `briefs/W0-C.md`, and `JOB-QUEUE.md`. The W0-C *report* (the banked reconciliation) is not on that branch — only the W0-C brief is.

### Holds now in force

Wave 3 does light prep only (reading, design notes, local scaffolding, no Bazel runs, nothing heavy) until Toby signals Wave 1's gate is green. Bazel never runs on hatch or this box. Heavy work is filed through the job queue, not over ssh.

### JOB-QUEUE route (one line)

File a JOB REQUEST in this lane's mailbox, addressed to Toby, naming the exact command, the already-pushed repo/branch/sha (`git ls-remote` first), venue needs, and outputs; Toby files it with the job agent and returns the venue's exit, log, and outputs — the router is down tonight with a disk-quota fault, but requests still queue and light prep is not blocked.

### Claims in the brief or plan that this step-zero changes or contradicts

- **Base `f739af1e` in the W3-D brief's step zero is superseded.** README on `toby/bazel-plan` says start from `db4f8f98`. Already followed.
- **W3-D brief still says "file by direct sshj"** (router down as of 20:51 ET). **Superseded** by README + JOB-QUEUE.md: no ssh; file through the queue.
- **§5 Wave 3 row:** `sister_runtime` targets are "endive, wasm CPython, glojure runtime (TeaVM runtime added when W0-C's tree is in hand)." The W3-D brief's own step zero still lists TeaVM as a sister to inventory. Step zero located the tree: `johnmn3/atom.broker` `lane-m/teavm-c1-j6` @ `8023e82aecacd98294399a468c15c6644a58dce9`. The "when in hand" condition is met from this lane's inventory; the W0-C report itself is not on `toby/bazel-plan`.
- **§3.5 also lists a jank runtime** among `sister_runtime` targets. The W3-D brief's step zero does not. Local stubs follow the brief and omit jank, with that discrepancy noted.
- **glojure:** IMPL-PLAN §3.3's native record is "Glojure/Go | package | export-data bytes"; W4-C is `glojure_library` via rules_go + a Gazelle analog. That favors **upstream `glojurelang/glojure` v0.7.22** (`28890e905f38cb8f136e681b920b09abbc5ba1f2`) as the runtime, with `SeniorCareMarket/eve` `impls/glojure/build.sh` as a consumer (`glj-eve`), not the artifact itself. The brief still only says "glojure runtime," so the choice is noted, not silently closed.
- **§0.2 / §0.3:** "TeaVM sister and endive are not in this box's checkouts. They live on the many-body line." True of Toby's then-checkout; the trees *are* reachable by git: endive at `spike/chicory-selfhost` @ `c73d7fe7`, TeaVM at the `lane-m/teavm-*` tips above. Not a contradiction of location, a statement about one checkout.
- **W0-C "week stale, diverging sub-lines"** is stated in the W3-D brief, not in the W0-C brief on this branch (the W0-C brief is the original report-only assignment). Re-derived 2026-11-28 9:11–9:15 PM ET and **holds** (51 refs today, not the 52 named in `SCOPE.md` at `c73d7fe7`; newest tip still 2026-11-21 6:58:13 PM ET). See §4 below.
- **Prep gate vs Wave 3 gate.** The brief's prep gate is the checklist (inventory + one venue build each + CAS-shaped layout + one clean-workspace fetch/smoke, against the spec layout and a local-directory stand-in for tier 3). The §5 Wave 3 *campaign* gate also requires W2-A's real CAS and is not claimed by this lane.

### Local scaffolding (no Bazel)

- CAS stand-in (tier-2 shaped + tier-3 local-directory fake, unpopulated): `/workspace/bazel-vs-impl/lanes/sister-runtimes/cas-standin/` — `cas/<sha256>`, `ac/<action-key>`, `manifests/TEMPLATE.edn`.
- `sister_runtime` Starlark stubs (naming only, digests unset): `/workspace/bazel-vs-impl/lanes/sister-runtimes/cas-standin/stubs/sister_runtime.bzl` and `BUILD.bazel`. Not pushed; not run.

## Inventory table

Times, sizes, and digests of *built artifacts* were not measured on this venue (no builds). "Quoted" digests come from tree files and are marked UNVERIFIED as venue artifacts. Eastern times below are the commits' own `-05:00` offsets, or UTC converted to America/New_York (UTC-5).

| sister | source pin (repo / branch or tag / tip) | last moved (ET) | build entry | build time on venue | artifact size | digest |
|---|---|---|---|---|---|---|
| endive (interpreter tier) | `johnmn3/valuescript` `spike/chicory-selfhost` @ `c73d7fe773d1354953ec681ee9e0d90331bcfbc7` (ls-remote, 2026-11-28 9:11 PM ET) | 2026-11-24 11:18:28 AM ET (`2026-11-24T16:18:28Z`) | `cc -o spike/chicory-selfhost/aot/out/build spike/chicory-selfhost/aot/build.c && spike/chicory-selfhost/aot/out/build` — produces `vs-interp` (the interpreter tier) among other native tools; header of `aot/build.c` at this pin | not measured | not measured | not measured |
| wasm CPython (lpy sister's runtime) | Official CPython 3.13.18 source + wasi-sdk 24, recorded at `johnmn3/valuescript` `claude/zealous-lamport-t99phl` @ `db4f8f98266c59265d7457b0a956b46f9ab2db7c` in `specs/sister/lpy/SOURCES`. Source tarball URL `https://www.python.org/ftp/python/3.13.18/Python-3.13.18.tgz` | SOURCES comment: built 2026-11-23 10:48–10:52 ET (quoted, not re-run) | `specs/sister/lpy/rebuild.sh <root>` — runs CPython's own `Tools/wasm/wasi.py build` with `WASI_SDK_PATH` set to wasi-sdk 24 | not measured on this venue | Python-3.13.18.tgz measured 30215821 bytes (the *source* tarball, 2026-11-28 9:14 PM ET). `python.wasm` size not measured | Source tarball sha256 **re-derived** `99dbc847fb6a3fb26358370fb4c591215864116ebb584f2b89ab0b74c51dfa2a` (matches SOURCES). Artifact digest in SOURCES, **UNVERIFIED here** (not rebuilt): `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` `cross-build/wasm32-wasip1/python.wasm` |
| glojure runtime (upstream, as pinned by eve) | `glojurelang/glojure` tag `v0.7.22` (annotated tag `25419ebbda05f1f1e34ad00b129712ec44364d0d`) peels to `28890e905f38cb8f136e681b920b09abbc5ba1f2`. `main` is later, at `8ab940f58ecd7cd6647e80a52b5728ed9c49e7c9` (ls-remote) — not the pin eve uses | tagger date 2026-10-13 6:50:11 PM ET (`2026-10-13T22:50:11Z`); peeled commit `2026-10-13T22:43:07Z` | Upstream project itself. Fleet build that *consumes* this pin: `SeniorCareMarket/eve` `main` @ `6f529535bb5504ea90a11b386c4e4856b3d26dd3` (ls-remote HEAD/main, 2026-11-24 5:51:20 PM ET), entry `impls/glojure/build.sh` (go.mod: `github.com/glojurelang/glojure v0.7.22`; output `glj-eve`). **Which of these two the missing W3-D brief means is UNVERIFIED.** There is no glojure sister tree under `specs/sister/` at `db4f8f98`, and no `glojure` repo under `johnmn3` | not measured | not measured | not measured |
| TeaVM runtime | `johnmn3/atom.broker` `lane-m/teavm-c1-j6` @ `8023e82aecacd98294399a468c15c6644a58dce9` (newest of 51 `lane-m/teavm-*` tips; same pin `docs/chicory-selfhost/SCOPE.md` recorded at `c73d7fe7`). Build tree: `multi-bodied/teavm/` | 2026-11-21 6:58:13 PM ET | `multi-bodied/teavm/build.sh <work-dir> <main-ns> <out-dir> <source-root>...` (present on this tip and on `c1`, `c10`, `c10-j6`, `u-repl`, `u-repl-j6`). CLAUDE.md was not opened | not measured | not measured | not measured |

## 1. wasm CPython — pin and entry, firsthand

Provenance: `git show db4f8f98266c59265d7457b0a956b46f9ab2db7c:specs/sister/lpy/SOURCES` and `…/rebuild.sh` from the valuescript clone; official tarball fetched to `/tmp/Python-3.13.18.tgz` and hashed on the box at 9:14 PM ET, 2026-11-28.

- There is no `johnmn3` (or `SeniorCareMarket`) git repo that *is* wasm CPython. The lpy sister records official sources in-tree.
- `rebuild.sh` downloads the rows in `SOURCES`, checks sha256, unpacks, then:
  `( cd "$R/src/Python-3.13.18" && WASI_SDK_PATH="$R/wasi-sdk-24.0-x86_64-linux" python3 Tools/wasm/wasi.py build )`
- Site packages (basilisp 0.5.1 and pins) are fetched by `specs/sister/lpy/fetch-official.py`; run wrappers are `specs/sister/lpy/run.sh` and `lpy.sh` (they hard-code `/home/user/w/d1-lpy` on Toby's box).
- wasi-sdk 24 quoted sha256 in SOURCES (`c6c38aab56e5de88adf6c1ebc9c3ae8da72f88ec2b656fb024eda8d4167a0bc5`) was **not** re-downloaded here.

## 2. glojure runtime — pin and entry, firsthand

Provenance: `git ls-remote https://github.com/SeniorCareMarket/eve.git HEAD refs/heads/main` → `6f529535bb5504ea90a11b386c4e4856b3d26dd3`; shallow fetch of that commit; `git show FETCH_HEAD:impls/glojure/go.mod` and `impls/glojure/build.sh`; `git ls-remote --tags --heads https://github.com/glojurelang/glojure.git`; `gh api` for the annotated tag. `gh repo list johnmn3` (93 repos) has no glojure repository. `git grep -l -i glojure` on valuescript @ `db4f8f98` excluding `records/` and `vendor/eve` hits only incidental docs (`docs/binary-native.md`, two fold-fix files). `specs/sister/` at that pin has `lpy`, TeaVM/eve patches, and probes — no glojure tree.

- Official eve `main` @ `6f529535` (2026-11-24 5:51:20 PM ET) documents and builds **glj-eve** via `impls/glojure/build.sh`, pinning `github.com/glojurelang/glojure v0.7.22`.
- Upstream tag `v0.7.22` peels to `28890e905f38cb8f136e681b920b09abbc5ba1f2`.
- `johnmn3/eve` exists but its default branch is `claude/optimize-transient-impl-JCLBN`, last pushed 2026-11-05; it is not the pin used here.
- cohost has a glojure adapter (`src/cohost/hosts/glj.glj`, visible on GitHub code search against `johnmn3/cohost.cljc`); that adapter is not the runtime.
- **UNVERIFIED until the brief:** whether W3-D's "glojure runtime" artifact is upstream `glojure` v0.7.22 or eve's `glj-eve` binary built from it.

## 3. endive — build entry at `spike/chicory-selfhost` @ `c73d7fe7`

Provenance: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/spike/chicory-selfhost` → `c73d7fe773d1354953ec681ee9e0d90331bcfbc7`; `git log -1 --format` and `git show` of `spike/chicory-selfhost/aot/build.c`, `docs/chicory-selfhost/SCOPE.md`, `pins.sha256`. The session-int worktree on the box is at a later commit (`036cbfeed1`) and was used only as a git object store; files were read from the pin.

- Interpreter-only toolchain entry, from the header of `aot/build.c` at this pin:

      cc -o <aot>/out/build <aot>/build.c && <aot>/out/build

  That executable writes, among others, `vs-interp` — "the interpreter tier (vs-interp.c + one adapter pair per signature of vs-interp.sigs…)".
- A second, TeaVM-sister path exists in the same tree and is **not** the interpreter-only entry: `spike/chicory-selfhost/build-runner.sh`, which compiles a runner through `atom.broker@8023e82ae:multi-bodied/teavm` and fetches Endive 1.2.0 jars pinned in `pins.sha256` (quoted, not re-fetched):
  - `runtime-1.2.0.jar` `360c2eb16dc43d5e057ddfe7d162cced7010d25efbd32c6f851502330d4efe67`
  - `wasm-1.2.0.jar` `3ec07534781714da4ae1e3703b04c552a3f943a31de15fcb58222929a800bfe6`
- `provider/deps.edn` at the same pin also names `io.github.bytecodealliance/endive` @ `9e7aee0e645c8e5bef3e5cee329f848e0062af07`, as a provider-miniature coordinate, not the interpreter build entry.
- The phrase "interpreter-only" does not occur in `docs/chicory-selfhost` or `spike/chicory-selfhost` at this pin; the identification of `aot/build` → `vs-interp` as the interpreter-only entry follows the file header and the brief's "interpreter-only as built" wording.

## 4. TeaVM — W0-C "week stale, diverging sub-lines" re-derived

Provenance: `git ls-remote https://github.com/johnmn3/atom.broker.git 'refs/heads/lane-m/teavm-*'` (51 refs); depth-1 fetch of those tips into `/workspace/bazel-vs-impl/lanes/sister-runtimes/teavm-refs` (no worktree checkout; `CLAUDE.md` was not opened); `git for-each-ref --format='%(committerdate:iso-strict) %(objectname) %(refname:short)'`; GitHub compare API for named sub-lines. Measured 2026-11-28 9:11–9:15 PM ET.

### Claim: the line is a week stale

**Holds**, re-derived. The newest tip is still `lane-m/teavm-c1-j6` @ `8023e82aecacd98294399a468c15c6644a58dce9`, committer `2026-11-21T18:58:13-05:00` (2026-11-21 6:58:13 PM ET). That is 7 days and about 2 hours before this measurement. No `lane-m/teavm-*` branch has moved since. This is also the tip `docs/chicory-selfhost/SCOPE.md` at `c73d7fe7` already pinned (it wrote "committed 2026-11-21 6:58 PM ET").

The next-newest tip is a three-way alias at `b4ff5be0a4d4dc9b3566750e55ebd3311d6dddf3` (`lane-m/teavm-u-repl-j6`, `…-pin25`, `…-wip25`), 2026-11-16 2:04:24 AM ET.

### Claim: sub-lines diverge

**Holds**, re-derived. 51 branches, 49 distinct tip SHAs (the only shared tip is the three-way alias above). GitHub `compare` on the named campaign lines:

| base...head | status | ahead_by | behind_by |
|---|---|---:|---:|
| `lane-m/teavm-c1`...`lane-m/teavm-c1-j6` | ahead (j6 is a descendant of c1) | 26 | 0 |
| `lane-m/teavm-c10`...`lane-m/teavm-c10-j6` | ahead (j6 is a descendant of c10) | 18 | 0 |
| `lane-m/teavm-c1`...`lane-m/teavm-c10` | **diverged** | 84 | 110 |
| `lane-m/teavm-c1-j6`...`lane-m/teavm-c10-j6` | **diverged** | 102 | 136 |
| `lane-m/teavm-u-repl`...`lane-m/teavm-u-repl-j6` | **diverged** | 40 | 3 |
| `lane-m/teavm-c1`...`lane-m/teavm-u-repl` | ahead (u-repl is a descendant of c1) | 3 | 0 |
| `lane-m/teavm-c1-j6`...`lane-m/teavm-u-repl-j6` | **diverged** | 37 | 23 |

So `c1` and `c10` have diverged from each other; their `-j6` lines have too; `u-repl-j6` has diverged from both `u-repl` and `c1-j6`. The j6 variants of c1 and c10 are fast-forwards of their parents, not sideways forks of them.

`multi-bodied/teavm/build.sh` is present on `c1`, `c1-j6`, `c10`, `c10-j6`, `u-repl`, and `u-repl-j6`. Usage at the newest tip: `build.sh <work-dir> <main-ns> <out-dir> <source-root>...`.

Full tip list (committer date, sha-12, branch) is banked in `lanes/sister-runtimes/teavm-tips.txt` on the box.

## Corrections banked

- **SCOPE.md at `c73d7fe7` said "52 refs on the remote"** for `lane-m/teavm-*`. Discriminator: `git ls-remote … 'refs/heads/lane-m/teavm-*'` on 2026-11-28 9:11 PM ET returned **51** refs. One ref may have been removed since 2026-11-23, or the earlier count included an extra name; not re-derived against the 2026-11-23 remote.
- **November 13 pins are stale** (from `/tmp/ab-coord/teavm-driver/sister-gaps/IMPL-PLAN.md`, which is the TeaVM *sister-seat* plan, not the Bazel IMPL-PLAN, and is not W0-C's note). It recorded `lane-m/teavm-c1` `336e4c037c` and `lane-m/teavm-c10` `6133950ab3`. Current tips: `c1` `8ad8232e81e336060ff71df7eed32edad047c08d` (2026-11-14 10:42:31 PM ET), `c10` `cd5fe42684cf528f9c1344f58a6f1217df5d071b` (2026-11-14 10:42:20 PM ET).
- **W0-C "week stale + diverging sub-lines":** re-derived as of 2026-11-28 9:15 PM ET and **holds**, with the dates and compare table above. The W0-C write-up itself was not on the box, so no other W0-C sentence was checked.

## Blockers / sisters not uniquely produced

- All four sisters can be *named* from a tree or an official source. None were silently skipped.
- **glojure:** two plausible artifacts (upstream `v0.7.22` vs eve `glj-eve`). The brief is needed to pick one.
- **No builds, no CAS layout, no clean-workspace fetch+smoke.** Coordinator: no ssh to J/bilbo/frodo from this box; heavy jobs go through Toby's job-agent mailbox, whose route is to be posted on `toby/bazel-plan`; Bazel never runs on hatch/this box. `toby/bazel-plan` has not appeared.
- Prep-gate items still owed once the plan and a venue route exist: venue build of each buildable runtime (time + load recorded), digest-addressed CAS-shaped layout with manifests and `sister_runtime` Starlark stubs, one clean-workspace fetch by digest with a green smoke.

## Remaining steps to the Wave 3 gate (once W2-A's CAS lands)

Prep does not claim the Wave 3 gate. Exact remaining steps, pending the brief and W2-A:

1. Fetch `toby/bazel-plan` when it appears; copy the W3-D gate line word for word; read IMPL-PLAN §0.2, §3.3, §3.5, Wave 3 of §5, `briefs/W3-D.md`, and W0-C's notes; reconcile this draft against them.
2. After Toby signals Wave 1's gate green: file one JOB REQUEST at a time (see JOB-QUEUE.md) for a venue build of each buildable runtime, using the sister's own script, staged from an already-pushed pin; record wall time, load, artifact size, and digest. Never hatch; never ssh; do not rewrite those scripts into the pipeline.
3. Lay each artifact into the §3.3 CAS-shaped directory layout on the venue's big disk, with a manifest per artifact and Starlark `sister_runtime` stubs that name them. Until W2-A's CAS lands, a local-directory stand-in for tier 3 is the prep stand-in.
4. From a clean workspace, fetch one runtime by digest from that layout (no local build) and run its smoke (the runtime starts / its version probe answers).
5. After W2-A's real CAS lands: repeat the fetch+smoke through the real CAS — that is the Wave 3 gate this lane does not claim.

## Method notes

- Valuescript files were read at `db4f8f98` or `c73d7fe7` via `git show` / `git ls-tree`, not from a possibly newer worktree checkout.
- atom.broker: tip list and `build.sh` headers only; `CLAUDE.md` was not opened or copied.
- No Python or bash tooling was added to any source tree. Existing sister scripts were read, not rewritten.
