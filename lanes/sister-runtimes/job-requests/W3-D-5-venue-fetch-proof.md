# JOB REQUEST — addressed to Toby
# Lane: W3-D PREP (sister runtimes)
# Job id: W3-D-5 (clean-workspace fetch-by-digest + smoke on J)
# STATUS: FILED 2026-11-29 — this closes the remaining gate item
# (venue fetch-proof of the distinct venue bytes). Filing is not a wait.
# This is not a rebuild. Do not run Bazel. Do not ssh. Do not commit
# binaries. Run only in the lane venue work dir and a mktemp proof dir;
# never write under /home/john/j or any other protected J path.

# Endive alone is enough to close the gate item. The D-3 glj and D-2
# python.wasm steps are extras if those outputs are still present.
# Please also push lanes/venue-bazel/W3D234-RECEIPTS.md, or print the
# full 64-hex sha256 of the D-3 glj, so the truncated D-3 digest
# (published only as ffb53ed3…) can be completed.

1. What runs — on J, in a lane venue work dir (not hatch, not a
   protected path). No sister checkout is required. Copy already-built
   venue artifacts into `cas/<sha256>`, then fetch-by-digest into a
   clean directory with no sources and smoke them.

```
set -eu

# Lane work dir only. Do not set VENUE_OUT to /home/john/j or another
# protected J path. Writes happen only under $WORKDIR and $PROOF.
WORKDIR=${VENUE_OUT:-/tmp/w3d5-fetch-proof}
case "$WORKDIR" in
  /home/john/j|/*/home/john/j/*)
    echo "WORKDIR-REFUSED $WORKDIR (protected J path)"; exit 3 ;;
esac
CAS="$WORKDIR/cas"
mkdir -p "$CAS"
echo "WORKDIR $WORKDIR"
echo "PWD $(pwd)"
echo "TOOLS sha256sum=$(command -v sha256sum) wasmtime=$(command -v wasmtime || true)"

ENDIVE_SHA=1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943
ENDIVE_SIZE=194576
CPYTHON_SHA=9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7
CPYTHON_SIZE=29338256
GLJ_PREFIX=ffb53ed3
GLJ_SIZE=30092686

# Documented prior-job locations (read-only; copy out, never write back).
# W3-D-1 receipt cited the log at /home/john/j/w3d1-endive-job/venue-run.log;
# the filed W3-D-1 command wrote spike/chicory-selfhost/aot/out/vs-interp
# under that checkout. W3-D-2 filed OUT=/tmp/w3d-lpy. W3-D-3 (original
# filed script) did not record a work-dir path; set GLJ_SRC if you know it.
ENDIVE_SRC=${ENDIVE_SRC:-}
CPYTHON_SRC=${CPYTHON_SRC:-}
PYTHON_PREFIX=${PYTHON_PREFIX:-}
GLJ_SRC=${GLJ_SRC:-}

if [ -z "$ENDIVE_SRC" ]; then
  for p in \
    /home/john/j/w3d1-endive-job/spike/chicory-selfhost/aot/out/vs-interp \
    /tmp/w3d1-endive-job/spike/chicory-selfhost/aot/out/vs-interp
  do
    if [ -f "$p" ]; then ENDIVE_SRC=$p; break; fi
  done
fi
if [ -z "$CPYTHON_SRC" ]; then
  p=/tmp/w3d-lpy/src/Python-3.13.18/cross-build/wasm32-wasip1/python.wasm
  if [ -f "$p" ]; then CPYTHON_SRC=$p; fi
fi
if [ -z "$PYTHON_PREFIX" ]; then
  p=/tmp/w3d-lpy/src/Python-3.13.18
  if [ -d "$p" ]; then PYTHON_PREFIX=$p; fi
fi

place_exact() {
  # $1=label $2=src $3=want_sha $4=want_size
  label=$1; src=$2; want=$3; want_size=$4
  if [ -z "$src" ] || [ ! -f "$src" ]; then
    echo "SRC-MISSING $label ${src:-unset}"
    return 1
  fi
  got=$(sha256sum "$src" | awk '{print $1}')
  size=$(stat -c %s "$src")
  echo "SRC $label path=$src"
  echo "SIZE-BYTES $label $size"
  echo "SHA256 $label $got"
  if [ "$size" != "$want_size" ]; then
    echo "SRC-SIZE-MISMATCH $label expected=$want_size got=$size"
    return 1
  fi
  if [ "$got" != "$want" ]; then
    echo "SRC-SHA-MISMATCH $label expected=$want got=$got"
    return 1
  fi
  cp -a "$src" "$CAS/$got"
  echo "CAS-PLACED $label $CAS/$got"
  return 0
}

echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
START=$(date +%s)

ENDIVE_OK=0
if place_exact endive "$ENDIVE_SRC" "$ENDIVE_SHA" "$ENDIVE_SIZE"; then
  ENDIVE_OK=1
else
  echo "ENDIVE-NOT-PLACED — the vs-interp from W3-D-1 was not found or did not match $ENDIVE_SHA. Please set ENDIVE_SRC to wherever that job left the venue binary (read-only copy into $CAS). Endive is required to close the gate item."
fi

# D-3 glj: full filed digest is not yet known (mail published only ffb53ed3…).
# If the venue glj is still present, copy it, print the FULL 64-hex sha256,
# and place it at cas/<fullsha>. Size and prefix are the receipt checks.
GLJ_OK=0
GLJ_SHA=""
if [ -z "$GLJ_SRC" ] || [ ! -f "$GLJ_SRC" ]; then
  echo "GLJ-SRC-UNSET or missing; skipping auto-search of protected paths. Set GLJ_SRC to the W3-D-3 venue glj if it is still present (30092686 bytes, sha256 starting ffb53ed3)."
else
  got=$(sha256sum "$GLJ_SRC" | awk '{print $1}')
  size=$(stat -c %s "$GLJ_SRC")
  echo "SRC glj path=$GLJ_SRC"
  echo "SIZE-BYTES glj $size"
  echo "SHA256 glj $got"
  prefix=$(printf '%s' "$got" | cut -c1-8)
  if [ "$size" != "$GLJ_SIZE" ] || [ "$prefix" != "$GLJ_PREFIX" ]; then
    echo "SRC-MISMATCH glj expected-size=$GLJ_SIZE expected-prefix=$GLJ_PREFIX got-size=$size got-sha=$got"
  else
    cp -a "$GLJ_SRC" "$CAS/$got"
    GLJ_SHA=$got
    GLJ_OK=1
    echo "CAS-PLACED glj $CAS/$got"
    echo "GLJ-FULL-SHA256 $got"
  fi
fi

CPYTHON_OK=0
if place_exact python.wasm "$CPYTHON_SRC" "$CPYTHON_SHA" "$CPYTHON_SIZE"; then
  CPYTHON_OK=1
else
  echo "PYTHON-NOT-PLACED — extra only; skip if the W3-D-2 python.wasm is gone."
fi

# (b) clean dir, no sources, fetch by digest, verify, smoke.
PROOF=$(mktemp -d)
echo "PROOF $PROOF"
# sanity: the proof dir must not be a checkout
if [ -d "$PROOF/.git" ] || [ -d "$PROOF/spike" ]; then
  echo "PROOF-NOT-CLEAN $PROOF"; exit 3
fi

if [ "$ENDIVE_OK" = 1 ]; then
  cp "$CAS/$ENDIVE_SHA" "$PROOF/vs-interp"
  chmod +x "$PROOF/vs-interp"
  got=$(sha256sum "$PROOF/vs-interp" | awk '{print $1}')
  echo "FETCH-SHA256 endive $got"
  test "$got" = "$ENDIVE_SHA"
  echo "DIGEST-MATCH endive"
  set +e
  "$PROOF/vs-interp" >/dev/null 2>"$PROOF/endive.err"
  echo "SMOKE-EXIT endive $?"
  set -e
  echo "SMOKE-LINE endive $(tr '\n' ' ' < "$PROOF/endive.err")"
  grep -F 'usage: vs-interp' "$PROOF/endive.err" >/dev/null
  echo "SMOKE-OK endive"
else
  echo "SMOKE-SKIPPED endive (blob not in cas/)"
fi

if [ "$GLJ_OK" = 1 ]; then
  cp "$CAS/$GLJ_SHA" "$PROOF/glj"
  chmod +x "$PROOF/glj"
  got=$(sha256sum "$PROOF/glj" | awk '{print $1}')
  echo "FETCH-SHA256 glj $got"
  test "$got" = "$GLJ_SHA"
  echo "DIGEST-MATCH glj"
  set +e
  "$PROOF/glj" --version >"$PROOF/glj.out" 2>"$PROOF/glj.err"
  echo "SMOKE-EXIT glj $?"
  set -e
  echo "SMOKE-LINE glj $(tr '\n' ' ' < "$PROOF/glj.out")"
  grep -F 'glojure v0.7.22' "$PROOF/glj.out" >/dev/null
  echo "SMOKE-OK glj"
else
  echo "SMOKE-SKIPPED glj (blob not in cas/; extra only)"
fi

if [ "$CPYTHON_OK" = 1 ]; then
  cp "$CAS/$CPYTHON_SHA" "$PROOF/python.wasm"
  got=$(sha256sum "$PROOF/python.wasm" | awk '{print $1}')
  echo "FETCH-SHA256 python.wasm $got"
  test "$got" = "$CPYTHON_SHA"
  echo "DIGEST-MATCH python.wasm"
  if [ -z "$PYTHON_PREFIX" ] || [ ! -d "$PYTHON_PREFIX" ]; then
    echo "SMOKE-SKIPPED python.wasm (stdlib prefix not present; wasm digest was verified). Set PYTHON_PREFIX to the W3-D-2 Python-3.13.18 prefix if it is still on disk (filed default: /tmp/w3d-lpy/src/Python-3.13.18)."
  elif ! command -v wasmtime >/dev/null; then
    echo "SMOKE-SKIPPED python.wasm (wasmtime not on PATH; wasm digest was verified)"
  else
    set +e
    wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 \
      --argv0 cross-build/wasm32-wasip1/python.wasm \
      --dir "$PYTHON_PREFIX::/" \
      --env PYTHONDONTWRITEBYTECODE=1 \
      "$PROOF/python.wasm" -c 'import sys; print(sys.version)' \
      >"$PROOF/python.out" 2>"$PROOF/python.err"
    echo "SMOKE-EXIT python.wasm $?"
    set -e
    echo "SMOKE-LINE python.wasm $(tr '\n' ' ' < "$PROOF/python.out")"
  fi
else
  echo "SMOKE-SKIPPED python.wasm (blob not in cas/; extra only)"
fi

END=$(date +%s)
echo "WALL-SEC $((END-START))"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
echo "PROOF-DONE $PROOF"
if [ "$ENDIVE_OK" != 1 ]; then
  echo "JOB-INCOMPLETE endive fetch-proof did not run"
  exit 2
fi
echo "JOB-OK endive fetch-proof completed"
```

Copy sources read-only. Do not write back into the W3-D-1/2/3 work dirs. Do not write under `/home/john/j`. Do not rebuild any sister. Do not commit blobs.

2. Staged from: this request file on repo `johnmn3/valuescript`, branch `claude/bazel-w3-sisters`. There is no sister-source pin to check out; the artifacts already exist from W3-D-1 (and, if still present, W3-D-2 and W3-D-3). The work-branch sha that holds this file is the staged sha (fill after push; see the mailbox entry).

3. Needs: venue J, not hatch. `sha256sum`, `mktemp`, a writeable lane work dir under `/tmp` (default `/tmp/w3d5-fetch-proof`). `wasmtime` only if the CPython extra smoke runs. Network not required. No Bazel, no compiler, no Go install, nothing system-wide. Budget: seconds to a minute if the blobs are already on disk. One light leg.

4. Expected output (box rehearsal of the same shape, not venue proof): a clean-dir fetch of the endive *rehearsal* blob on this box at 12:37:03 PM ET copied `cas/fa70c33e…` (different digest; venue is `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943`), verified the sha256, and smoked exit 64 with `usage: vs-interp`. On J, verify the *venue* digest `1860108acd4ec70f21bcf744e3b2086e6b4c6a1d9143c36b3ef249f64f9a0943` (194576 bytes). For glj, print the full 64-hex sha256 (the published receipt only had the prefix `ffb53ed3`; size 30092686; smoke `glojure v0.7.22` exit 0). For python.wasm, filed venue digest `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` (29338256 bytes); if the WASI prefix is absent, skip that smoke and say so. Do not commit binaries.

5. Receipt fields (venue J must fill these; do not copy box-rehearsal numbers as the receipt):

- LOAD-START:
- LOAD-END:
- WALL-SEC:
- ENDIVE SIZE-BYTES / SHA256 (full 64 hex) / DIGEST-MATCH / SMOKE-EXIT / usage line
- GLJ (if present) SIZE-BYTES / SHA256 (full 64 hex) / SMOKE-EXIT / `glojure v0.7.22` line
- PYTHON.WASM (if present) SIZE-BYTES / SHA256 (full 64 hex) / SMOKE-EXIT and version line, or SMOKE-SKIPPED and the reason
- Please also: push `lanes/venue-bazel/W3D234-RECEIPTS.md`, or print the full 64-hex D-3 glj sha256 in this log, so the truncated `ffb53ed3…` row can be completed.
