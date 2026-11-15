#!/usr/bin/env bash
# tl-03g rows-direct-kat (L16 C6/C7, round 2) — the four `vs.crypto` ROWS themselves (program_runtime.vs rt-crypto-sha256 /
# -aes-ctr / -aead-seal / -aead-open, as assembled in program-runtime.wat) EXECUTED over the committed kernel.wasm and runtime.wasm
# (rows_direct_crypto.py: strings built by the kernel's string_create, answers read back by string_byte_at): FIPS 180-4 x5 + 100
# random messages against hashlib, SP 800-38A F.5.5, NIST GCM cases 13-16 seal/open and the tamper / shape cases. No builder carries
# the rows until the chain's cut after this work merges, so this is the one place the rows run before then; it is a pin on the
# committed program-runtime.wat (the dsl-port-gate mirror of program_runtime.vs), not on a builder.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-03g"
W="$VS_DIR/src/vs/kernel/wasm"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
python3 -c 'import wasmtime' 2>/dev/null || { tl_result "$id" FAIL "python3 has no wasmtime package (pip install wasmtime==45.0.0)"; exit 0; }
command -v wat2wasm > /dev/null || { tl_result "$id" FAIL "wat2wasm not on PATH (wabt 1.0.39)"; exit 0; }
if ! grep -q 'prog:vs.core/rt-crypto-sha256' "$W/program-runtime.wat"; then
  tl_result "$id" FAIL "program-runtime.wat carries no prog:vs.core/rt-crypto-* row (regenerate it: vs/scripts/dsl-port-gate program-runtime, then cp the dsl.wat)"; exit 0
fi
wat2wasm --enable-threads --enable-exceptions "$W/program-runtime.wat" -o "$tmp/program-runtime.wasm" 2> "$tmp/wabt.log" \
  || { tl_result "$id" FAIL "program-runtime.wat does not assemble: $(head -c 200 "$tmp/wabt.log")"; exit 0; }
out="$(python3 "$TL_LEDGER_DIR/rows_direct_crypto.py" "${TL_KERNEL_WASM:-$W/kernel.wasm}" "$W/runtime.wasm" "$tmp/program-runtime.wasm" 2>&1)"; rc=$?
passes="$(printf '%s\n' "$out" | grep -c '^PASS ')"
if [ "$rc" = 0 ] && [ "$passes" -gt 0 ]; then
  tl_result "$id" PASS "EXECUTED: the four vs.crypto rows answer $passes known-answer / tamper / shape checks (sha256 FIPS 180-4 + 100 random, aes-ctr SP 800-38A, aead GCM 13-16 + tamper) over kernel.wasm + runtime.wasm + the assembled program-runtime.wat"
else
  tl_result "$id" FAIL "rows-direct: rc=$rc pass=$passes $(printf '%s\n' "$out" | grep -m3 '^FAIL\|Traceback\|Error\|stub reached' | tr '\n' ' ')"
fi
