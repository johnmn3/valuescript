#!/usr/bin/env bash
# tl-03c aes-sha-surface — the kernel's SHA-256 and AES-256 answer their published vectors, and there is a .vs-callable surface
# for them: `vs.crypto` (vs/src/vs/crypto.vs) defining `sha256-hex` and `aes-ctr`.
#
# EXECUTED (L16 round 2; the audit's must-fix 5): the checks run kernel-direct over the committed kernel.wasm — the very exports
# the `vs.crypto` rows (program_runtime.vs rt-crypto-sha256 / -aes-ctr) call — through kernel_direct_crypto.py `--only sha,aes`:
# FIPS 180-4 (abc, empty, 448-bit, 896-bit, 10^6 x a, 100 random messages against hashlib), FIPS 197 C.3, NIST SP 800-38A F.5.5.
# The source-presence check stays as the second clause (the surface the known-answer file crypto_kat_test.vs binds to). The
# `.vs` half of the contract (crypto_kat_test.vs on a builder carrying the rows) is not executed here: tests-and-ledgers/README.
#
# Measured 2026-10-11: no `vs.crypto` namespace; the kernel's aes.vs exposes only raw-memory exports. This test's first version also
# passed on ANY file defining a public `aes-`/`sha256-` fn outside kernel/wasm (blob-io's `sha256-hex` over s3-sign's hasher).
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-03c"
f="$VS_DIR/src/vs/crypto.vs"
if [ ! -f "$f" ]; then
  tl_result "$id" FAIL "no vs/src/vs/crypto.vs: the kernel's SHA-256 and AES are raw-memory exports only"
  exit 0
fi
missing=""
for n in sha256-hex aes-ctr; do
  grep -q "^(defn $n\$" "$f" || grep -q "^(defn $n " "$f" || missing="$missing $n"
done
if [ -n "$missing" ]; then
  tl_result "$id" FAIL "vs.crypto lacks:$missing"
  exit 0
fi
tl_kernel_direct sha,aes
if [ "$TL_KD_RC" = 0 ] && [ "$TL_KD_PASS" -gt 0 ]; then
  tl_result "$id" PASS "EXECUTED: $TL_KD_PASS known-answer checks pass on kernel.wasm (FIPS 180-4 x5 + 100 random vs hashlib, FIPS 197 C.3, SP 800-38A F.5.5); vs.crypto defines sha256-hex and aes-ctr (surface)"
else
  tl_result "$id" FAIL "kernel-direct SHA-256/AES known answers: rc=$TL_KD_RC pass=$TL_KD_PASS $TL_KD_FAIL"
fi
