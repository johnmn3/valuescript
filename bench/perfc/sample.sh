#!/usr/bin/env bash
# session analysis (not pipeline): poor-man's profile of one row — wasmtime --profile=perfmap, gdb samples of rip and
# the frame-pointer chain, mapped through /tmp/perf-<pid>.map.   usage: sample.sh <row> <n> <samples>
S=/tmp/claude-0/-home-user/247a7f97-8247-50b2-ae9d-560ceaf9eb14/scratchpad; cd $S/prof
row=$1; n=$2; k=${3:-120}
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --profile=perfmap --dir .::/ prof.wasm $row $n > $S/prof/$row.out 2>&1 &
pid=$!
sleep 20   # the module's compile; the row starts after it
: > $S/prof/$row.samples
cmds="-ex 'set pagination off' -ex 'p/x \$rip' -ex 'set \$q=\$rbp'"
for j in 1 2 3 4 5 6 7 8 9 10 11 12; do cmds="$cmds -ex 'p/x *(long*)(\$q+8)' -ex 'set \$q=*(long*)\$q'"; done
for i in $(seq 1 $k); do
  kill -0 $pid 2>/dev/null || break
  eval gdb -p $pid -batch $cmds 2>/dev/null | grep -E '^\$[0-9]+ = 0x' | awk '{print $3}' | tr '\n' ' ' >> $S/prof/$row.samples
  echo >> $S/prof/$row.samples
done
cp /tmp/perf-$pid.map $S/prof/$row.map 2>/dev/null
kill $pid 2>/dev/null; wait $pid 2>/dev/null
python3 -I - $S/prof/$row.map $S/prof/$row.samples <<'PY'
import sys,bisect,collections
m=[]
for l in open(sys.argv[1],errors='replace'):
    p=l.rstrip('\n').split(' ',2)
    if len(p)==3:
        try: m.append((int(p[0],16),int(p[1],16),p[2]))
        except: pass
m.sort(); starts=[a for a,_,_ in m]
def sym(a):
    i=bisect.bisect_right(starts,a)-1
    if i>=0 and a<m[i][0]+m[i][1]: return m[i][2]
    return '[host]'
selfc=collections.Counter(); incl=collections.Counter(); tot=0
for l in open(sys.argv[2]):
    xs=[int(x,16) for x in l.split() if x.startswith('0x')]
    if not xs: continue
    tot+=1; names=[sym(a) for a in xs]
    selfc[names[0]]+=1
    for nm in set(names): incl[nm]+=1
print("samples",tot)
print("-- self");  [print("  %5.1f%%  %s"%(100.0*c/tot,n[-95:])) for n,c in selfc.most_common(14)]
print("-- on the stack (12 frames)"); [print("  %5.1f%%  %s"%(100.0*c/tot,n[-95:])) for n,c in incl.most_common(18)]
PY
