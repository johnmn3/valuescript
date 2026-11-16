#!/usr/bin/env bash
# runall-driver.sh [batch...] — each batch of runall.sh in turn, each ALONE on the box behind the lane's lock
# (lane-tools/bench.sh: one lock acquisition a batch, so other seats' jobs run between batches).
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
[ $# -gt 0 ] || set -- probes1 uses jvm ek seat probes2 vsown tests trial shim shimtests session
for b in "$@"; do $B "$L/batch-$b.log" "$T/runall.sh" "$b"; done
echo RUNALL-DONE
