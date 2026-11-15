#!/usr/bin/env bash
# C adapter conformance. Evidence lands in evidence/conformance-c.txt.
set -u
cd "$(dirname "$0")"
mkdir -p build evidence
OUT=evidence/conformance-c.txt
{
  echo "c adapter conformance — $(date -Is) — box: $(hostname) — $(gcc --version | head -1)"
  gcc -O2 -shared -fPIC -o build/count_alloc.so count_alloc.c -ldl && echo "interposer built"
  gcc -O2 -o build/pattern pattern.c -ldl && echo "pattern built"
  LD_PRELOAD="$PWD/build/count_alloc.so" ./build/pattern
  echo "exit=$?"
} | tee "$OUT"
