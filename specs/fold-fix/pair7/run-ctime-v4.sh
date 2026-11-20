#!/bin/bash
# run-ctime5-mac.sh — macOS driver for the CTIME round-4 RUN-CHECK.
# Wraps run-ctime5.sh (the Linux original, same directory on the branch)
# the way repro-pair6-mac.sh wraps the pair build: own shims first on
# PATH, full preflight, the runner staged as a sed-repointed copy, and
# on failure the step logs are printed inline (no second trip).
# The Linux original is never edited.
#
# What the run actually needs (each item MEASURED, Mac rounds 1-3 +
# the tree's own docs, 2026-11-14):
#  - wasm2wat from wabt 1.0.39 (PATH's 1.0.36 rejects --enable-exceptions).
#    wat2wasm from the npm build ABORTS on a whole program's WAT
#    (transform.py's own comment: measured 2026-11-06, 15 MB) — by
#    design transform.py then falls back to the Python module.
#  - A Python whose `wasmtime` package is 45.0.0 (vs-mesh's own error
#    text pins it: SharedMemory + _ffi are version-sensitive), used by
#    transform.py's fallback (wasmtime.wat2wasm) and by vs-mesh.
#    Route A: an interpreter that already imports it (incl. tree
#    venvs from earlier toolchain setups). Route B: pip --target
#    install of wasmtime==45.0.0 into the work dir (needs py >= 3.10)
#    + PYTHONPATH, carried even through vs-mesh's `env -i`.
#  - transform.py is invoked with `python3 -I` by the Linux runner;
#    -I drops user-site and PYTHONPATH, so the staged copy drops it.
#  - sha256sum / nproc / GNU timeout shims; /proc/loadavg seam;
#    run-ctime5.sh's $HOME/.local/bin PATH prepend repointed on the copy.
set -u
W=${CTIME_WORK:-$HOME/ctime5-mac}
mkdir -p "$W"
say() { echo "== $* =="; }
die() { echo "DIE: $*" >&2; exit 2; }

# ---------- python: probe for the exact surface both consumers use ----------
py_probe() { "$1" -c "import wasmtime; from wasmtime import SharedMemory, wat2wasm" >/dev/null 2>&1; }
RUNPY=""; PYLIBS=""
for p in "$HOME/1brc-jobs/repro-pair6-mac/tree/vs/.venv/bin/python3" \
         "$HOME/pair6-src/vs/.venv/bin/python3" \
         "$W/repo/vs/.venv/bin/python3" \
         /opt/homebrew/bin/python3 /usr/local/bin/python3 \
         python3.13 python3.12 python3.11 python3.10 python3; do
  command -v $p >/dev/null 2>&1 || continue
  if py_probe "$(command -v $p)"; then RUNPY=$(command -v $p); break; fi
done
if [ -n "$RUNPY" ]; then
  say "python: $RUNPY ($("$RUNPY" --version 2>&1)); wasmtime 45 surface: present"
else
  PYBIN=""
  for p in /opt/homebrew/bin/python3 /usr/local/bin/python3 python3.13 python3.12 python3.11 python3.10; do
    command -v $p >/dev/null 2>&1 || continue
    if "$(command -v $p)" -c "import sys; sys.exit(0 if sys.version_info >= (3,10) else 1)" >/dev/null 2>&1; then
      PYBIN=$(command -v $p); break
    fi
  done
  [ -n "$PYBIN" ] || die "no python >= 3.10 available for wasmtime==45.0.0 (install python@3.12 via brew or python.org)"
  say "python: $PYBIN ($("$PYBIN" --version 2>&1)); installing wasmtime==45.0.0 into $W/pylibs"
  PYLIBS=$W/pylibs
  "$PYBIN" -m pip install -q --target "$PYLIBS" "wasmtime==45.0.0" || die "pip install wasmtime==45.0.0 failed"
  PYTHONPATH="$PYLIBS" py_probe "$PYBIN" || die "installed wasmtime still fails the probe"
  RUNPY=$PYBIN; say "wasmtime 45 surface: installed at $PYLIBS"
fi
[ -n "$PYLIBS" ] && export PYTHONPATH="$PYLIBS"

# ---------- wabt: locate or install (probe = wasm2wat really runs) ----------
printf '\000asm\001\000\000\000' > "$W/empty.wasm"
wabt_ok() { [ -x "$1/wasm2wat" ] && "$1/wasm2wat" --enable-exceptions "$W/empty.wasm" >/dev/null 2>&1; }
WABT=""
for c in "$HOME/pair6-src/vs/node_modules/.bin" \
         "$HOME/1brc-jobs/repro-pair6-mac/tree/vs/node_modules/.bin" \
         "$W/repo/vs/node_modules/.bin" \
         "$HOME/1brc-jobs/repro-pair6-mac/link/tools" \
         "$W/wabt139/node_modules/.bin"; do
  if wabt_ok "$c"; then WABT=$c; break; fi
done
if [ -z "$WABT" ]; then
  say "no suitable wabt found; installing pinned wabt@1.0.39 into $W/wabt139"
  npm --prefix "$W/wabt139" install --no-audit --no-fund wabt@1.0.39 \
    || die "npm install of wabt@1.0.39 failed"
  wabt_ok "$W/wabt139/node_modules/.bin" && WABT="$W/wabt139/node_modules/.bin" \
    || die "installed wabt still rejects --enable-exceptions"
fi
say "wabt: $WABT ($("$WABT/wasm2wat" --version))"

# ---------- shims (GNU->BSD translations, repro-pair6-mac.sh pattern) ----------
SHIMS=$W/shims; mkdir -p "$SHIMS"
printf '#!/bin/sh\nexec shasum -a 256 "$@"\n' > "$SHIMS/sha256sum"
printf '#!/bin/sh\nexec sysctl -n hw.ncpu\n' > "$SHIMS/nproc"
cat > "$SHIMS/timeout" <<'SHIM'
#!/bin/sh
d=$1; shift; exec perl -e 'alarm shift; exec @ARGV' "$d" "$@"
SHIM
chmod +x "$SHIMS/sha256sum" "$SHIMS/nproc" "$SHIMS/timeout"
export PATH="$SHIMS:$WABT:$PATH"
say "shims: $SHIMS"

# ---------- preflight: every external the run touches ----------
for t in git wasmtime wasm2wat sha256sum; do
  command -v $t >/dev/null 2>&1 || die "toolchain: $t not on PATH"
done
py_probe "$RUNPY" || die "run python fails the wasmtime probe"

# ---------- stage the runner: repoint the seams on a copy ----------
SRC=""
# pair7-delta-mac.sh's repro tree is the third place the runner lives.
for c in "$HOME/pair6-src/specs/fold-fix/ctime/ctime4/run-ctime5.sh" \
         "$HOME/1brc-jobs/repro-pair6-mac/tree/specs/fold-fix/ctime/ctime4/run-ctime5.sh" \
         "$W/repo/specs/fold-fix/ctime/ctime4/run-ctime5.sh"; do
  [ -f "$c" ] && { SRC=$c; break; }
done
[ -n "$SRC" ] || die "run-ctime5.sh not found in either clone (pull ~/pair6-src first)"
SEDARGS=(-e 's|/proc/loadavg|/dev/null|'
         -e "s|^export PATH=.*|export PATH=\"$SHIMS:$WABT:\$PATH\"|"
         -e "s|python3 |\"$RUNPY\" |g"
         -e 's| -I | |g')
[ -n "$PYLIBS" ] && SEDARGS+=(-e "s|env -i |env -i PYTHONPATH=\"$PYLIBS\" |")
sed "${SEDARGS[@]}" "$SRC" > "$W/run-ctime5-staged.sh"
chmod +x "$W/run-ctime5-staged.sh"
say "staged runner: $W/run-ctime5-staged.sh (from $SRC)"

# ---------- run (the runner clones/stages the pair itself; resumable) ----------
CTIME_WORK="$W" bash "$W/run-ctime5-staged.sh" 2>&1 | tail -25
echo ---SUMMARY---
cat "$W/results5/SUMMARY.txt" || echo "no SUMMARY at $W/results5/"
if ! grep -q "RUN-CHECK PASS" "$W/results5/SUMMARY.txt" 2>/dev/null; then
  echo ---TRANSFORM-LOG-TAIL---
  tail -30 "$W/results5/transform-vanilla_main.log.txt" 2>/dev/null
  echo ---MESH-ERR---
  head -20 "$W/results5"/mesh-*.err.txt 2>/dev/null
fi
