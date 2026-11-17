#!/usr/bin/env bash
# Phase-0b re-verification runner (lane-m/multi-bodied-cohost):
# VS-Eve + native Eve concurrent open at current pins, via Eve's
# own coop rig (eve/test/coop/run.sh + tally.sh). Installs the
# participants run.sh hard-requires, then the verdict tallies.
# All output lands in coop-out.txt in the workdir.
#
# Usage:  bash multi-bodied/probe/run-coop-reverify.sh [workdir]
# Needs:  git, node+npm, a JDK, clojure CLI, curl; basilisp, jolt
#         and clojerl on PATH if the box has them (run.sh names
#         whatever is missing — that output is part of the result).
set -u
WORK="${1:-/tmp/mb-coop-run}"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$WORK" "$WORK/bin"
export PATH="$WORK/bin:/home/hatch/.local/bin:$PATH"
cd "$WORK"
OUT="$WORK/coop-out.txt"
: > "$OUT"
say() { echo "$@" | tee -a "$OUT"; }

say "== tool presence =="
for t in git node npm java clojure curl nbb cljr bb basilisp jolt clojerl wasmtime; do
  printf '%s: %s\n' "$t" "$(command -v $t || echo MISSING)" | tee -a "$OUT"
done

say "== installs (missing participants only) =="
if ! command -v nbb >/dev/null 2>&1; then
  npm install -g --prefix "$WORK/npm" nbb >>"$OUT" 2>&1 && export PATH="$WORK/npm/bin:$PATH"
  say "nbb after install: $(command -v nbb || echo STILL-MISSING)"
fi
if ! command -v bb >/dev/null 2>&1 || [ "$(bb --version 2>/dev/null | grep -o '1\.13' || true)" = "" ]; then
  curl -sL -o "$WORK/bin/bb" https://github.com/babashka/babashka/releases/download/v1.13.226/babashka-1.13.226-linux-amd64.tar.gz >>"$OUT" 2>&1 || true
  # the release ships a tarball; handle both shapes
  if file "$WORK/bin/bb" 2>/dev/null | grep -q gzip; then
    tar -xzf "$WORK/bin/bb" -C "$WORK/bin" >>"$OUT" 2>&1 || true
  fi
  chmod +x "$WORK/bin/bb" 2>/dev/null || true
  hash -r
  say "bb now: $(bb --version 2>&1 | head -1)"
fi
if ! command -v cljr >/dev/null 2>&1; then
  # ClojureCLR: resolve the newest release zip via the GitHub API
  # (no hardcoded version — the asset name has changed across
  # releases), stage it, and shim cljr onto PATH over dotnet.
  ZIP_URL="$(curl -s https://api.github.com/repos/clojure/clojure-clr/releases/latest \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next((a["browser_download_url"] for a in d.get("assets",[]) if a["name"].endswith(".zip")), ""))' 2>/dev/null)"
  say "cljr release zip: ${ZIP_URL:-NONE-FOUND}"
  if [ -n "$ZIP_URL" ]; then
    curl -sL -o "$WORK/clr.zip" "$ZIP_URL" >>"$OUT" 2>&1 || true
  fi
  if [ -s "$WORK/clr.zip" ]; then
    mkdir -p "$WORK/clr" && (cd "$WORK/clr" && unzip -o -q "$WORK/clr.zip" >>"$OUT" 2>&1 || python3 -c "import zipfile; zipfile.ZipFile('$WORK/clr.zip').extractall('$WORK/clr')" >>"$OUT" 2>&1)
    CLR_EXE="$(find "$WORK/clr" -name 'Clojure.Main.exe' -o -name 'clojure.main' 2>/dev/null | head -1)"
    say "cljr staging: exe=$CLR_EXE (dotnet: $(command -v dotnet || echo MISSING))"
    if [ -n "$CLR_EXE" ] && command -v dotnet >/dev/null 2>&1; then
      printf '#!/bin/sh\nexec dotnet "%s" "$@"\n' "$CLR_EXE" > "$WORK/bin/cljr"
      chmod +x "$WORK/bin/cljr"
    fi
  fi
  say "cljr after install: $(command -v cljr || echo STILL-MISSING)"
fi

say "== verdict tallies (eve/test/coop) =="
cd "$REPO/eve"
if command -v nbb >/dev/null 2>&1 && command -v cljr >/dev/null 2>&1; then
  bash test/coop/tally.sh 3 round-trip-node-jvm-bb-wasm >>"$OUT" 2>&1
  say "tally round-trip exit: $?"
  bash test/coop/tally.sh 3 contention-jvm-wasm >>"$OUT" 2>&1
  say "tally contention-40 exit: $?"
  COOP_SCALE=200 bash test/coop/tally.sh 3 contention-jvm-wasm round-trip-node-jvm-bb-wasm >>"$OUT" 2>&1
  say "tally scale-200 exit: $?"
else
  say "SKIPPED: nbb or cljr still missing — run.sh would die at its participant gate"
fi

say "== corroboration: eve baseline =="
bash "$REPO/test/coop-atom/eve-baseline.sh" >>"$OUT" 2>&1
say "eve-baseline exit: $?"
say "== done =="
cat "$OUT"
