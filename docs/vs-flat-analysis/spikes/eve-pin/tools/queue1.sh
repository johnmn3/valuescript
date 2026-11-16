#!/usr/bin/env bash
# queue1.sh — the first measurements, each alone on the box behind the lane's lock (lane-tools/bench.sh), one after another.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
mkdir -p "$L"
$B "$L/ek-pub-shipped.log" "$T/ek-check.sh" pub /home/user/eve shipped
$B "$L/ek-pin-shipped.log" "$T/ek-check.sh" pin /home/user/eve-0932-pin shipped
( cd /tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/equiv && $B "$L/equiv-pin.log" "$T/equiv.sh" /home/user/eve-0932-pin )
echo QUEUE1-DONE
