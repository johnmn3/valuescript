# JOB REQUEST — addressed to Toby
# Lane: W3-D PREP (sister runtimes) — CLOSE-OUT PLAN item 5
# Job id: W3-D-2 (wasm CPython 3.13.18)
# STATUS: FILED 2026-11-29 — this supersedes the 7:11 AM ET queued-next filing (mailbox a5e358f471).
# W3-D-1 has a venue RESULT (coordinator 12:42 PM ET). Box rehearsal already ran on this box.
# One heavy leg at a time on J; start this after any in-flight W3-D-1 work, then D-3, then D-4.

1. What runs — from the tree root after checkout of the sha below, into a venue work dir (not hatch). GNU Make must be on PATH (the sister's `Tools/wasm/wasi.py` invokes `make`; the box rehearsal's first attempt failed in 22 s with `FileNotFoundError: [Errno 2] No such file or directory: 'make'`). pkg-config is recommended (configure warned when it was missing). Then:

```
set -eu
OUT=${VENUE_OUT:-/tmp/w3d-lpy}
echo "TOOLS python3=$(command -v python3) $(python3 --version) make=$(command -v make) $(make --version | head -1) wasmtime=$(command -v wasmtime) $(wasmtime --version | head -1)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)
bash specs/sister/lpy/rebuild.sh "$OUT"
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ART="$OUT/src/Python-3.13.18/cross-build/wasm32-wasip1/python.wasm"
ls -l "$ART"
sha256sum "$ART"
stat -c 'SIZE-BYTES %s' "$ART"
wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 \
  --argv0 cross-build/wasm32-wasip1/python.wasm \
  --dir "$OUT/src/Python-3.13.18::/" \
  --env PYTHONDONTWRITEBYTECODE=1 \
  "$ART" -c 'import sys; print(sys.version)'
```

This is the sister's own script `specs/sister/lpy/rebuild.sh` (CPython's `Tools/wasm/wasi.py build` with wasi-sdk 24). Do not rewrite it.

2. Staged from: repo `johnmn3/valuescript`, branch `claude/zealous-lamport-t99phl`, sha `9f2bdd2a267590bb09e562c0b310baa91ca47ce8`.
   Verified 2026-11-29 1:53 PM ET: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/zealous-lamport-t99phl` → `9f2bdd2a267590bb09e562c0b310baa91ca47ce8`. This is the same pin used for the box rehearsal.

3. Needs: venue J, not hatch. `python3`, GNU Make, `curl`, `tar`, `sha256sum`, `wasmtime` (for the smoke only; the compile is CPython's wasi.py). pkg-config recommended. Network to fetch the official tarballs named in `SOURCES` (sha256-checked before use) and wasi-sdk 24 if not already cached. Disk: the CPython WASI build is large (source tarball 30215821 bytes; box `python.wasm` was 29336504 bytes). This is a heavy leg.

4. Expected output (box rehearsal is a reference only, not the venue receipt). On this box, after installing GNU Make 4.4.1: BUILD-EXIT 0, WALL-SEC 94, python.wasm 29336504 bytes, sha256 `739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00`. That digest does **not** match SOURCES' quoted `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` (MISMATCH). The venue sha256 may also differ across toolchains — compare it to both the SOURCES quote and the box rehearsal digest, and record whichever you get. Smoke (wasmtime, exit 0) printed: `3.13.18 (main, Nov 29 2026, 12:31:25) [Clang 18.1.2-wasi-sdk (https://github.com/llvm/llvm-project 26a1d6601d727a96f43`. Do not commit the wasm to valuescript.

5. Receipt fields (venue J must fill these; do not copy the box-rehearsal numbers as the receipt):

- LOAD-START:
- LOAD-END:
- WALL-SEC:
- SIZE-BYTES:   (python.wasm)
- SHA256:       (python.wasm)
- SMOKE:        (sys.version line and exit)
