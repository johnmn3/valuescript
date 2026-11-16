#!/usr/bin/env bash
# queue2.sh — the macro posture and the smallest eve probes, each alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
mkdir -p "$L"
# 1. a user macro on the default compile (no eve at all)
PROBE_BODY='(ns mp.main)
(defmacro twice [x] (list (quote do) x x))
(twice (println "expanded"))' $B "$L/p-user-macro.log" "$T/flat-probe.sh" user-macro "$PIN" default
# 2. the smallest eve namespaces, pin
for ns in eve.flat.source eve.flat.contract eve.hamt-util eve.flat; do
  $B "$L/p-$ns.log" "$T/flat-probe.sh" "$ns" "$PIN" pin
done
echo QUEUE2-DONE
