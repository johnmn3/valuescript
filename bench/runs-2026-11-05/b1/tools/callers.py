import json,re,sys,collections
NM={}
for l in open('all.names'):
    a,_,n=l.rstrip('\n').partition('\t')
    if n: NM[int(a)]=n
d=json.load(open(sys.argv[1]));t=d['threads'][0];S=t['stringArray']
fn=t['funcTable']['name'];ff=t['frameTable']['func'];st=t['stackTable']
w=t['samples']['weight'] or [1]*t['samples']['length'];tot=sum(w)
def idx(f):
    m=re.search(r'wasm function (\d+)',S[fn[f]]);return int(m[1])+21 if m else -1
tg=set(map(int,sys.argv[2:]));res={x:collections.Counter() for x in tg}
for s,wt in zip(t['samples']['stack'],w):
    if s is None: continue
    c=[];x=s
    while x is not None:c.append(idx(ff[st['frame'][x]]));x=st['prefix'][x]
    seen=set()
    for j,f in enumerate(c):
        if f in tg and f not in seen:
            seen.add(f)
            # nearest named non-kernel ancestor path, 4 deep
            p=[f'{a}:{NM.get(a,"?")}' for a in c[j+1:j+5]]
            res[f][' < '.join(p)]+=wt
for f in sys.argv[2:]:
    f=int(f);print(f'== {f}:{NM.get(f,"?")}')
    for k,v in res[f].most_common(4):print(f'  {100*v/tot:5.2f}%  {k}')
