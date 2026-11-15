#!/usr/bin/env bash
# tl-03f kernel-direct-kat (L16 C6/C7) — the kernel's own SHA-256 and AES-256 answer the published vectors, called
# kernel-direct (python `wasmtime` over kernel.wasm alone: kernel_direct_crypto.py): FIPS 180-4 (abc, empty, 448-bit,
# 896-bit, 10^6 x a, and 100 random messages against hashlib), FIPS 197 C.3, NIST SP 800-38A F.5.5. With the AEAD module
# built (`vs/scripts/kernel-module-build --out <dir> aead`) it also runs NIST GCM test cases 13-16 and the tamper
# rejections on aead.wasm. This is the verification leg for the kernel half of TL-03 until a builder carrying the
# `vs.crypto` rows runs crypto_kat_test.vs; it is a pin on the committed kernel.wasm, so it passes today.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-03f"
k="$VS_DIR/src/vs/kernel/wasm/kernel.wasm"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
python3 -c 'import wasmtime' 2>/dev/null || { tl_result "$id" FAIL "python3 has no wasmtime package (pip install wasmtime==45.0.0)"; exit 0; }
args=("$k")
note="kernel only"
if bash "$VS_DIR/scripts/kernel-module-build" --out "$tmp" aead > "$tmp/build.log" 2>&1 && [ -f "$tmp/aead.wasm" ]; then
  args+=(--aead "$tmp/aead.wasm"); note="kernel + aead.wasm"
fi
out="$(python3 "$TL_LEDGER_DIR/kernel_direct_crypto.py" "${args[@]}" 2>&1)"; rc=$?
passes="$(printf '%s\n' "$out" | grep -c '^PASS ')"
ax="$(printf '%s\n' "$out" | grep -c '^PASS gcm\[aead.wasm\]')"   # the standalone module's GCM leg, when it was built
if [ "$rc" = 0 ]; then
  tl_result "$id" PASS "$passes known-answer checks pass: $((passes - ax)) on kernel.wasm + $ax on aead.wasm ($note)"
else
  tl_result "$id" FAIL "$(printf '%s\n' "$out" | grep -m3 '^FAIL\|Traceback\|Error' | tr '\n' ' ') ($note)"
fi
