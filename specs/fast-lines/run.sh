#!/bin/bash
# run.sh TAG DATA [workers] — calm gate (load1<3), wall + output hash
V=${V:-/workspace/jobs/vol/1brc/w13/tree/vs}; B=/workspace/jobs/vol/1brc/fastlines
t=$1; d=$2; w=${3:-1}
[ -n "${NOGATE:-}" ] || { [ -n "${NOGATE:-}" ] && l=nogate || for i in $(seq ${GATE_TRIES:-60}); do l=$(cut -d' ' -f1 /proc/loadavg); awk "BEGIN{exit !($l<3)}" && break; sleep 5; done; awk "BEGIN{exit !($l<3)}" || { echo "GATE: load1=$l, not run"; exit 3; } }
s=$(date +%s.%N); ( cd $B/bin && env -i PATH="$PATH" HOME="$HOME" timeout ${CAP:-300} python3 $V/term/hosts/wasmtime/vs-mesh $B/bin/$t.threads.wasm --workers $w -- $d ) > $B/runs/$t-$(basename $d).out 2> $B/runs/$t-$(basename $d).err; rc=$?
e=$(date +%s.%N); echo "$(TZ=America/New_York date +%T) $t $(basename $d) ${w}w rc=$rc wall=$(awk "BEGIN{printf \"%.3f\", $e-$s}") load1=$l | $(tr '\n' ' ' < $B/runs/$t-$(basename $d).out | cut -c1-200)"
[ $rc = 0 ] || tail -3 $B/runs/$t-$(basename $d).err
