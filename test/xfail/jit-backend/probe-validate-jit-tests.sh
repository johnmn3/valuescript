#!/bin/bash
# L12 C7 gate line: every JIT test file compiles to a module `wasm-validate` accepts.
#   for f in vs/test/vs/jit_*_test.vs; do vs compile $f -o out.wasm && wasm-validate --enable-threads --enable-exceptions
#   --enable-multi-memory out.wasm || echo BAD $f; done           (no BAD)
# Run from vs/: bash test/xfail/jit-backend/probe-validate-jit-tests.sh [files...]  (default: test/vs/jit_*_test.vs and
# test/xfail/jit-backend/*_test.vs). Prints `BAD <file> <step>` per failure, then `PROBE-VALIDATE: <n> files, <bad> bad`.
set -uo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
files=("$@"); [ ${#files[@]} -gt 0 ] || files=("$VS"/test/vs/jit_*_test.vs "$VS"/test/xfail/jit-backend/*_test.vs)
n=0; bad=0
for f in "${files[@]}"; do
  n=$((n + 1))
  if ! "$VS/bin/vs" compile "$f" -o "$T/out.wasm" > "$T/c.log" 2>&1; then echo "BAD $f compile: $(grep -m1 -E '^(V [0-9]+ 0 |X |G )' "$T/c.log")"; bad=$((bad + 1)); continue; fi
  if ! wasm-validate --enable-threads --enable-exceptions --enable-multi-memory "$T/out.wasm" > "$T/v.log" 2>&1; then echo "BAD $f validate: $(head -c 160 "$T/v.log")"; bad=$((bad + 1)); fi
done
echo "PROBE-VALIDATE: $n files, $bad bad"
[ "$bad" = 0 ]
