#!/usr/bin/env bash
# tl-08a jobs-walltime (L16 C4, TL-08) — `vs test --jobs N` runs files in parallel and is faster than serial, with
# the serial run's verdicts.
#
# What is asserted, always: the --jobs 3 run prints exactly the serial run's lines and summary (the verdicts are
# identical file by file — a parallel run that changes one is a bug whatever its speed).
# What is asserted when the box is quiet (1-minute load < 1.5 before and after every timed run): the --jobs 3 wall
# is <= 0.55 x the serial wall. On a loaded box the ratio is measured and recorded but not judged — the result is
# BLOCKED (load), never PASS: a perf claim needs the load it was made at. Full-suite walls: TL_08A_FULL=1 runs the
# whole suite instead of the 12-file subset (a background job; the receipts of a landing carry its numbers). The run's
# numbers go to /tmp/test-ledger-out/tl-08a-results.txt (TL_08A_OUT); the tracked tl-08a-results.txt is replaced only by TL_08A_BANK=1.
#
# The first version of this test (2026-10-11) measured a process-level sharding proxy (shard-run.sh, deleted with
# this rewrite: `--jobs` is the producer it stood in for): 0.54x, slower than serial, at load 7.5 on a 12-file subset.
set -u
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"

id="tl-08a"
# fixed 12-file subset: small, stable, green
subset=(bit_ops_test bool_box_test case_quote_test float_read_test
        get_vector_index_test identical_test nnext_core_test recur_feed_test
        str_bytes_test vec_callable_test wide_literal_test zero_pred_test)
pat="$(IFS='|'; echo "${subset[*]}")"
patargs=("$pat"); [ "${TL_08A_FULL:-0}" = 1 ] && patargs=()
jobs="${TL_08A_JOBS:-3}"
load1() { cut -d' ' -f1 /proc/loadavg; }
quiet() { python3 -I -c "import sys; sys.exit(0 if float('$1') < 1.5 else 1)"; }

mkdir -p /tmp/test-ledger-out
out_file="${TL_08A_OUT:-/tmp/test-ledger-out/tl-08a-results.txt}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
l0="$(load1)"
t0=$(date +%s); (cd "$REPO_ROOT" && VS_TEST_LEGS=0 nice -n 10 "$VS_BIN" test -v "${patargs[@]+"${patargs[@]}"}" > "$tmp/serial.out" 2>&1); rc_s=$?; t1=$(date +%s)
l1="$(load1)"
t2=$(date +%s); (cd "$REPO_ROOT" && VS_TEST_LEGS=0 nice -n 10 "$VS_BIN" test -v --jobs "$jobs" "${patargs[@]+"${patargs[@]}"}" > "$tmp/jobs.out" 2>&1); rc_j=$?; t3=$(date +%s)
l2="$(load1)"
s_wall=$((t1 - t0)); j_wall=$((t3 - t2))
ratio="$(python3 -I -c "print('%.2f' % ($j_wall / $s_wall) if $s_wall else 'inf')")"
{
  echo "scope: $([ "${TL_08A_FULL:-0}" = 1 ] && echo 'the whole suite' || echo "12-file subset: ${subset[*]}")"
  echo "serial: ${s_wall}s rc=$rc_s | --jobs $jobs: ${j_wall}s rc=$rc_j | ratio jobs/serial = $ratio (target <= 0.55)"
  echo "serial verdicts: $(grep 'VS-TEST:' "$tmp/serial.out" | tail -1)"
  echo "jobs verdicts:   $(grep 'VS-TEST:' "$tmp/jobs.out" | tail -1)"
  echo "load average (1 min) before serial / after serial / after jobs: $l0 / $l1 / $l2"
  echo "box: $(nproc) cores, $(TZ=America/New_York date '+%Y-%m-%d %I:%M %p ET')"
} > "$out_file"
# the tracked tl-08a-results.txt is the last measurement worth keeping: a run writes to scratch and replaces it only with TL_08A_BANK=1
[ "${TL_08A_BANK:-0}" != 1 ] || cp "$out_file" "$TL_LEDGER_DIR/tl-08a-results.txt"

if ! cmp -s "$tmp/serial.out" "$tmp/jobs.out" || [ "$rc_s" != "$rc_j" ]; then
  diffl="$(diff "$tmp/serial.out" "$tmp/jobs.out" | head -4 | tr '\n' ' ')"
  tl_result "$id" FAIL "--jobs $jobs changed verdicts: rc $rc_s vs $rc_j; diff: $diffl"
  exit 0
fi
if quiet "$l0" && quiet "$l1" && quiet "$l2"; then
  if python3 -I -c "import sys; sys.exit(0 if $j_wall <= 0.55 * $s_wall else 1)"; then
    tl_result "$id" PASS "--jobs $jobs: ${j_wall}s vs serial ${s_wall}s (ratio $ratio <= 0.55 at load $l0/$l1/$l2), verdicts identical — $out_file"
  else
    tl_result "$id" FAIL "--jobs $jobs is not fast enough: ${j_wall}s vs serial ${s_wall}s (ratio $ratio > 0.55 at load $l0/$l1/$l2)"
  fi
else
  tl_result "$id" BLOCKED "verdicts identical (rc $rc_s); ratio $ratio (${j_wall}s vs ${s_wall}s) at load $l0/$l1/$l2 >= 1.5 — the <= 0.55 target is judged on a quiet box (see $out_file)"
fi
