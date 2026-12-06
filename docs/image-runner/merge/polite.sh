#!/bin/sh
# polite.sh <log> <cmd...>: the delta-release worker (logs/rel-*) has priority on heavy.lock — wait while any of its jobs is
# queued or running, then take the lock through run-heavy.sh, the job guarded (avail RAM < 4000 MB kills it).
while lslocks -n -o PID,PATH 2>/dev/null | awk '/heavy.lock/{print $1}' | while read p; do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null; echo; done | grep -q 'logs/rel-'; do sleep 20; done
L="$1"; shift
exec sh /workspace/image-runner-spike/run-heavy.sh "$L" sh /workspace/image-runner-spike/work/merge/guarded.sh "$L.guard" "$@"
