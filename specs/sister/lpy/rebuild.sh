#!/bin/bash
# rebuild.sh <root> — CPython 3.13.18 for WASI + basilisp 0.5.1, from the official sources SOURCES names (operator,
# 2026-11-23: "Yes, use the official sources."), into <root> (run.sh / lpy.sh's layout: <root>/src/Python-3.13.18,
# <root>/site, <root>/tmp). Every download's sha256 is checked against SOURCES before it is used; a mismatch stops.
# The build is CPython's own Tools/wasm/wasi.py with WASI_SDK_PATH = the wasi-sdk 24 SOURCES names (as its CI pins).
# The site: each PyPI wheel unzipped; immutables' sdist contributes its pure-Python package (the C extension is not
# built — WASI CPython loads none; immutables/map.py is the fallback the package itself carries).
set -euo pipefail
R=$(mkdir -p "${1:?root}" && cd "$1" && pwd); H=$(cd "$(dirname "$0")" && pwd)
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
mkdir -p "$R/dl" "$R/src" "$R/site" "$R/tmp" "$R/pypi"
get(){ # name url
  local f="$R/dl/$1" want; want=$(awk -v n="$1" '$2==n {print $1}' "$H/SOURCES")
  [ -n "$want" ] || { echo "no SOURCES row for $1"; exit 3; }
  [ -s "$f" ] || curl -fsSL -o "$f" "$2"
  [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$want" ] || { echo "sha256 MISMATCH $1"; exit 3; }
  say "verified $1 $want"; }
url(){ awk -v n="$1" '$2==n {print $3}' "$H/SOURCES"; }
get Python-3.13.18.tgz "$(url Python-3.13.18.tgz)"
get wasi-sdk-24.0-x86_64-linux.tar.gz "$(url wasi-sdk-24.0-x86_64-linux.tar.gz)"
[ -d "$R/src/Python-3.13.18" ] || tar -xzf "$R/dl/Python-3.13.18.tgz" -C "$R/src"
[ -d "$R/wasi-sdk-24.0-x86_64-linux" ] || tar -xzf "$R/dl/wasi-sdk-24.0-x86_64-linux.tar.gz" -C "$R"
say "building CPython for WASI (Tools/wasm/wasi.py build)"
( cd "$R/src/Python-3.13.18" && WASI_SDK_PATH="$R/wasi-sdk-24.0-x86_64-linux" python3 Tools/wasm/wasi.py build ) > "$R/build.log" 2>&1
P="$R/src/Python-3.13.18/cross-build/wasm32-wasip1/python.wasm"
want=$(awk '$2=="cross-build/wasm32-wasip1/python.wasm" {print $1}' "$H/SOURCES")
say "python.wasm $(sha256sum "$P" | cut -c1-16) (SOURCES' build: ${want:0:16})"
python3 -I "$H/fetch-official.py" "$R/pypi"
for w in "$R"/pypi/*.whl; do python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$w" "$R/site"; done
for t in "$R"/pypi/immutables-*.tar.gz; do d=$(mktemp -d); tar -xzf "$t" -C "$d"; cp -r "$d"/immutables-*/immutables "$R/site/"; rm -rf "$d"; done
say "site: $(ls "$R/site" | tr '\n' ' ')"
say "REBUILD-DONE"
