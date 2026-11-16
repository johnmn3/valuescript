#!/usr/bin/env bash
# queue6.sh — the JVM vocabulary of the branch ValueScript reads of eve's flat code, one small program a kind
# (probes/jvm/), compiled and run by the shipped CLI. No eve namespace is required by any of them. Each alone on the
# box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
P=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/probes/jvm
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
for p in handle definterface statics doubles bytebuffer zip proxy resolve reader; do
  PROBE_TIMEOUT=300 PROBE_FILE="$P/$p.vs" $B "$L/j-$p.log" "$T/flat-probe.sh" "jvm-$p" "$PIN" jvm
done
echo QUEUE6-DONE
