#!/bin/bash
# run.sh tag workers [args] : one tprof'd run, prints a phase line (ms)
cd /workspace/jobs/vol/1brc/w11/bench/bin; tag=$1 w=$2; shift 2
s=$(date +%s%3N); env -i PATH="$PATH" HOME="$HOME" nice -n 10 python3 /workspace/jobs/vol/1brc/w11/prof/vs-mesh-tprof.py $tag.threads.wasm --workers $w -- "$@" > /tmp/w11p.out 2> /tmp/w11p.err; rc=$?; e=$(date +%s%3N)
python3 - $s $e $rc <<'P'
import sys,re
s,e,rc=float(sys.argv[1]),float(sys.argv[2]),sys.argv[3]
err=open('/tmp/w11p.err').read(); out=open('/tmp/w11p.out').read()
py0=float(re.search(r'py0 epoch ([\d.]+)',err).group(1)); m=re.search(r'b419 ([\d.]+) epoch ([\d.]+)',err); st=float(m.group(2))
tp={k:float(v) for k,v in re.findall(r'TPROF (\w+) ([\d.]+)',err)}
p=re.search(r'PROF e0 (\d+)(.*?)elast (\d+)',out); e0=float(p.group(1)); el=float(p.group(3))
print(f"rc {rc} wall {e-s:.0f} | exec->py {py0-s:.0f} host->_start {st-py0:.0f} (b205 {tp.get('b205',0):.0f} a205 {tp.get('a205',0):.0f} b389 {tp.get('b389',0):.0f}) | boot(_start->first form) {e0-st:.0f} | guest {el-e0:.0f} [{p.group(2).strip()}] | tail(last->exit) {e-el:.0f} hash {__import__('hashlib').sha256(''.join(l+chr(10) for l in out.splitlines() if l.startswith('{')).encode()).hexdigest()[:8]}")
P
