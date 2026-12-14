#!/bin/bash
# after/before timing of the first vs -e from an unpacked pack (no download), rel-fresh, fresh caches
set -u
O=/workspace/rel-fresh/src/engine/aot/out; S=/workspace/rel-prep-scratch
cd /workspace/rel-fresh
cp -a $O/vs $S/vs.pack; touch -r $O/pin.unpacked $S/stamp.unpacked; ls -la --time-style=+%T $O/prepared* 2>/dev/null
for prep in $O/prepared $O/prepared-repl; do [ -e $prep ] && cp -a $prep $S/$(basename $prep).bak; done
ms() { date +%s%3N; }
stamp() { perl -MTime::HiRes=time -MPOSIX=strftime -ne 'BEGIN{$|=1} my $t=time; printf "%s.%03d %s", strftime("%H:%M:%S",localtime $t), ($t-int $t)*1000, $_'; }
one() { # one <label> <vs binary> <cache dir>
  local C=$2; rm -rf $3; mkdir -p $3/xdg $3/aot $3/tmp
  export XDG_CACHE_HOME=$3/xdg VS_AOT_CACHE=$3/aot TMPDIR=$3/tmp
  cp -a $C $O/vs
  a=$(ms); bash toolchain/engine-prebuilt/fetch.sh /workspace/rel-fresh; b=$(ms); echo "$1: seed packed tool caches (fetch.sh, engine present) $((b-a)) ms"
  sleep 1; touch $O/pin.unpacked
  echo "$1: load1 $(cut -d' ' -f1 /proc/loadavg) at $(date +%T)"
  a=$(ms); o=$(bin/vs -e '(+ 1 2)' 2> >(stamp > $S/first-$1.err)); rc=$?; b=$(ms)
  sleep 0.5; echo "$1: FIRST vs -e rc $rc wall $((b-a)) ms out=[$o]"; sed "s/^/  /" $S/first-$1.err
  for i in 1 2 3; do a=$(ms); o=$(bin/vs -e '(+ 1 2)' 2>/dev/null); b=$(ms); echo "$1: repeat $i $((b-a)) ms out=[$o]"; done
  ls $O/prepared* | sed "s#$O/#  stamp #"
  rm -f $O/prepared-repl
}
one after $S/out/vs /workspace/rel-prep-cache2
one before $S/vs.pack /workspace/rel-prep-cache3
# restore the tree the locked rerun uses
cp -a $S/vs.pack $O/vs; rm -f $O/prepared $O/prepared-repl
for prep in prepared prepared-repl; do [ -e $S/$prep.bak ] && cp -a $S/$prep.bak $O/$prep; done
touch -r $S/stamp.unpacked $O/pin.unpacked
cmp $O/vs $S/vs.pack && echo "restored out/vs (pack's)"; ls -la --time-style=+%T $O/pin.unpacked $O/prepared* 2>/dev/null
