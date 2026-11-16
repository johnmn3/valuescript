#!/usr/bin/env bash
# queue8.sh — the tiny uses (probes/use-*.vs) and the ONE eve-deftype type (the eve-kernel `types` set's own probe,
# test-kernels/types/cljc, and the same type defined in the program), VS_EVE_ROOT at the pin; the type probe at the
# public release too. Each alone on the box behind the lane's lock.
B=/home/user/lane-tools/bench.sh
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
P=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/probes
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
PUB=/home/user/eve
TYPES=/home/user/valuescript/test-kernels/types/cljc
for u in source contract column flat-alone chunk flat; do
  PROBE_TIMEOUT=600 PROBE_FILE="$P/use-$u.vs" $B "$L/u-$u.log" "$T/flat-probe.sh" "use-$u" "$PIN" use
done
PROBE_ROOTS="$TYPES" PROBE_FILE="$P/use-deftype.vs" $B "$L/u-deftype-pin.log" "$T/flat-probe.sh" use-deftype "$PIN" pin
PROBE_ROOTS="$TYPES" PROBE_FILE="$P/use-deftype.vs" $B "$L/u-deftype-pub.log" "$T/flat-probe.sh" use-deftype "$PUB" pub
PROBE_FILE="$P/use-deftype-inline.vs" $B "$L/u-deftype-inline-pin.log" "$T/flat-probe.sh" use-deftype-inline "$PIN" pin
echo QUEUE8-DONE
