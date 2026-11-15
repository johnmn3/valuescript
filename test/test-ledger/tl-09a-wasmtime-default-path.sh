#!/usr/bin/env bash
# tl-09a wasmtime-default-path — a clean login shell (no exported WASMTIME_BIN, the default PATH its profile builds)
# must resolve `wasmtime` and run one known-fast `vs test` file with no env overrides. Box-independent (L16 C11): no
# home directory, user name or install prefix is named here — the login shell's own PATH is what is asked, and the
# 1-file run gets exactly that PATH.
#
# Background: the reader found wasmtime at ephemeral /tmp/toolchain/… (reboot wipes /tmp), and this test was first
# written against one box's /home/john/.local/bin. What it pins is the story, not the box: `command -v wasmtime`
# answers an executable under a login shell's default PATH, `wasmtime --version` runs, and `vs test <one file>` passes.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-09a"
# clean login shell: no WASMTIME_BIN, the PATH its profile builds (env -i keeps HOME so the profile is found)
probe="$(env -i HOME="${HOME:-/}" bash -lc 'command -v wasmtime && wasmtime --version && echo "PATH=$PATH"' 2>&1)"
wt="$(printf '%s\n' "$probe" | sed -n '1p')"
if [ -z "$wt" ] || [ ! -x "$wt" ]; then
  tl_result "$id" FAIL "wasmtime not on a clean login shell's default PATH: $(printf '%s' "$probe" | tr '\n' ' ')"
  exit 0
fi
ver="$(printf '%s\n' "$probe" | sed -n '2p' | grep -o -e '[0-9][0-9.]*' | head -1)"
[ -n "$ver" ] || { tl_result "$id" FAIL "wasmtime at $wt printed no version: $(printf '%s' "$probe" | tr '\n' ' ')"; exit 0; }
login_path="$(printf '%s\n' "$probe" | sed -n 's/^PATH=//p' | tail -1)"
# one known-fast file, no env overrides, the login shell's PATH and nothing else
run_out="$(env -i HOME="${HOME:-/}" PATH="$login_path" \
  bash -c "cd '$REPO_ROOT' && nice -n 10 ./vs/bin/vs test zero_pred_test 2>&1")"
if printf '%s' "$run_out" | grep -q 'VS-TEST: files=1 pass=1 fail=0 walled=0'; then
  tl_result "$id" PASS "wasmtime $ver at $wt on a clean login shell's default PATH; the 1-file vs test passes with no env overrides"
else
  tl_result "$id" FAIL "wasmtime resolves ($wt $ver) but the clean-login 1-file run failed: $(printf '%s' "$run_out" | tail -2 | tr '\n' ' ')"
fi
