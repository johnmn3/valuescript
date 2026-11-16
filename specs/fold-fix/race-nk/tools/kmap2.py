# kmap2.py prog.wasm prog.names out.names kernel.wasm [runtime.wasm ...]: name a program's kernel functions by opcode-shape
# matching against kernel/runtime exports (no rebuild's fns lists needed). Merges prog.names.
import re,subprocess,sys,hashlib
def wat(w): return subprocess.run(['wasm2wat','--enable-all',w],capture_output=True,text=True,check=True).stdout
def shapes(t):
    nimp=len(re.findall(r'^  \(import [^\n]*\(func',t,re.M)); out=[]
    for body in re.split(r'\n  \(func ',t)[1:]:
        hdr=body.split('\n',1)[0]; ops=[l.strip().split(' ')[0] for l in body.split('\n')[1:] if l.startswith('    ')]
        out.append(hashlib.md5((re.sub(r'\(;\d+;\)|\(type \d+\)','',hdr)+' '.join(ops)).encode()).hexdigest())
    return nimp,out
lib={}
for kw in sys.argv[4:]:
    t=wat(kw); ki,ks=shapes(t); tag=kw.split('/')[-1].split('.')[0][0].upper()
    ex={int(m.group(2)):m.group(1) for m in re.finditer(r'\(export "([^"]+)" \(func (\d+)\)\)',t)}
    for i,h in enumerate(ks):
        n=ex.get(ki+i)
        if n and h not in lib: lib[h]=tag+'/'+n
pt=wat(sys.argv[1]); pi,ps=shapes(pt)
names={}
for l in open(sys.argv[2]):
    a=l.rstrip('\n').split('\t')
    if len(a)==2 and a[0].isdigit(): names[int(a[0])]=a[1]
hit=0
for i,h in enumerate(ps):
    if pi+i in names: continue
    if h in lib: names[pi+i]=lib[h]; hit+=1
with open(sys.argv[3],'w') as f:
    for k in sorted(names): f.write(f'{k}\t{names[k]}\n')
print('imports',pi,'funcs',len(ps),'named by shape',hit,'total names',len(names))
