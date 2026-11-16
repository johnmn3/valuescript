#!/usr/bin/env bash
# queue4.sh — the one-line require probe for every remaining namespace, default posture (the shipped CLI as it is),
# VS_EVE_ROOT at the release pin. Each alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
for ns in eve.flat.column eve.flat.container eve.flat.check eve.flat.sio eve.flat.chunk eve.flat.place eve.flat.sister eve.flat.io \
          eve.flat.image eve.flat.build eve.flat.freeze eve.flat.stream eve.flat.transfer eve.flat.transit \
          eve.deftype eve.dataset eve.array; do
  $B "$L/p-$ns.log" "$T/flat-probe.sh" "$ns" "$PIN" pin
done
echo QUEUE4-DONE
