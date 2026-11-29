# Sister-runtime artifacts for Wave 4 consumers

Lane: W3-D PREP (sister runtimes). Written 2026-11-29 on the box.
Branch: `claude/bazel-w3-sisters`. Digests below are **box-rehearsal**
CAS stand-in blobs unless a venue column is filled. They are not in
git; fetch them from `lanes/sister-runtimes/cas-standin/cas/<sha256>`
on a machine that has the stand-in disk, or rebuild at the pin. Do
not treat a rehearsal digest as a venue receipt. Venue receipts D-1
through D-4 are recorded, the full glojure venue sha256 is complete,
and W3-D-5 (3:53 PM ET) fetch-proved the three distinct venue byte
sets on J. The W3-D prep lane gate is claimed. Wave 3 landed on
integration at `3f0f0278fd795bf42e36dac485a262efdaeae013`; this file
is not that merge.

The stand-in is a local directory, not a bazel-remote. No Bazel is
required to fetch a blob (copy by digest and sha256sum).

## W4-A — teavm-driver (TeaVM)

- Pin: `johnmn3/atom.broker` `lane-m/teavm-c1-j6` @ `8023e82aecacd98294399a468c15c6644a58dce9` (ls-remote 2026-11-29 1:53 PM ET).
- Primary artifact: `multi-bodied/teavm/fork/core/build/libs/core-0.14.1-c1.jar`
  - rehearsal sha256: `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63` (3006675 bytes)
  - stand-in: `cas-standin/cas/1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63`
- Related rehearsal blobs:
  - `classlib-0.14.1-c1.jar` `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62` (17731323 bytes)
  - `tools/core/core-0.14.1-c1.jar` `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e` (68350 bytes)
- Fetch: `cp cas-standin/cas/<sha256> core-0.14.1-c1.jar && test "$(sha256sum core-0.14.1-c1.jar | awk '{print $1}')" = "<sha256>"`
- Rebuild at the pin (Java 21, Node on PATH; do not open `CLAUDE.md`):
  1. `bash multi-bodied/teavm/fetch-fork-upstream.sh` (the tree has no `gradle-wrapper.jar`)
  2. `bash multi-bodied/teavm/test/fork-hello.sh`
- Smoke: `fork-hello.sh` should print a line starting `c1-fork-ok` and exit 0. A digest-only fetch can `unzip -t` the jars (valid zip; `org/teavm/vm/TeaVM.class` is in the core jar) but cannot replay `c1-fork-ok` without the fork tree.
- Venue (J, 2:13 PM ET, DONE): FETCH-EXIT 0, WALL-SEC 148, LOAD 0.38 → 3.21, smoke `c1-fork-ok …` with fork-hello exit 0. All three jars were byte-identical to the rehearsal blobs above, so the venue digest is the same: core `1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63`, classlib `b37b3ba57685cfd0a77e705f46c2dc8a04052f4b689dc0ace9ac82f92d53ae62`, tools/core `b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e`. Those blobs are already in the stand-in and were fetch-proven on this box at 2:04 PM ET. A separate venue fetch is not required for TeaVM.

## W4-B — 1brc (wasm CPython)

- Pin: `johnmn3/valuescript` `claude/zealous-lamport-t99phl` @ `9f2bdd2a267590bb09e562c0b310baa91ca47ce8`, script `specs/sister/lpy/rebuild.sh`. Official CPython 3.13.18 + wasi-sdk 24.
- Artifact: `cross-build/wasm32-wasip1/python.wasm`
  - rehearsal sha256: `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00` (29336504 bytes)
  - stand-in: `cas-standin/cas/739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00`
  - SOURCES quoted digest `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` does **not** match; see REPORT.md. Expect a venue digest to differ too unless SOURCE_DATE_EPOCH and paths are pinned.
- Fetch: `cp cas-standin/cas/<sha256> python.wasm && test "$(sha256sum python.wasm | awk '{print $1}')" = "<sha256>"`
- Rebuild: GNU Make must be on PATH, then `bash specs/sister/lpy/rebuild.sh <root>`. pkg-config recommended.
- Smoke: wasmtime  (flags in `job-requests/W3-D-2-wasm-cpython.md`)
  `wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 --argv0 cross-build/wasm32-wasip1/python.wasm --dir <Python-3.13.18 prefix>::/ --env PYTHONDONTWRITEBYTECODE=1 python.wasm -c 'import sys; print(sys.version)'`
  The wasm blob alone is not enough; mount the WASI prefix/stdlib from the same `rebuild.sh` output. Expected: a `3.13.18 …` line, exit 0.
- Venue digest (J, 2:05 PM ET): sha256 `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` (29338256 bytes). Matches neither SOURCES nor the rehearsal digest. W3-D-5 fetch-proof on J (3:53 PM ET): DIGEST-MATCH, SMOKE-EXIT 0, printed 3.13.18 under wasmtime. Bytes remain on J, not in this stand-in (no ssh). The rehearsal blob on disk is still the one you can fetch here; prefer the venue digest when those bytes are reachable.

## W4-C — ds-lanes (glojure)

- Pin: `glojurelang/glojure` v0.7.22, peeled `28890e905f38cb8f136e681b920b09abbc5ba1f2` (not `@latest`; not eve's `glj-eve` consumer).
- Canonical artifact: `glj` built with `CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj` under official go1.24.13.
  - sha256: `223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067` (28580370 bytes)
  - stand-in: `cas-standin/cas/223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067`
  - Proven byte-identical across two box builds (2:10:48–2:11:07 PM ET).
- Historical row (not canonical): earlier `go build -o glj ./cmd/glj` with go 1.27.3, sha256 `12bf3f5cdd16899329efceec292a074a7b033e8c8e606abacd56f37fe9bd7f06` (30087514 bytes) still on disk at `cas-standin/cas/12bf3f5c…`.
- Fetch: `cp cas-standin/cas/223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067 glj && chmod +x glj && test "$(sha256sum glj | awk '{print $1}')" = "223b38051997fd0896f384a464bdd4b4ceab1441da507a7f2eb0b3e204a33067"`
- Rebuild: do not rely on a system Go. Use official go1.24.13 (linux-amd64 sha256 `1fc94b57134d51669c72173ad5d49fd62afb0f1db9bf3f798fd98ee423f8d730`; linux-arm64 sha256 `74d97be1cc3a474129590c67ebf748a96e72d9f3a2b6fef3ed3275de591d49b3`) in a job-local dir, then `CGO_ENABLED=0 go build -trimpath -ldflags=-buildid= -o glj ./cmd/glj`. That flag set was byte-identical on this box. A plain `go build -o glj ./cmd/glj` is not.
- Smoke: `./glj --version` — expect `glojure v0.7.22`, exit 0. This smoke works from the blob alone in a clean directory.
- Venue receipt (J, 2:13 PM ET, DONE; full sha completed by W3-D-5): the ORIGINAL filed script ran as written at pin `28890e90…` under system-wide Go 1.27.4 at `/home/john/.local/go` — not the later self-contained go1.24.13 trimpath job. WALL-SEC 27, LOAD 0.18 → 2.42, glj 30092686 bytes, sha256 `ffb53ed35abc32a702a9e9d0c91cc2607b6e0c84f880ec6487f657f4aa365e89`. Smoke `glojure v0.7.22`, exit 0. W3-D-5 fetch-proof on J (3:53 PM ET): DIGEST-MATCH, SMOKE-OK. This digest is distinct from both the historical rehearsal `12bf3f5c…` and the canonical box blob `223b3805…`. Keep the canonical box blob as the reproducible artifact you fetch from this stand-in; treat the J result as the venue receipt row. Venue bytes remain on J, not in this stand-in.

## Endive (not a Wave 4 consumer above, but the other built sister)

- Rehearsal digest `fa70c33ea714e51f0d2daacfed90047a00ba1b25ba8a9dc1ffa12d63dd573f56` (178720 bytes) is on disk in the stand-in.
- Venue digest `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943` (194576 bytes) is recorded from the 12:42 PM ET J result. W3-D-5 fetch-proof on J (3:53 PM ET): DIGEST-MATCH, SMOKE-EXIT 64, `usage: vs-interp` — SMOKE-OK. The bytes remain on J, not on this box.
- Smoke: `vs-interp` (no module) — exit 64, stderr starts `usage: vs-interp`.
