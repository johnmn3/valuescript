#!/bin/bash
# lpy-eve.sh <data-dir> <basilisp run args...> — basilisp 0.5.1 on CPython 3.13 for WASI (rebuild.sh's root, LPY_ROOT,
# default /home/user/w/d1-lpy) with eve's :lpy-wasi roots (EVE, default /home/user/eve; hosts.edn), under
# src/hosts/lpy/lpy_host.py, which serves the module's eve region and journal lock over the vs.host frame bridge. The eve
# tree and <data-dir> are mapped at their own paths, so a path the guest names is the host's.
set -euo pipefail
H=$(cd "$(dirname "$0")" && pwd); VS=$(cd "$H/../../.." && pwd)
L=${LPY_ROOT:-/home/user/w/d1-lpy}; E=${EVE:-/home/user/eve}; S=$L/src/Python-3.13.18
D=$(mkdir -p "${1:?data-dir}" && cd "$1" && pwd); shift
roots=$(python3 -I -c 'import re,sys; t=open(sys.argv[1]).read(); m=re.search(r":lpy-wasi\s+\[([^\]]*)\]", t); print(" ".join(re.findall(r"\"([^\"]+)\"", m.group(1))))' "$E/hosts.edn")
P=(); for r in $(echo src $roots | tr ' ' '\n' | tac); do P+=(-p "$E/$r"); done   # basilisp searches the last -p first
exec python3 -I "$VS/src/hosts/lpy/lpy_host.py" -- \
  wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 --argv0 cross-build/wasm32-wasip1/python.wasm \
  --dir "$S::/" --dir "$L/site::/site" --dir "$L/tmp::/tmp" --dir "$E::$E" --dir "$D::$D" --dir "$VS::$VS" \
  --env PYTHONPATH=/cross-build/wasm32-wasip1/build/lib.wasi-wasm32-3.13:/site --env PYTHONDONTWRITEBYTECODE=1 \
  --env HOME=/tmp "$S/cross-build/wasm32-wasip1/python.wasm" \
  -c 'import sys; from basilisp.cli import invoke_cli; sys.argv = ["basilisp"] + sys.argv[1:]; invoke_cli()' \
  run "${P[@]}" "$@"
