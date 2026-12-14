#!/bin/bash
# first-run profile, run 1: fresh clone /workspace/rel-fresh, empty caches under /workspace/rel-prep-cache
set -u
L=/workspace/rel-prep-logs
C=/workspace/rel-prep-cache
rm -rf $C; mkdir -p $C/xdg $C/aot $C/tmp
export XDG_CACHE_HOME=$C/xdg VS_AOT_CACHE=$C/aot TMPDIR=$C/tmp
cd /workspace/rel-fresh
ms() { date +%s%3N; }
stamp() { perl -MTime::HiRes=time -MPOSIX=strftime -ne 'BEGIN{$|=1} my $t=time; printf "%s.%03d %s", strftime("%H:%M:%S",localtime $t), ($t-int $t)*1000, $_'; }
ours() { ps -eo pid=,etimes=,args= | grep -E "rel-fresh|rel-prep-cache" | grep -vE 'grep -E|run1.sh|ps -eo|strace' ; }
echo "start $(date '+%F %T %Z') load1 $(cut -d' ' -f1 /proc/loadavg) tip $(git rev-parse --short=11 HEAD)"
echo "out/ present: $(ls src/engine/aot/out 2>/dev/null | wc -l) files"
# background sampler: every 1 s, what of ours is running
( while :; do echo "@$(date +%T) load1 $(cut -d' ' -f1 /proc/loadavg)"; ours | cut -c1-230; sleep 1; done ) > $L/run1-ps.log 2>&1 &
SP=$!
t0=$(ms)
strace -f -ttt -e trace=execve -e signal=none -s 300 -o $L/run1-execve.log bin/vs -e '(+ 1 2)' > $L/run1-first.out 2> >(stamp > $L/run1-first.err)
rc=$?
t1=$(ms)
echo "FIRST vs -e '(+ 1 2)': rc $rc wall $((t1-t0)) ms out=[$(cat $L/run1-first.out)]"
for i in 1 2 3 4 5; do a=$(ms); o=$(bin/vs -e '(+ 1 2)' 2>$L/run1-rep$i.err); r=$?; b=$(ms); echo "repeat $i: rc $r wall $((b-a)) ms out=[$o] err=$(wc -l < $L/run1-rep$i.err) lines"; done
echo "settle start $(date +%T)"; ours | cut -c1-200
s0=$(ms); while [ -n "$(ours)" ]; do [ $(( $(ms)-s0 )) -ge 1200000 ] && { echo "settle: still running after 1200 s"; break; }; sleep 2; done
echo "settle end $(date +%T): $(( $(ms)-s0 )) ms"
kill $SP
for i in 1 2 3; do a=$(ms); o=$(bin/vs -e '(+ 1 2)' 2>$L/run1-warm$i.err); r=$?; b=$(ms); echo "warm $i: rc $r wall $((b-a)) ms out=[$o]"; done
hyperfine -N --warmup 2 --runs 15 "bin/vs -e '(+ 1 2)'" 2>&1 | grep -E 'Time|Range'
du -sh $C/xdg $C/aot $C/tmp src/engine/aot/out src/engine/aot/prebuilt 2>/dev/null
echo "end $(date '+%F %T %Z') load1 $(cut -d' ' -f1 /proc/loadavg)"
