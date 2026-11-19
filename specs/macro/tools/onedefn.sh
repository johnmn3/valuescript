#!/usr/bin/env bash
# onedefn.sh <port-module> <ns> <defn> — one kernel-port defn re-encoded K1 by the installed pair's kernel-encode, with the
# control (the defn's text at HEAD re-encodes to the tree's k1.body), then the port's records written into a scratch root
# with every other defn's body taken from the tree; prints the records that differ beyond their minter line
set -euo pipefail
mod=$1 ns=$2 dn=$3
VS=/home/user/valuescript; K=$VS/.work/kc/$mod; mkdir -p $K; cd $VS
port=src/vs/kernel/wasm/$mod.vs; rel=.work/kc/$mod
run() { wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$VS::/" "$@"; }
ENC=/root/.cache/vs-tools/kernel-encode-e3bd31558ace9fae.wasm; WP=$VS/.work/kc/wat-port.wasm
time run $WP plan $port 65536 --context $rel/context --defns $rel/defns > $K/plan 2> $K/plan.err
python3 -I - "$K" "$port" "$dn" <<'PY'
import re, subprocess, sys
K, port, dn = sys.argv[1:4]
new=open('/home/user/valuescript/'+port,'rb').read()
old=subprocess.run(['git','-C','/home/user/valuescript','show','HEAD:'+port],capture_output=True,check=True).stdout
sp=[tuple(map(int,l.split())) for l in open(K+'/defns')]
names=[re.match(rb'\(wasm/defn-?\s+([^\s\[{]+)', new[a:b].lstrip()).group(1).decode() for a,b in sp]
i=names.index(dn); a,b=sp[i]; t=new[a:b]
# the same defn's text at HEAD: its opening line, through the next defn's start (spans end at the defn's close)
head=t[:t.index(b'\n')]; oa=old.index(head); nxt=new[b:sp[i+1][0]] if i+1<len(sp) else b''
ob=old.index(new[sp[i+1][0]:sp[i+1][0]+200], oa) if i+1<len(sp) else len(old)
ot=old[oa:ob]; ot=ot[:len(ot)-len(nxt)] if nxt and ot.endswith(nxt) else ot.rstrip()
open(K+'/idx','w').write('%d %d\n'%(i,len(sp))); open(K+'/names','w').write('\n'.join(names)+'\n')
open('/home/user/valuescript/.work-kc-new.vs','wb').write(b'['+t+b']'); open('/home/user/valuescript/.work-kc-old.vs','wb').write(b'['+ot+b']')
print('defn',dn,'index',i,'of',len(sp),'old',len(ot),'new',len(t))
PY
read i n < $K/idx
run $ENC $rel/context .work-kc-new.vs $i k1 > $K/enc.out 2> $K/enc.err
run $ENC $rel/context .work-kc-old.vs $i k1 > $K/enc-old.out 2> $K/enc-old.err
rm -f .work-kc-new.vs .work-kc-old.vs
python3 -I - "$K" "$ns" "$dn" <<'PY'
import sys, os, importlib.util
K, ns, dn = sys.argv[1:4]; VS='/home/user/valuescript'
spec=importlib.util.spec_from_file_location('records', VS+'/toolchain/records.py'); R=importlib.util.module_from_spec(spec); spec.loader.exec_module(R)
tree=open(os.path.join(VS,'records',R.esc(ns),R.esc(dn),'k1.body'),'rb').read().hex()
o=[l for l in open(K+'/enc-old.out') if l.startswith('K ')]; nw=[l for l in open(K+'/enc.out') if l.startswith('K ')]
assert o and nw, 'encode wrote no K line: %s' % open(K+'/enc.err').read()[-400:]
ob=o[0].rstrip('\n').split(' ',3)[3]; nb=nw[0].rstrip('\n').split(' ',3)
print('CONTROL old text == tree k1.body:', ob==tree, len(tree)//2, '· new body', len(nb[3])//2, 'B')
assert ob==tree, 'CONTROL FAILED'
names=open(K+'/names').read().split(); out=[]
for k,nm in enumerate(names):
    if nm==dn: out.append('K %d %s %s'%(k,nm,nb[3]))
    else: out.append('K %d %s %s'%(k,nm,open(os.path.join(VS,'records',R.esc(ns),R.esc(nm),'k1.body'),'rb').read().hex()))
open(K+'/bodies','w').write('\n'.join(out)+'\n')
PY
minter=$(sha256sum src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
rm -rf $K/root; mkdir -p $K/root
python3 toolchain/kernel-records $port $ns $K $K/bodies $minter $K/root | tail -1
python3 -I - "$K" "$ns" <<'PY'
import sys, os, filecmp, importlib.util
K, ns = sys.argv[1:3]; VS='/home/user/valuescript'
spec=importlib.util.spec_from_file_location('records', VS+'/toolchain/records.py'); R=importlib.util.module_from_spec(spec); spec.loader.exec_module(R)
a=os.path.join(VS,'records',R.esc(ns)); b=os.path.join(K,'root',R.esc(ns))
for d in sorted(set(os.listdir(a))|set(os.listdir(b))):
    if not (os.path.isdir(os.path.join(a,d)) and os.path.isdir(os.path.join(b,d))): print('ONLY-ONE-SIDE',d); continue
    for f in sorted(set(os.listdir(os.path.join(a,d)))|set(os.listdir(os.path.join(b,d)))):
        pa,pb=os.path.join(a,d,f),os.path.join(b,d,f)
        if not (os.path.exists(pa) and os.path.exists(pb)): print('ONLY-ONE-SIDE',d,f); continue
        if f=='record':
            la=[l for l in open(pa,encoding='utf-8') if not l.startswith('minter')]; lb=[l for l in open(pb,encoding='utf-8') if not l.startswith('minter')]
            if la!=lb: print('DIFF',d,f)
        elif not filecmp.cmp(pa,pb,shallow=False): print('DIFF',d,f)
PY
