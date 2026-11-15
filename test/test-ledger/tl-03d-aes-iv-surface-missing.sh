#!/usr/bin/env bash
# tl-03d aes-iv — the IV-sensitivity contract of AES-256-CTR, EXECUTED kernel-direct (kernel_direct_crypto.py `--only ctr-iv`,
# the kernel export `aes_ctr_xor_iv` that `vs.crypto/aes-ctr` calls): same key+IV round-trips to the plaintext at every length that
# straddles a block edge, same key+IV gives the same ciphertext, a different IV (any one bit of the 16 bytes) gives a different
# ciphertext, a different key does too, a shorter message's keystream is a prefix of a longer one's. An ignored IV would still
# pass a bare round-trip, so the executed checks include the difference clauses. The arglist clause stays: `vs.crypto/aes-ctr`
# must take the IV as an argument (key, iv, bytes) — read from its arglist, not assumed.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-03d"
f="$VS_DIR/src/vs/crypto.vs"
if [ ! -f "$f" ]; then
  tl_result "$id" FAIL "no vs/src/vs/crypto.vs: no AES surface to test IV sensitivity against (see tl-03c)"
  exit 0
fi
if ! grep -A3 '^(defn aes-ctr' "$f" | grep -q '\[key iv '; then
  tl_result "$id" FAIL "vs.crypto/aes-ctr does not take an iv argument"
  exit 0
fi
tl_kernel_direct ctr-iv
if [ "$TL_KD_RC" = 0 ] && [ "$TL_KD_PASS" -gt 0 ]; then
  tl_result "$id" PASS "EXECUTED: $TL_KD_PASS IV/key-sensitivity and round-trip checks pass on kernel.wasm's aes_ctr_xor_iv; vs.crypto/aes-ctr takes [key iv bytes] (surface)"
else
  tl_result "$id" FAIL "kernel-direct AES-CTR IV contract: rc=$TL_KD_RC pass=$TL_KD_PASS $TL_KD_FAIL"
fi
