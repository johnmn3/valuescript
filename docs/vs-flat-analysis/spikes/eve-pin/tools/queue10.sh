#!/usr/bin/env bash
# queue10.sh — the eve-kernel test sets' own checks (tools/ek-tests.sh), alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
$B "$L/ek-tests.log" "$T/ek-tests.sh"
echo QUEUE10-DONE
