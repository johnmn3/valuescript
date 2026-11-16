#!/usr/bin/env bash
# RECONCILE for the Double/longBitsToDouble refusal: the suite's own test of the same static, and the same probe
# through `vs run` and through `vs compile` without --debug.
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model
cd $S/t14
echo "== vs test -v pkt_a6a_numbers_test"
VS_TEST_TIMEOUT=180 /home/user/valuescript/bin/vs test -v 'pkt_a6a_numbers_test' 2>&1 | tail -6
echo "== vs run everead_f64.vs"
timeout 170 /home/user/valuescript/bin/vs run everead_f64.vs 2>&1 | cut -c1-400 | tail -6; echo "run rc=${PIPESTATUS[0]}"
echo "== vs compile everead_f64.vs (no --debug)"
timeout 170 /home/user/valuescript/bin/vs compile everead_f64.vs -o f.wasm > c.out 2> c.err; echo "compile rc=$?"; grep -m2 -E "^X " c.err | cut -c1-300
