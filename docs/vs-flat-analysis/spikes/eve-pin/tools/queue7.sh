#!/usr/bin/env bash
# queue7.sh — BEHIND THE MACRO REFUSAL, by instrument: probes/shim-eve-host (eve.host's function-like names as plain
# functions; a measurement stand-in, never shipped) read before eve's roots, for the four namespaces whose chain then
# holds no macro, and for the VS test files that need eve.net.codec alone — at each eve tree.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
SHIM=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/probes/shim-eve-host
PIN=/home/user/eve-0932-pin
PUB=/home/user/eve
for ns in eve.hamt-util eve.flat.container eve.flat.check eve.net.codec; do
  PROBE_ROOTS="$SHIM" $B "$L/s-$ns-pin.log" "$T/flat-probe.sh" "$ns" "$PIN" shim-pin
done
PROBE_ROOTS="$SHIM" $B "$L/s-eve.net.codec-pub.log" "$T/flat-probe.sh" eve.net.codec "$PUB" shim-pub
PAT='vs/(blob_enc|merkle_diff|merkle_sorted|net_load|net_run|net_walk|tl_01b_blob_roundtrip|tl_01c_blob_sha_index|tl_01d_blob_missing_error)_test\.vs$'
TEST_ROOTS="$SHIM" $B "$L/tests-shim-pub.log" "$T/eve-tests-run.sh" shim-pub "$PUB" "$PAT"
TEST_ROOTS="$SHIM" $B "$L/tests-shim-pin.log" "$T/eve-tests-run.sh" shim-pin "$PIN" "$PAT"
echo QUEUE7-DONE
