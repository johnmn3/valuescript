#!/usr/bin/env bash
# tl-03e aead — the AEAD tamper-rejection contract, EXECUTED kernel-direct: kernel_direct_crypto.py `--only gcm` calls the
# kernel's own aes_gcm_init / aes_gcm_encrypt / aes_gcm_decrypt (the exports `vs.crypto/aead-seal` / `aead-open` call through
# program_runtime.vs's rt-crypto-aead-* rows): NIST GCM test cases 13-16 seal and open, and a flipped tag byte, last tag byte,
# ciphertext byte or AAD byte FAILS open with the buffer untouched (never decrypted to garbage). That is the security-critical
# property. A kernel without the exports FAILS this test (gcm.vs not spliced into kernel.vs: run vs/scripts/kernel-rebuild).
# The surface clause stays (vs.crypto defines aead-seal and aead-open); the `.vs` half is crypto_aead_kat_test.vs on a builder
# carrying the rows (vs/test-xf*/tests-and-ledgers/README.md).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-03e"
f="$VS_DIR/src/vs/crypto.vs"
if ! { [ -f "$f" ] && grep -q '^(defn aead-seal' "$f" && grep -q '^(defn aead-open' "$f"; }; then
  tl_result "$id" FAIL "no vs.crypto/aead-seal + aead-open in $f"
  exit 0
fi
tl_kernel_direct gcm
if [ "$TL_KD_RC" = 0 ] && [ "$TL_KD_PASS" -gt 0 ]; then
  tl_result "$id" PASS "EXECUTED: $TL_KD_PASS GCM checks pass on kernel.wasm (NIST cases 13-16 seal and open; flipped tag / last tag / ciphertext / AAD byte fail open, buffer untouched; control); vs.crypto defines aead-seal and aead-open (surface)"
else
  tl_result "$id" FAIL "kernel-direct GCM contract: rc=$TL_KD_RC pass=$TL_KD_PASS $TL_KD_FAIL"
fi
