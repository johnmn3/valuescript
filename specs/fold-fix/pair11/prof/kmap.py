# kmap.py prog.wasm out.names : name the program's kernel functions (DCE'd monotone subsequence of kernel.wasm, whose
# names come from the kernel rebuild's krb/fns-*.txt in index order) by opcode-shape matching; merges prog.names.
import re,subprocess,sys,glob,hashlib
K='/workspace/jobs/vol/1brc/wvs10c/pair10c-delta'
fl=sorted(glob.glob(K+'/krb/fns-*-*.txt'),key=lambda f:int(f.split('fns-')[1].split('-')[0]))
kn=[]
def tops(t):
    d=0; i=0; out=[]; instr=False
    for i,c in enumerate(t):
        if instr:
            if c=='"' and t[i-1]!='\\': instr=False
            continue
        if c=='"': instr=True
        elif c=='(':
            if d==0:
                m=re.match(r'\(func \$([^\s()]+)',t[i:i+200]); (out.append(m.group(1)) if m else None)
            d+=1
        elif c==')': d-=1
    return out
for f in fl: kn+=tops(open(f).read())
def shapes(wasm):
    t=subprocess.run(['wasm2wat','--enable-all',wasm],capture_output=True,text=True,check=True).stdout
    nimp=len(re.findall(r'^  \(import [^\n]*\(func',t,re.M)); out=[]
    for body in re.split(r'\n  \(func ',t)[1:]:
        hdr=body.split('\n',1)[0]; ops=[l.strip().split(' ')[0] for l in body.split('\n')[1:] if l.startswith('    ')]
        out.append(hashlib.md5((re.sub(r'\(;\d+;\)|\(type \d+\)','',hdr)+' '.join(ops)).encode()).hexdigest())
    return nimp,out
ki,ks=shapes(K+'/kernel.wasm'); pi,ps=shapes(sys.argv[1])
print('kernel funcs',len(ks),'names',len(kn),'kimports',ki,'prog funcs',len(ps),'pimports',pi)
names={}
for l in open(sys.argv[1].replace('.wasm','.names')):
    a=l.rstrip('\n').split('\t')
    if len(a)==2 and a[0].isdigit(): names[int(a[0])]=a[1]
j=0; hit=0
for i,h in enumerate(ps):
    if pi+i in names: continue
    k=j
    while k<len(ks) and ks[k]!=h and k<j+400: k+=1
    if k<len(ks) and ks[k]==h:
        names[pi+i]='K/'+kn[k-ki] if 0<=k-ki<len(kn) else 'K#%d'%k; j=k+1; hit+=1
print('matched',hit)
open(sys.argv[2],'w').write(''.join(f'{k}\t{v}\n' for k,v in sorted(names.items())))
