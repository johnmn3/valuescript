#!/usr/bin/env bash
# run1.sh <label> <src.vs> <timeout> [ENV=..]... — one probe in a fresh dir; prints label, rc, secs, last lines
lab=$1 src=$2 to=$3; shift 3
d=$(mktemp -d /home/user/w/probes/$lab.XXXX); cp "$src" $d/
s=$(date +%s.%N)
( cd $d && env "$@" timeout $to /home/user/vsroot/vs/bin/vs run $(basename $src) ) > $d/out 2> $d/err; rc=$?
e=$(date +%s.%N)
printf '== %s rc=%s %.1fs dir=%s\n' "$lab" "$rc" "$(echo "$e-$s"|bc)" "$d"
tail -3 $d/out | cut -c1-200 | sed 's/^/  out: /'; grep -v '^W ' $d/err | tail -6 | cut -c1-240 | sed 's/^/  err: /'
