#!/bin/bash
# abisect.sh <name> <python-slice-expr over form indices, e.g. "range(0,40)"> — em.vs behind a cohost.adapter built from
# that slice of the real adapter's top-level forms (its ns form always kept); prints the fold line
set -uo pipefail
N=$1; SL=$2; R=/tmp/claude-0/-home-user/3fe9c832-a4f7-5a9e-bc2c-14cfd3d03c19/scratchpad/ab-$N
rm -rf $R; mkdir -p $R/cohost; cp /home/user/wt/cohost-main/src/cohost/scan.cljc $R/cohost/
python3 - "$SL" "$R/cohost/adapter.cljc" <<'PY'
import sys,re
src=open('/home/user/wt/cohost-main/src/cohost/adapter.cljc').read().split('\n')
starts=[i for i,l in enumerate(src) if l.startswith('(') or l.startswith('#?')]
forms=[]
for k,s in enumerate(starts):
    e=starts[k+1] if k+1<len(starts) else len(src)
    forms.append('\n'.join(src[s:e]))
ns=forms[0]; rest=forms[1:]
keep=set(eval(sys.argv[1]))
open(sys.argv[2],'w').write(ns+'\n'+'\n'.join(f for i,f in enumerate(rest) if i in keep)+'\n')
print("forms", len(rest), "kept", len(keep & set(range(len(rest)))), file=sys.stderr)
PY
cd /home/user/work/nk1
python3 -c "import sys;e=open('em.vs').read();sys.stdout.write('(ns cohost.core (:require [cohost.adapter]))\n(def zz 1)\n\n(ns vanilla-1brc (:require [clojure.string :as str]))'+e[e.index(chr(10)):])" > emAB-$N.vs
VS_HOST_ROOTS=$R VS_CLJ_ROOTS=$R VS_JAVA_QUOTED=0 timeout 1200 /home/user/valuescript/bin/vs compile emAB-$N.vs -o emAB-$N.wasm > emAB-$N.clog 2>&1; rc=$?
printf "%s %s rc=%s: " "$N" "$SL" "$rc"; [ $rc = 0 ] || { grep -a "^X \|^E " emAB-$N.clog | head -2 | cut -c1-160; exit 0; }
VS_MESH_FOLD=0 timeout 120 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ emAB-$N.wasm -- v500k.txt 250000 phases 2>&1 | grep -a "^MAIN\|TRIP" | cut -c1-140
