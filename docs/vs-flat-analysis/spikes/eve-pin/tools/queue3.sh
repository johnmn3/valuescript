#!/usr/bin/env bash
# queue3.sh — the session posture (the launcher's VS_CLI_HOST=embed VS_CLI_COMPILE=session: the C embedder, each defmacro
# loaded before the forms after it) for a user macro and for eve's smallest namespaces; then the remaining eve-kernel
# sets against both trees. Each alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
PUB=/home/user/eve
SES="VS_CLI_HOST=embed VS_CLI_COMPILE=session"
PROBE_TIMEOUT=600 PROBE_ENV="$SES" PROBE_BODY='(ns mp.main)
(defmacro twice [x] (list (quote do) x x))
(twice (println "expanded"))' $B "$L/p-user-macro-session.log" "$T/flat-probe.sh" user-macro "$PIN" session
PROBE_TIMEOUT=600 PROBE_ENV="$SES" $B "$L/p-eve.host-session.log" "$T/flat-probe.sh" eve.host "$PIN" session
$B "$L/p-eve.host.log" "$T/flat-probe.sh" eve.host "$PIN" pin
for set in xxh3 codec coll atom types; do
  $B "$L/ek-pub-$set.log" "$T/ek-check.sh" pub "$PUB" "$set"
  $B "$L/ek-pin-$set.log" "$T/ek-check.sh" pin "$PIN" "$set"
done
echo QUEUE3-DONE
