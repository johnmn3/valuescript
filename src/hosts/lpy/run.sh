#!/bin/sh
# CPython 3.13.18 for WASI (python.org source, built by its own Tools/wasm/wasi.py) with the PyPI-verified site at /site
S=/home/user/w/d1-lpy/src/Python-3.13.18
exec /usr/local/bin/wasmtime run --wasm max-wasm-stack=8388608 --wasi preview2 --argv0 cross-build/wasm32-wasip1/python.wasm \
  --dir $S::/ --dir /home/user/w/d1-lpy/site::/site --dir /home/user/w/d1-lpy/tmp::/tmp \
  --env PYTHONPATH=/cross-build/wasm32-wasip1/build/lib.wasi-wasm32-3.13:/site --env PYTHONDONTWRITEBYTECODE=1 \
  --env HOME=/tmp $S/cross-build/wasm32-wasip1/python.wasm "$@"
