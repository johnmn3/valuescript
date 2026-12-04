#!/bin/bash
# L12 C3 (JIT-04) gate line: a one-form file `(nil 1)` is refused at compile time, the message names "Can't call nil"
# (Clojure: `(nil 1)` -> CompilerException "Can't call nil"). Run from vs/: bash test/xfail/jit-backend/probe-call-head-nil.sh
# Prints PASS and exits 0 when the compile fails (rc != 0) with the message on stderr/stdout; FAIL otherwise.
set -uo pipefail
VS="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
printf '(nil 1)\n' > "$T/nilcall.vs"
out="$("$VS/bin/vs" compile "$T/nilcall.vs" -o "$T/nilcall.wasm" 2>&1)"; rc=$?
if [ "$rc" != 0 ] && printf '%s' "$out" | grep -q "Can't call nil"; then echo "PASS probe-call-head-nil rc=$rc"; exit 0; fi
echo "FAIL probe-call-head-nil rc=$rc: $(printf '%s' "$out" | head -c 200)"; exit 1
