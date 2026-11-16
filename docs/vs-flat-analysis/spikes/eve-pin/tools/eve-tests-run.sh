#!/usr/bin/env bash
# eve-tests-run.sh <label> <eve-root> [pattern] — the VS test files that compose a namespace from the eve tree
# (eve-tests.py lists them), run by the shipped CLI's own test verb with VS_EVE_ROOT naming the tree. Each file's
# compile and run are bounded at VS_TEST_TIMEOUT (600 s here; the verb's default is 60 s).
set -uo pipefail
VS="${VS_TREE:-/home/user/valuescript}"
label="$1"; eve="$2"
pat="${3:-vs/(blob_enc|eve_disk|merkle_diff|merkle_sorted|net_load|net_remote_atom|net_run|net_walk|shape_int64|shape_list|shape_map|shape_vector|tl_01b_blob_roundtrip|tl_01c_blob_sha_index|tl_01d_blob_missing_error)_test\.vs$}"
S="/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/tests-$label-$(date +%s)"
mkdir -p "$S" && cd "$S" || exit 1
# the tests read their fixtures by a path relative to the working directory (test/vs/fixtures/… or vs/test/vs/fixtures/…),
# and the run preopens only that directory: a copy of the fixtures stands where the tests look, in the scratch directory
mkdir -p test/vs && cp -r "$VS/test/vs/fixtures" test/vs/fixtures || exit 1
echo "EVE-TESTS label=$label eve=$(git -C "$eve" rev-parse --short HEAD) vs=$(git -C "$VS" rev-parse --short HEAD) cwd=$S"
t0=$(date +%s)
# TEST_ROOTS: VS_CLJ_ROOTS for the run (a root read before eve's — the eve.host measurement shim)
[ -n "${TEST_ROOTS:-}" ] && echo "EVE-TESTS VS_CLJ_ROOTS=$TEST_ROOTS (a root read BEFORE eve's)"
env ${TEST_ROOTS:+VS_CLJ_ROOTS=$TEST_ROOTS} VS_EVE_ROOT="$eve" VS_TEST_TIMEOUT="${VS_TEST_TIMEOUT:-600}" VS_TEST_LEGS=0 "$VS/bin/vs" test -v --jobs "${JOBS:-2}" "$pat"; rc=$?
t1=$(date +%s)
echo "EVE-TESTS rc=$rc wall=$((t1-t0))s"
