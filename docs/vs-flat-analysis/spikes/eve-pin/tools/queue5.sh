#!/usr/bin/env bash
# queue5.sh — eve's own ValueScript seat (bb test:vs) at the pin and at the public release, then the VS test files that
# compose eve, at each tree. Each alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
PUB=/home/user/eve
$B "$L/bbvs-pin.log" "$T/bb-test-vs.sh" "$PIN" pin
BB_EXTRA_LIB_ROOTS="apps/network-atoms/test" $B "$L/bbvs-pin-diag.log" "$T/bb-test-vs.sh" "$PIN" pin-diag
$B "$L/bbvs-pub.log" "$T/bb-test-vs.sh" "$PUB" pub
$B "$L/tests-pub.log" "$T/eve-tests-run.sh" pub "$PUB"
$B "$L/tests-pin.log" "$T/eve-tests-run.sh" pin "$PIN"
echo QUEUE5-DONE
