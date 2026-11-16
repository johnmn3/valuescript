#!/usr/bin/env bash
# queue13.sh — satisfies? by how a type implements its protocol (probes/jvm/satisfies.vs). Alone behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
P=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/probes/jvm
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PROBE_TIMEOUT=300 PROBE_FILE="$P/satisfies.vs" $B "$L/j-satisfies.log" "$T/flat-probe.sh" jvm-satisfies /home/user/eve-0932-pin jvm
echo QUEUE13-DONE
