#!/bin/bash
# run.sh <label> <module.wasm> [interval-us] -- [program args…] — one single-thread run of a linked program under psamp
# (the main thread sampled by ptrace, symbols from wasmtime's perf map); the samples land in <label>.samp, the map
# beside them. The tree is preopened at / (the launcher's own run line), so the data file is /.work/v500k.txt.
set -uo pipefail
L=$1; M=$2; IV=${3:-300}; shift 3; [ "${1:-}" = -- ] && shift
O=${PSAMP_OUT:-/home/user/w/prof}
$O/psamp $O/$L.samp $IV 28 -- /usr/local/bin/wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \
  --profile=perfmap --dir ${PSAMP_ROOT:-/home/user/w/r1/tree}::/ $M "$@" > $O/$L.out 2> $O/$L.err
echo "rc=$? [$(TZ=America/New_York date '+%I:%M:%S %p ET')] load=$(cut -d' ' -f1 /proc/loadavg)"
pid=$(head -1 $O/$L.samp | cut -d' ' -f2); cp /tmp/perf-$pid.map $O/$L.samp.map 2>/dev/null && rm -f /tmp/perf-$pid.map
grep -a "^SITE\|^UNIT\|^MAIN\|^PHASE" $O/$L.out | cut -c1-300; tail -2 $O/$L.err | cut -c1-200; tail -1 $O/$L.samp; wc -l < $O/$L.samp.map
