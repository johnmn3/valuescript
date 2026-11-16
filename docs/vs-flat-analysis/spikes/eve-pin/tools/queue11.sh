#!/usr/bin/env bash
# queue11.sh — VS's OWN namespaces that compose eve (vs.net.blob-io, vs.net.remote-atom, vs.eve-disk), one require
# probe each at each eve tree, default posture; and the user-macro program on the C embedder without the session
# compile (VS_CLI_HOST=embed alone). Each alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
PUB=/home/user/eve
for ns in vs.net.blob-io vs.net.remote-atom vs.eve-disk; do
  $B "$L/v-$ns-pub.log" "$T/flat-probe.sh" "$ns" "$PUB" pub
  $B "$L/v-$ns-pin.log" "$T/flat-probe.sh" "$ns" "$PIN" pin
done
PROBE_TIMEOUT=300 PROBE_ENV="VS_CLI_HOST=embed" PROBE_BODY='(ns mp.main)
(defmacro twice [x] (list (quote do) x x))
(twice (println "expanded"))' $B "$L/c-embed-batch-macro.log" "$T/flat-probe.sh" user-macro "$PIN" embed-batch
echo QUEUE11-DONE
