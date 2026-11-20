#!/bin/bash
# run-ctime5-mac.sh — macOS driver for the CTIME round-4 RUN-CHECK.
# Wraps run-ctime5.sh (the Linux original, same directory on the branch)
# the way repro-pair6-mac.sh wraps the pair build: own shims first on
# PATH, full preflight, the runner staged as a sed-repointed copy, and
# on failure the step logs are printed inline (no second trip).
# The Linux original is never edited.
#
# Failure history this driver now covers (Mac rounds 1-3, 2026-11-14):
#  r1: wasm2wat on PATH is wabt 1.0.36, rejects --enable-exceptions.
#      -> locate the tree's pinned 1.0.39, else npm-install it here.
#  r2: probe tested --help (meaningless); the real test is running
#      the tool. wasm2wat in fact works (the rewire phase completes).
#  r3: wat2wasm fails inside transform.py, whose fallback then dies:
#      `import wasmtime` (the Python module) is missing from the
#      system Python, and vs-mesh needs that module too.
#      -> probe the module; if absent, build a venv in the work dir,
#         pip-install wasmtime there, and repoint every python3 call
#         in the staged runner at the venv python.
#  Also: sha256sum / nproc / GNU timeout shims; /proc/loadavg seam;
#  run-ctime5.sh's $HOME/.local/bin PATH prepend repointed on the copy.
set -u
W=${CTIME_WORK:-$HOME/ctime5-mac}
mkdir -p "$W"
say() { echo "== $* =="; }
die() { echo "DIE: $*" >&2; exit 2; }

# ---------- python: newest available ----------
PYBIN=""
for p in /opt/homebrew/bin/python3 python3.13 python3.12 python3.11 python3; do
  command -v $p >/dev/null 2>&1 && { PYBIN=$(command -v $p); break; }
done
[ -n "$PYBIN" ] || die "no python3 found"
say "python: $PYBIN ($("$PYBIN" --version 2>&1))"

# ---------- python wasmtime module: probe, else venv + install ----------
if "$PYBIN" -c "import wasmtime" >/dev/null 2>&1; then
  RUNPY=$PYBIN; say "python wasmtime module: present"
else
  say "python wasmtime module: missing; building venv at $W/venv"
  "$PYBIN" -m venv "$W/venv" || die "venv creation failed"
  "$W/venv/bin/python3" -m pip install -q wasmtime || die "pip install wasmtime failed"
  "$W/venv/bin/python3" -c "import wasmtime" >/dev/null 2>&1 || die "venv wasmtime still unimportable"
  RUNPY="$W/venv/bin/python3"; say "python wasmtime module: installed in venv"
fi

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
"$RUNPY" -c "import wasmtime" >/dev/null 2>&1 || die "run python cannot import wasmtime"

# ---------- stage the runner: repoint the seams on a copy ----------
SRC=""
for c in "$HOME/pair6-src/specs/fold-fix/ctime/ctime4/run-ctime5.sh" "$W/repo/specs/fold-fix/ctime/ctime4/run-ctime5.sh"; do
  [ -f "$c" ] && { SRC=$c; break; }
done
[ -n "$SRC" ] || die "run-ctime5.sh not found in either clone (pull ~/pair6-src first)"
sed -e 's|/proc/loadavg|/dev/null|' \
    -e "s|^export PATH=.*|export PATH=\"$SHIMS:$WABT:\$PATH\"|" \
    -e "s|python3 |\"$RUNPY\" |g" \
    "$SRC" > "$W/run-ctime5-staged.sh"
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
