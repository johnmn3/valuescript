#!/usr/bin/env bash
# scope-check.sh <tree> <prog.vs>   compile prog.vs with <tree>'s pair and, per user defn, count the scope opens
# (leg:r.so), scope closes (leg:r.sc) and every other call inside its FIRST (typed) body
set -u -o pipefail
B=$1; src=$2; W=/home/user/build/race/scope; tag=$(basename $src .vs)
( cd "$B" && VS_COMPILE_CACHE=0 timeout 300 ./bin/vs compile "$src" -o "$W/$tag.wasm" ) > $W/$tag.build.log 2>&1 || { echo "COMPILE FAILED"; tail -3 $W/$tag.build.log | cut -c1-300; exit 1; }
python3 -I "$B/wasm-threads/transform.py" "$W/$tag.wasm" "$W/$tag.names" "$W/$tag.threads.wasm" > $W/$tag.transform.log 2>&1
wasm-objdump -d "$W/$tag.wasm" > $W/$tag.dis 2>/dev/null
python3 - "$W/$tag.names" "$W/$tag.dis" <<'PY'
import re,sys,collections
names={}
for l in open(sys.argv[1],errors='replace'):
    p=l.rstrip('\n').split('\t')
    if len(p)==2 and p[0].isdigit(): names.setdefault(int(p[0]),p[1])
cur=None; body=collections.defaultdict(list)
for l in open(sys.argv[2],errors='replace'):
    m=re.match(r'^[0-9a-f]+ func\[(\d+)\]',l)
    if m: cur=int(m.group(1)); continue
    if cur is not None: body[cur].append(l)
seen=set()
for fi in sorted(body):
    nm=names.get(fi,'')
    if "/" not in nm or nm.split("/")[0] in ("program","vars","closures","invoke","vs.core","clojure.core","kernel","runtime") or nm.startswith("TRIP!"): continue
    if nm in seen: continue
    seen.add(nm)
    ls=body[fi]; calls=collections.Counter(); inloop=collections.Counter(); depth=0; loops=0
    for l in ls:
        op=l.split('|')[-1].strip()
        if op.startswith('loop'): loops+=1
        m=re.match(r'call (\d+)',op)
        if m:
            c=names.get(int(m.group(1)),m.group(1)).split('/')[-1]
            calls[c]+=1
    print('%-34s lines %5d loops %d  r.so %d r.sc %d | %s' % (nm, len(ls), loops, calls.get('leg:r.so',0), calls.get('leg:r.sc',0), ' '.join('%s:%d'%(k,v) for k,v in calls.most_common(8) if k not in ('leg:r.so','leg:r.sc'))))
PY
