# bench seat analysis helper (not pipeline): one table idx -> name -> source for a linked program module.
#   allnames.py <out.names> <kmap.tsv> <kernel.names> <kernel-wasm-src-dir> <out.tsv>
import re,sys,bisect,os
names_p,kmap_p,kn_p,src,out_p=sys.argv[1:6]
named={}
for l in open(names_p,errors='replace'):
    t=l.rstrip('\n').split('\t')
    if len(t)>=2 and t[0].isdigit(): named[int(t[0])]=t[1]
kern={}
for l in open(kn_p):
    t=l.rstrip('\n').split('\t'); kern[int(t[0])]=t
kmap={}
for l in open(kmap_p):
    t=l.rstrip('\n').split('\t'); kmap[int(t[0])]=(int(t[1]),t[2])
def defs_of(path):
    L=[]; ex={}
    for i,l in enumerate(open(path,errors='replace'),1):
        m=re.match(r'^\s*\(wasm/defn-?\s+([^\s\)]+)(?:\s+\{:export\s+(?:"([^"]+)"|true)\})?', l)
        if m:
            L.append((m.group(1),i))
            if m.group(2): ex[m.group(2)]=len(L)-1
    return L,ex
mods={'program':'program_runtime.vs','vars':'vars.vs','closures':'closures.vs','mesh':'mesh.vs','boot':'boot.vs','slab':'slab_io.vs'}
res={}
for mod,fn in mods.items():
    p=os.path.join(src,fn)
    if not os.path.exists(p): continue
    L,ex=defs_of(p)
    pos={}
    for i,(n,_) in enumerate(L): pos.setdefault(n,[]).append(i)
    anch=[]
    for idx in sorted(named):
        nm=named[idx]
        if not nm.startswith(mod+'/'): continue
        x=nm[len(mod)+1:]
        if x in ex: anch.append((idx,ex[x]))
        elif x in pos and len(pos[x])==1: anch.append((idx,pos[x][0]))
    # keep monotone anchors
    mono=[]
    for a in anch:
        if not mono or (a[0]>mono[-1][0] and a[1]>mono[-1][1]): mono.append(a)
    ai=[a[0] for a in mono]
    if not mono: continue
    for idx in range(mono[0][0], mono[-1][0]+1):
        if idx in named: continue
        j=bisect.bisect_right(ai,idx)-1
        lo=mono[j]; hi=mono[j+1] if j+1<len(mono) else None
        if hi and (hi[1]-lo[1])==(hi[0]-lo[0]):
            d=L[lo[1]+(idx-lo[0])]; res[idx]=(d[0],f"{fn}:{d[1]}",'=')
        elif hi:
            res[idx]=(f"?{mod}[{L[lo[1]][0]}..{L[hi[1]][0]}]", f"{fn}:{L[lo[1]][1]}-{L[hi[1]][1]}", '~')
with open(out_p,'w') as f:
    allidx=set(named)|set(kmap)|set(res)
    for idx in sorted(allidx):
        if idx in named: f.write(f"{idx}\t{named[idx]}\t\tN\n")
        elif idx in kmap and kmap[idx][0] in kern:
            k=kern[kmap[idx][0]]
            nm=k[2] or f"?kernel[{k[4]}..{k[5]}]"
            f.write(f"{idx}\t{nm}\t{k[3]}\tK{k[1]}{kmap[idx][1]}\n")
        elif idx in res: f.write(f"{idx}\t{res[idx][0]}\t{res[idx][1]}\tP{res[idx][2]}\n")
print("named",len(named),"kernel",len(kmap),"program-internal",len(res))
