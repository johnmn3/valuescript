#!/usr/bin/env bash
# lib.sh — shared helpers for the test-ledger script tests.
# Sourced by every tl-*.sh; never executed directly.
#
# Each test prints exactly one result line:
#   TL-RESULT: <test-id> <PASS|FAIL|BLOCKED> <one-line message>
# and exits 0 (the runner, not the test, decides the suite verdict).

TL_LEDGER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The repo root is the checkout this file lives in (C11: derived from the tree, never a box's home directory); the
# three-levels-up path is the fallback for a tree with no git metadata.
REPO_ROOT="$(git -C "$TL_LEDGER_DIR" rev-parse --show-toplevel 2>/dev/null || (cd "$TL_LEDGER_DIR/../../.." && pwd))"
VS_DIR="$REPO_ROOT/vs"

tl_result() { # <id> <PASS|FAIL|BLOCKED> <message...>
  local id="$1" verdict="$2"; shift 2
  printf 'TL-RESULT: %s %s %s\n' "$id" "$verdict" "$*"
}

tl_die() { # <id> <message...> — infrastructure failure of the test itself
  local id="$1"; shift
  printf 'TL-RESULT: %s ERROR %s\n' "$id" "$*" >&2
  exit 2
}

# vs CLI entry used by every compile probe.
VS_BIN="$VS_DIR/bin/vs"
WASMTIME_FLAGS=(-W exceptions=y -W shared-memory=y)

# tl_stub_suite <dir> [fail] — a two-file hermetic suite (a_test passes, b_test passes), plus a failing c_test with
# `fail`; the legs of `vs test` are stubbed by the caller (VS_TEST_UP1_CMD / VS_TEST_EVAL_PARITY_CMD).
tl_stub_suite() {
  mkdir -p "$1/sub"
  printf '(ns a-test (:require [clojure.test :refer [deftest is]]))\n(deftest t1 (is (= 1 1)))\n' > "$1/a_test.vs"
  printf '(ns b-test (:require [clojure.test :refer [deftest is]]))\n(deftest t1 (is (= 2 2)))\n' > "$1/sub/b_test.vs"
  if [ "${2:-}" = fail ]; then
    printf '(ns c-test (:require [clojure.test :refer [deftest is]]))\n(deftest t1 (is (= 1 2)))\n' > "$1/sub/c_test.vs"
  fi
}

# tl_kernel_direct <groups> — run kernel_direct_crypto.py --only <groups> over the committed kernel.wasm (TL_KERNEL_WASM names
# another kernel: the red-first runs over the base kernel use it). Sets TL_KD_RC, TL_KD_PASS (count of PASS lines) and
# TL_KD_FAIL (the first FAIL / error lines). Needs python3's wasmtime package.
tl_kernel_direct() {
  local k="${TL_KERNEL_WASM:-$VS_DIR/src/vs/kernel/wasm/kernel.wasm}" out
  TL_KD_RC=2; TL_KD_PASS=0; TL_KD_FAIL=""
  if ! python3 -c 'import wasmtime' 2>/dev/null; then TL_KD_FAIL="python3 has no wasmtime package (pip install wasmtime==45.0.0)"; return 0; fi
  out="$(python3 "$TL_LEDGER_DIR/kernel_direct_crypto.py" "$k" --only "$1" 2>&1)"; TL_KD_RC=$?
  TL_KD_PASS="$(printf '%s\n' "$out" | grep -c '^PASS ')"
  TL_KD_FAIL="$(printf '%s\n' "$out" | grep -m3 '^FAIL\|Traceback\|Error' | tr '\n' ' ')"
}
