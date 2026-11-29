# JOB REQUEST — addressed to Toby  (DRAFT — do not file until W3-D-1's result is back; one heavy leg at a time)
# Lane: W3-D PREP (sister runtimes)
# Job id to assign: W3-D-2 (wasm CPython 3.13.18)

1. What runs — from the tree root after checkout of the sha below, into a venue work dir (not hatch):

```
set -eu
ROOT=$(pwd)
OUT=${VENUE_OUT:-/tmp/w3d-lpy}
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)
bash specs/sister/lpy/rebuild.sh "$OUT"
END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
ART="$OUT/src/Python-3.13.18/cross-build/wasm32-wasip1/python.wasm"
ls -l "$ART"
sha256sum "$ART"
# smoke: the built runtime starts under wasmtime and prints its version
wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 \
  --argv0 cross-build/wasm32-wasip1/python.wasm \
  --dir "$OUT/src/Python-3.13.18::/" \
  --env PYTHONDONTWRITEBYTECODE=1 \
  "$ART" -c 'import sys; print(sys.version)'
```

This is the sister's own script `specs/sister/lpy/rebuild.sh` (CPython's `Tools/wasm/wasi.py build` with wasi-sdk 24). Do not rewrite it.

2. Staged from: repo `johnmn3/valuescript`, branch `claude/zealous-lamport-t99phl`, sha `e26387fb2e9cc450edfaaaa1446d4b8f68239c05` (integration tip after Wave 1 landed; `specs/sister/lpy` is byte-identical to `db4f8f98`).
   Verified 2026-11-29 7:11 AM ET: `git ls-remote … refs/heads/claude/zealous-lamport-t99phl` → `e26387fb2e9cc450edfaaaa1446d4b8f68239c05`. `git diff db4f8f98 e26387fb -- specs/sister/lpy` is empty.

3. Needs: venue, not hatch. `python3`, `curl`, `tar`, `sha256sum`, `wasmtime` (for the smoke only; the compile is CPython's wasi.py). Network to fetch the official tarballs named in `SOURCES` (sha256-checked before use). Disk: the CPython WASI build is large (source tarball alone is 30215821 bytes). Budget: first WASI compile is a heavy leg (tens of minutes possible); do not file this until W3-D-1 is done.

4. Outputs: WALL-SEC, LOAD-START/END, size and sha256 of `python.wasm`, and the `sys.version` smoke line. Compare the sha256 to SOURCES' quoted `d87211f0d557c02247eb6c1ebefa45d1e8c0d1e13c35914a754446d9eadd0868` (UNVERIFIED until this run). Do not commit the wasm to valuescript.
